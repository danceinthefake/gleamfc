//// Reads the tags of the blocks in a text, and moves lines of markup. The code
//// actions of gleamfc use it. The text must have no error that gleamfc reports.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string
import gleamfc/cursor.{type Cursor}
import gleamfc/text

/// `{#...}`, `{:...}`, `{/...}`, or `{@...}`. The code has no braces.
pub type Tag {
  Tag(code: String, start: Cursor, end: Cursor)
}

/// The tags of the blocks in a text, in the order of the text.
pub fn tags(cur: Cursor, found: List(Tag)) -> List(Tag) {
  let #(_, cur) =
    cursor.take_while(cur, fn(char) { char != "<" && char != "{" })
  use <- bool.lazy_guard(cursor.is_end(cur), fn() { list.reverse(found) })
  let next = cursor.advance(cur)
  case cursor.peek(cur), cursor.peek(next) {
    Ok("<"), _ -> tags(after_raw_text(cur, next), found)
    _, sign ->
      case cursor.take_expression(next) {
        Error(Nil) -> list.reverse(found)
        Ok(#(code, end)) ->
          case sign {
            Ok("#") | Ok(":") | Ok("/") | Ok("@") if code != "" -> {
              // `{// note` is an expression that starts with a comment.
              case string.starts_with(code, "//") {
                True -> tags(end, found)
                False -> tags(end, [Tag(code:, start: cur, end:), ..found])
              }
            }
            _ -> tags(end, found)
          }
      }
  }
}

/// The place after a comment, a script, or a style that starts at the cursor.
/// For each other tag, it is the place after the `<`.
fn after_raw_text(cur: Cursor, next: Cursor) -> Cursor {
  let stop = case
    cursor.starts_with(cur, "<!--"),
    cursor.starts_with(cur, "<script"),
    cursor.starts_with(cur, "<style")
  {
    True, _, _ -> "-->"
    _, True, _ -> "</script>"
    _, _, True -> "</style>"
    _, _, _ -> ""
  }
  use <- bool.guard(stop == "", next)
  case cursor.take_until(cur, stop) {
    Ok(#(_, rest)) -> cursor.skip(rest, stop)
    Error(Nil) -> next
  }
}

/// True if the markup has an element where each white space has a meaning.
pub fn has_raw_text(body: String) -> Bool {
  ["<pre", "<textarea", "<script", "<style"]
  |> list.any(string.contains(body, _))
}

/// The white space at the start of the last line, if the line has no more.
pub fn indentation(before: String) -> Result(String, Nil) {
  let line = string.split(before, "\n") |> list.last |> result.unwrap("")
  case string.trim(line) {
    "" -> Ok(line)
    _ -> Error(Nil)
  }
}

/// Changes the indentation of a part of the markup, but not of its first line.
/// Lines in a string or in the value of an attribute do not move, because white
/// space has a meaning there.
pub fn move(markup: String, from: String, to: String) -> String {
  lines(string.to_graphemes(markup), [], [], False, [])
  |> list.index_map(fn(line, index) {
    let #(line, is_fixed) = line
    case index > 0 && !is_fixed && string.starts_with(line, from) {
      True -> to <> text.drop_start(line, string.length(from))
      False -> line
    }
  })
  |> string.join("\n")
}

/// Where a character of the markup is. The text has no mode.
type Mode {
  InComment
  InTag
  /// The value of an attribute, with its quote.
  InValue(quote: String)
  InCode
  InString
}

/// The lines of a branch. The second part is True if the line starts in a
/// string or in the value of an attribute, where white space has a meaning.
fn lines(
  chars: List(String),
  modes: List(Mode),
  line: List(String),
  is_fixed: Bool,
  found: List(#(String, Bool)),
) -> List(#(String, Bool)) {
  let end = fn() { #(string.concat(list.reverse(line)), is_fixed) }
  case chars, modes {
    [], _ -> list.reverse([end(), ..found])
    ["\n", ..rest], _ -> {
      let is_fixed = case modes {
        [InString, ..] | [InValue(_), ..] -> True
        _ -> False
      }
      lines(rest, modes, [], is_fixed, [end(), ..found])
    }
    ["\\", char, ..rest], [InString, ..] if char != "\n" ->
      lines(rest, modes, [char, "\\", ..line], is_fixed, found)
    ["/", "/", ..rest], [InCode, ..] -> {
      let #(comment, rest) = list.split_while(rest, fn(char) { char != "\n" })
      let line = [string.concat(comment), "//", ..line]
      lines(rest, modes, line, is_fixed, found)
    }
    [char, ..rest], _ -> {
      let modes = next_modes(char, rest, modes)
      lines(rest, modes, [char, ..line], is_fixed, found)
    }
  }
}

fn next_modes(
  char: String,
  rest: List(String),
  modes: List(Mode),
) -> List(Mode) {
  case modes, char {
    [InString, ..outer], "\"" -> outer
    [InString, ..], _ -> modes
    [InCode, ..outer], "}" -> outer
    [InCode, ..], "\"" -> [InString, ..modes]
    [InComment, ..outer], "-" ->
      case rest {
        ["-", ">", ..] -> outer
        _ -> modes
      }
    [InComment, ..], _ -> modes
    _, "{" -> [InCode, ..modes]
    [InCode, ..], _ -> modes
    [InValue(quote:), ..outer], _ if char == quote -> outer
    [InValue(_), ..], _ -> modes
    [InTag, ..outer], ">" -> outer
    [InTag, ..], "\"" | [InTag, ..], "'" -> [InValue(char), ..modes]
    [InTag, ..], _ -> modes
    [], "<" ->
      case rest {
        ["!", "-", "-", ..] -> [InComment]
        [next, ..] ->
          case cursor.is_space(next) {
            True -> []
            False -> [InTag]
          }
        [] -> []
      }
    [], _ -> []
  }
}
