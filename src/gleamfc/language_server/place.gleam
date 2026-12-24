//// Finds where the cursor is in the markup of a component file.
////
//// While a person types, the text is not complete, so the parser of the
//// compiler gives only an error. The functions here read the text only to the
//// cursor. They do not look for errors.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string
import gleamfc/cursor.{type Cursor}
import gleamfc/template

pub type Place {
  /// Gleam code. `gleam lsp` knows more about it.
  Code
  /// The name of an opening tag.
  Tag(prefix: String, open: List(Open))
  ClosingTag(prefix: String, open: List(Open))
  /// The name of an attribute. `used` has the attributes before it. For the
  /// script and the style of the file, the tag has a `<` before its name.
  Attribute(tag: String, prefix: String, used: List(String))
  /// A class name in `class="..."`.
  Class(prefix: String)
  /// Gleam code in the value of `class`, from its `{` to the cursor. Only
  /// `at_exact_end` has it.
  ClassCode(code: String)
  /// The name after `{#`, `{:`, `{/`, or `{@`. The prefix has these signs.
  Block(prefix: String, open: List(Open))
  /// The same in a tag, where only `{#if}` is permitted. `in_if` is True after
  /// an `{#if}` of the tag that has no `{/if}` yet.
  TagBlock(prefix: String, tag: String, in_if: Bool)
  /// The name in `{#slot name}`. `call` is the tag of the component call.
  Slot(prefix: String, call: String)
  /// Text and other places with no list of names.
  Other
}

/// A tag or a block that is open at the cursor.
pub type Open {
  OpenTag(name: String)
  OpenBlock(name: String)
}

/// The place at the end of a text. The first item of `open` is the innermost
/// one.
pub fn at_end(text: String) -> Place {
  case at_exact_end(text) {
    ClassCode(_) -> Code
    place -> place
  }
}

/// The same as `at_end`, but code in the value of `class` has its own place.
pub fn at_exact_end(text: String) -> Place {
  content(cursor.new(text, 1, 1), [])
}

fn content(cur: Cursor, open: List(Open)) -> Place {
  let #(_, cur) = cursor.take_while(cur, fn(c) { c != "<" && c != "{" })
  use <- bool.guard(cursor.is_end(cur), Other)
  let is_comment = cursor.starts_with(cur, "<!--")
  use <- bool.lazy_guard(is_comment, fn() { skip_to(cur, "-->", open, Other) })
  use <- bool.lazy_guard(cursor.starts_with(cur, "</"), fn() {
    let #(name, rest) = cursor.take_while(cursor.skip(cur, "</"), is_tag_char)
    case cursor.is_end(rest) {
      True -> ClosingTag(name, open)
      False -> content(rest, close(open, OpenTag(name)))
    }
  })
  case cursor.peek(cur) {
    Ok("<") -> tag(cur, open)
    _ -> braces(cur, open)
  }
}

