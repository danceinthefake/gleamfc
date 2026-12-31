//// Finds the parts of an element in the text of a file. The parser of gleamfc
//// cannot do this for the code of other frameworks, for example for a `v-if`
//// with JavaScript in its value.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/cursor.{type Cursor}
import gleamfc/template

/// `open` is the full start tag. `close` is the end tag. It is empty if the
/// element has none, for example `<br>`.
pub type ElementText {
  ElementText(tag: String, open: String, inside: String, close: String)
}

/// `before` is the text of the start tag before the name. `text` is the text of
/// the value with its `=`.
pub type AttributeText {
  AttributeText(
    before: String,
    name: String,
    value: Option(Value),
    text: String,
  )
}

/// The value of an attribute in the text.
pub type Value {
  /// `"text"`, with the text.
  Quoted(String)
  /// `{code}`, with the code.
  Braces(String)
}

/// Takes the element at the start of a text. The result also has the text after
/// it.
pub fn take(text: String) -> Result(#(ElementText, String), Nil) {
  let start = cursor.new(text, 1, 1)
  use <- bool.guard(!cursor.starts_with(start, "<"), Error(Nil))
  let #(tag, rest) = cursor.take_while(cursor.advance(start), is_tag_char)
  use <- bool.guard(tag == "", Error(Nil))
  use #(body, is_closed) <- result.try(open_end(rest))
  let open = cursor.text_between(start, body)
  let is_closed = is_closed || list.contains(template.void_elements, tag)
  use <- bool.lazy_guard(is_closed, fn() {
    Ok(#(ElementText(tag, open, "", ""), string.concat(body.chars)))
  })
  use #(close, end) <- result.map(close_of(body, tag, 1))
  let inside = cursor.text_between(body, close)
  let close = cursor.text_between(close, end)
  #(ElementText(tag, open, inside, close), string.concat(end.chars))
}

/// The element that has its start tag around the end of `before`, with the text
/// before it and the text after it.
pub fn around(
  before: String,
  rest: String,
) -> Result(#(String, ElementText, String), Nil) {
  use #(inside, earlier) <- result.try(
    case list.reverse(string.split(before, "<")) {
      [inside, first, ..earlier] -> Ok(#(inside, [first, ..earlier]))
      _ -> Error(Nil)
    },
  )
  use #(element, after) <- result.try(take("<" <> inside <> rest))
  // The place can also be after the start tag.
  let is_in_tag = string.length(element.open) > string.length(inside) + 1
  use <- bool.guard(!is_in_tag, Error(Nil))
  Ok(#(string.join(list.reverse(earlier), "<"), element, after))
}

pub fn text(element: ElementText) -> String {
  element.open <> element.inside <> element.close
}

/// The attributes of a start tag that have a name.
pub fn attributes(element: ElementText) -> List(AttributeText) {
  let start = cursor.new(element.open, 1, 1)
  let first = cursor.skip(start, "<" <> element.tag)
  attributes_loop(start, first, []) |> list.reverse
}

fn attributes_loop(
  start: Cursor,
  cur: Cursor,
  found: List(AttributeText),
) -> List(AttributeText) {
  let cur = cursor.skip_space(cur)
  let #(name, rest) = take_name(cur)
  case name, cursor.peek(cur) {
    "", Error(Nil) -> found
    "", Ok("{") ->
      case cursor.take_expression(cursor.advance(cur)) {
        Ok(#(_, rest)) -> attributes_loop(start, rest, found)
        Error(_) -> found
      }
    "", Ok(_) -> attributes_loop(start, cursor.advance(cur), found)
    _, _ -> {
      let before = cursor.text_between(start, cur)
      let #(value, text, rest) = case take_value(rest) {
        Some(#(value, text, rest)) -> #(Some(value), text, rest)
        None -> #(None, "", rest)
      }
      let attribute = AttributeText(before:, name:, value:, text:)
      attributes_loop(start, rest, [attribute, ..found])
    }
  }
}

/// Takes the name of an attribute.
pub fn take_name(cur: Cursor) -> #(String, Cursor) {
  use char <- cursor.take_while(cur)
  !cursor.is_space(char)
  && !list.contains(["=", ">", "/", "{", "}", "\"", "'", "<"], char)
}

/// Takes the value after the name of an attribute. The result also has its text
/// with the `=`, and the place after it.
pub fn take_value(rest: Cursor) -> Option(#(Value, String, Cursor)) {
  let start = cursor.advance(rest)
  let found = case cursor.peek(rest), cursor.peek(start) {
    Ok("="), Ok("{") ->
      cursor.take_expression(cursor.advance(start))
      |> result.replace_error(Nil)
      |> result.map(fn(found) { #(Braces(found.0), found.1) })
    Ok("="), Ok("\"" as quote) | Ok("="), Ok("'" as quote) ->
      cursor.take_until(cursor.advance(start), quote)
      |> result.replace_error(Nil)
      |> result.map(fn(found) { #(Quoted(found.0), cursor.advance(found.1)) })
    _, _ -> Error(Nil)
  }
  use #(value, end) <- option.map(option.from_result(found))
  #(value, cursor.text_between(rest, end), end)
}

/// The place after a start tag. The result is True if the tag ends with `/>`.
fn open_end(cur: Cursor) -> Result(#(Cursor, Bool), Nil) {
  let next = cursor.advance(cur)
  case cursor.peek(cur) {
    Error(Nil) -> Error(Nil)
    Ok(">") -> Ok(#(next, False))
    Ok("/") ->
      case cursor.peek(next) {
        Ok(">") -> Ok(#(cursor.advance(next), True))
        _ -> open_end(next)
      }
    Ok("\"" as quote) | Ok("'" as quote) -> {
      use #(_, end) <- result.try(
        cursor.take_until(next, quote) |> result.replace_error(Nil),
      )
      open_end(cursor.advance(end))
    }
    Ok("{") -> {
      use #(_, end) <- result.try(
        cursor.take_expression(next) |> result.replace_error(Nil),
      )
      open_end(end)
    }
    Ok(_) -> open_end(next)
  }
}

/// The start and the end of the end tag. `depth` is the number of open elements
/// with this name.
fn close_of(
  cur: Cursor,
  tag: String,
  depth: Int,
) -> Result(#(Cursor, Cursor), Nil) {
  let next = cursor.advance(cur)
  case cursor.peek(cur) {
    Error(Nil) -> Error(Nil)
    Ok("<") -> {
      let is_comment = cursor.starts_with(cur, "<!--")
      let is_close = is_tag(cur, "</" <> tag)
      case is_comment, is_close, is_tag(cur, "<" <> tag) {
        True, _, _ -> {
          use #(_, end) <- result.try(
            cursor.take_until(cur, "-->") |> result.replace_error(Nil),
          )
          close_of(end, tag, depth)
        }
        _, True, _ -> {
          use #(end, _) <- result.try(open_end(next))
          case depth {
            1 -> Ok(#(cur, end))
            _ -> close_of(end, tag, depth - 1)
          }
        }
        _, _, True -> {
          use #(end, is_closed) <- result.try(open_end(next))
          case is_closed {
            True -> close_of(end, tag, depth)
            False -> close_of(end, tag, depth + 1)
          }
        }
        _, _, _ -> close_of(next, tag, depth)
      }
    }
    Ok(_) -> close_of(next, tag, depth)
  }
}

fn is_tag(cur: Cursor, start: String) -> Bool {
  cursor.starts_with(cur, start)
  && case cursor.peek(cursor.skip(cur, start)) {
    Ok(char) -> !is_tag_char(char)
    Error(Nil) -> False
  }
}

fn is_tag_char(char: String) -> Bool {
  string.lowercase(char) != string.uppercase(char)
  || string.contains("0123456789-_.:", char)
}