fn skip_to(cur: Cursor, stop: String, open: List(Open), or: Place) -> Place {
  case cursor.take_until(cur, stop) {
    Ok(#(_, rest)) -> content(cursor.skip(rest, stop), open)
    Error(Nil) -> or
  }
}

/// The open items after the end of one of them. Items in it that have no end
/// are closed too.
fn close(open: List(Open), item: Open) -> List(Open) {
  case list.contains(open, item) {
    True -> list.drop_while(open, fn(other) { other != item }) |> list.drop(1)
    False -> open
  }
}

fn is_tag_char(char: String) -> Bool {
  !cursor.is_space(char) && !string.contains("<>/={}\"'", char)
}

// TAGS ------------------------------------------------------------------------

fn tag(cur: Cursor, open: List(Open)) -> Place {
  let is_block = open == [] && template.is_block_start(cur)
  let #(name, rest) = cursor.take_while(cursor.advance(cur), is_tag_char)
  use <- bool.guard(cursor.is_end(rest), Tag(name, open))
  use <- bool.lazy_guard(name == "", fn() { content(rest, open) })
  let block_name = case is_block {
    True -> "<" <> name
    False -> name
  }
  case attributes(rest, block_name, [], []) {
    Error(place) -> place
    Ok(#(is_closed, rest)) -> {
      let is_void =
        !string.contains(name, ".")
        && list.contains(template.void_elements, name)
      let in_text = case is_block && name == "script" {
        True -> Code
        False -> Other
      }
      case name {
        _ if is_closed || is_void -> content(rest, open)
        "script" | "style" -> skip_to(rest, "</" <> name <> ">", open, in_text)
        _ -> content(rest, [OpenTag(name), ..open])
      }
    }
  }
}

/// Reads to the end of a tag. The result is an error with the place if the
/// text ends in the tag. `ifs` has the attributes before each open `{#if}`,
/// because two branches can have the same attribute.
fn attributes(
  cur: Cursor,
  tag: String,
  used: List(String),
  ifs: List(List(String)),
) -> Result(#(Bool, Cursor), Place) {
  let cur = cursor.skip_space(cur)
  let next = fn(cur) { attributes(cursor.advance(cur), tag, used, ifs) }
  case cursor.peek(cur) {
    Error(Nil) -> Error(Attribute(tag, "", used))
    Ok(">") -> Ok(#(False, cursor.advance(cur)))
    Ok("/") ->
      case cursor.starts_with(cur, "/>") {
        True -> Ok(#(True, cursor.skip(cur, "/>")))
        False -> next(cur)
      }
    Ok("{") -> {
      let #(sign, name, after) = block_name(cur)
      use <- bool.guard(
        sign != "" && cursor.is_end(after),
        Error(TagBlock("{" <> sign <> name, tag, ifs != [])),
      )
      use rest <- result.try(expression(cur))
      case sign, ifs {
        "#", _ -> attributes(rest, tag, used, [used, ..ifs])
        ":", [used, ..] -> attributes(rest, tag, used, ifs)
        "/", [_, ..ifs] -> attributes(rest, tag, used, ifs)
        _, _ -> attributes(rest, tag, used, ifs)
      }
    }
    Ok(_) -> {
      let #(name, rest) = cursor.take_while(cur, is_attribute_char)
      use <- bool.lazy_guard(name == "", fn() { next(cur) })
      let used = [name, ..used]
      case cursor.peek(rest) {
        Error(Nil) -> Error(Attribute(tag, name, list.drop(used, 1)))
        Ok("=") -> {
          use rest <- result.try(value(cursor.advance(rest), tag, name))
          attributes(rest, tag, used, ifs)
        }
        Ok(_) -> attributes(rest, tag, used, ifs)
      }
    }
  }
}

/// The sign and the name after the `{` of a block, for example `#` and `if`.
/// The sign is empty for an expression, also for `{#(1, 2)}` and `{// text`.
fn block_name(cur: Cursor) -> #(String, String, Cursor) {
  let rest = cursor.advance(cur)
  let is_code = cursor.starts_with(rest, "#(") || cursor.starts_with(rest, "//")
  case cursor.peek(rest) {
    Ok("#" as sign) | Ok(":" as sign) | Ok("/" as sign) if !is_code -> {
      let #(name, after) = cursor.take_while(cursor.advance(rest), is_tag_char)
      #(sign, name, after)
    }
    _ -> #("", "", rest)
  }
}

fn is_attribute_char(char: String) -> Bool {
  !cursor.is_space(char) && !string.contains("<>/={}\"'", char)
}

fn expression(cur: Cursor) -> Result(Cursor, Place) {
  cursor.take_expression(cursor.advance(cur))
  |> result.map(fn(taken) { taken.1 })
  |> result.replace_error(Code)
}

/// An expression in the value of an attribute.
fn code_value(cur: Cursor, name: String) -> Result(Cursor, Place) {
  case expression(cur) {
    Error(Code) if name == "class" -> Error(ClassCode(string.concat(cur.chars)))
    result -> result
  }
}

fn value(cur: Cursor, tag: String, name: String) -> Result(Cursor, Place) {
  case cursor.peek(cur) {
    Ok("{") -> code_value(cur, name)
    Ok("\"" as quote) | Ok("'" as quote) if tag == "<script" ->
      case cursor.take_until(cursor.advance(cur), quote) {
        Ok(#(_, rest)) -> Ok(cursor.advance(rest))
        Error(Nil) if name == "args" -> Error(Code)
        Error(Nil) -> Error(Other)
      }
    Ok("\"" as quote) | Ok("'" as quote) ->
      quoted(cursor.advance(cur), quote, name, "")
    Ok(_) -> {
      let #(_, rest) = cursor.take_while(cur, is_attribute_char)
      case cursor.is_end(rest) {
        True -> Error(Other)
        False -> Ok(rest)
      }
    }
    Error(Nil) -> Error(Other)
  }
}

/// Reads a value in quotes. `word` is the text after the last white space.
fn quoted(
  cur: Cursor,
  quote: String,
  name: String,
  word: String,
) -> Result(Cursor, Place) {
  case cursor.peek(cur) {
    Error(Nil) if name == "class" -> Error(Class(word))
    Error(Nil) -> Error(Other)
    Ok("{") -> {
      use rest <- result.try(code_value(cur, name))
      quoted(rest, quote, name, "")
    }
    Ok(char) if char == quote -> Ok(cursor.advance(cur))
    Ok(char) -> {
      let word = case cursor.is_space(char) {
        True -> ""
        False -> word <> char
      }
      quoted(cursor.advance(cur), quote, name, word)
    }
  }
}

// BLOCKS ----------------------------------------------------------------------

fn braces(cur: Cursor, open: List(Open)) -> Place {
  let rest = cursor.advance(cur)
  case cursor.peek(rest) {
    Ok("#" as sign) | Ok(":" as sign) | Ok("/" as sign) | Ok("@" as sign) -> {
      let #(name, after) = cursor.take_while(cursor.advance(rest), is_tag_char)
      // `{// a comment` is Gleam code, and it has no name here.
      use <- bool.guard(cursor.is_end(after), Block("{" <> sign <> name, open))
      case cursor.take_expression(rest) {
        Error(Nil) if sign == "#" && name == "slot" -> slot(after, open)
        Error(Nil) -> Code
        Ok(#(_, rest)) ->
          case sign {
            "#" -> content(rest, [OpenBlock(name), ..open])
            "/" if name != "" -> content(rest, close(open, OpenBlock(name)))
            _ -> content(rest, open)
          }
      }
    }
    _ ->
      case expression(cur) {
        Ok(rest) -> content(rest, open)
        Error(place) -> place
      }
  }
}

fn slot(cur: Cursor, open: List(Open)) -> Place {
  let #(name, rest) = cursor.take_while(cursor.skip_space(cur), is_tag_char)
  let call = case open {
    [OpenTag(tag), ..] -> tag
    _ -> ""
  }
  case cursor.is_end(rest) && call != "" {
    True -> Slot(name, call)
    False -> Code
  }
}

// AFTER THE CURSOR ------------------------------------------------------------

/// The part of a name after the cursor.
pub fn rest_of_name(text: String) -> String {
  cursor.take_while(cursor.new(text, 1, 1), is_tag_char).0
}

/// The names of the attributes from the cursor to the end of the tag.
pub fn names_after(text: String) -> List(String) {
  names_loop(cursor.new(text, 1, 1), [])
}

fn names_loop(cur: Cursor, found: List(String)) -> List(String) {
  let cur = cursor.skip_space(cur)
  let #(name, rest) = cursor.take_while(cur, is_attribute_char)
  case cursor.peek(rest) {
    Ok("=") if name != "" ->
      case value(cursor.advance(rest), "", name) {
        Ok(rest) -> names_loop(rest, [name, ..found])
        Error(_) -> [name, ..found]
      }
    _ if name != "" -> names_loop(rest, [name, ..found])
    _ -> found
  }
}
