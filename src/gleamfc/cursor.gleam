//// A read position in a text. The parsers move a cursor forward one
//// grapheme at a time and keep the line and column for error messages.

import gleam/list
import gleam/string
import gleamfc/diagnostic.{type Diagnostic, Diagnostic}

pub type Cursor {
  Cursor(chars: List(String), line: Int, column: Int)
}

/// Makes a cursor at the start of `text`. `line` and `column` give the
/// position of the first grapheme in the original file.
pub fn new(text: String, line: Int, column: Int) -> Cursor {
  Cursor(chars: string.to_graphemes(text), line:, column:)
}

pub fn is_end(cursor: Cursor) -> Bool {
  cursor.chars == []
}

pub fn peek(cursor: Cursor) -> Result(String, Nil) {
  list.first(cursor.chars)
}

/// Moves one grapheme forward. At the end, the cursor does not change.
pub fn advance(cursor: Cursor) -> Cursor {
  case cursor.chars {
    [] -> cursor
    ["\n", ..rest] -> Cursor(chars: rest, line: cursor.line + 1, column: 1)
    [_, ..rest] -> Cursor(..cursor, chars: rest, column: cursor.column + 1)
  }
}

pub fn starts_with(cursor: Cursor, prefix: String) -> Bool {
  case cursor.chars {
    // Most texts differ in the first character, so this check comes first.
    [char, ..] if prefix != "" ->
      string.starts_with(prefix, char)
      && has_prefix(cursor.chars, string.to_graphemes(prefix))
    _ -> prefix == ""
  }
}

fn has_prefix(chars: List(String), prefix: List(String)) -> Bool {
  case chars, prefix {
    _, [] -> True
    [c, ..chars], [p, ..prefix] if c == p -> has_prefix(chars, prefix)
    _, _ -> False
  }
}

/// Moves forward over `prefix`. Call it only after `starts_with` is True.
pub fn skip(cursor: Cursor, prefix: String) -> Cursor {
  list.fold(string.to_graphemes(prefix), cursor, fn(cursor, _) {
    advance(cursor)
  })
}

pub fn is_space(char: String) -> Bool {
  char == " " || char == "\n" || char == "\t" || char == "\r"
}

pub fn skip_space(cursor: Cursor) -> Cursor {
  let #(_, cursor) = take_while(cursor, is_space)
  cursor
}

/// Takes graphemes while `keep` is True and returns them as one string.
pub fn take_while(
  cursor: Cursor,
  keep: fn(String) -> Bool,
) -> #(String, Cursor) {
  take_while_loop(cursor, keep, [])
}

fn take_while_loop(
  cursor: Cursor,
  keep: fn(String) -> Bool,
  taken: List(String),
) -> #(String, Cursor) {
  case cursor.chars {
    [char, ..] -> {
      case keep(char) {
        True -> take_while_loop(advance(cursor), keep, [char, ..taken])
        False -> #(string.concat(list.reverse(taken)), cursor)
      }
    }
    [] -> #(string.concat(list.reverse(taken)), cursor)
  }
}

/// Takes graphemes until the text at the cursor starts with `stop`. The
/// cursor stays on the first grapheme of `stop`. If `stop` is not found,
/// the result is an error.
pub fn take_until(
  cursor: Cursor,
  stop: String,
) -> Result(#(String, Cursor), Nil) {
  take_until_loop(cursor, string.to_graphemes(stop), [])
}

fn take_until_loop(
  cursor: Cursor,
  stop: List(String),
  taken: List(String),
) -> Result(#(String, Cursor), Nil) {
  case has_prefix(cursor.chars, stop), cursor.chars {
    True, _ -> Ok(#(string.concat(list.reverse(taken)), cursor))
    False, [] -> Error(Nil)
    False, [char, ..] -> take_until_loop(advance(cursor), stop, [char, ..taken])
  }
}

/// Takes a Gleam expression up to the `}` that matches an `{` before the
/// cursor. The cursor moves past the `}`. Braces in strings and in comments
/// do not count. After a comment, the expression ends with a line break, so
/// that the code after it does not become a part of the comment.
pub fn take_expression(cursor: Cursor) -> Result(#(String, Cursor), Nil) {
  expression_loop(cursor, 0, False, [])
}

fn expression_loop(
  cursor: Cursor,
  depth: Int,
  has_comment: Bool,
  taken: List(String),
) -> Result(#(String, Cursor), Nil) {
  let next = advance(cursor)
  case cursor.chars {
    [] -> Error(Nil)
    ["\"", ..] -> {
      let #(string, rest) = take_string(next, ["\"", ..taken])
      expression_loop(rest, depth, has_comment, string)
    }
    ["/", "/", ..] -> {
      let #(comment, rest) = take_while(cursor, fn(char) { char != "\n" })
      expression_loop(rest, depth, True, [comment, ..taken])
    }
    ["}", ..] if depth == 0 -> {
      let code = string.trim(string.concat(list.reverse(taken)))
      case has_comment {
        True -> Ok(#(code <> "\n", next))
        False -> Ok(#(code, next))
      }
    }
    ["}", ..] -> expression_loop(next, depth - 1, has_comment, ["}", ..taken])
    ["{", ..] -> expression_loop(next, depth + 1, has_comment, ["{", ..taken])
    [char, ..] -> expression_loop(next, depth, has_comment, [char, ..taken])
  }
}

/// Takes the rest of a Gleam string literal, with its closing quote.
fn take_string(cursor: Cursor, taken: List(String)) -> #(List(String), Cursor) {
  let next = advance(cursor)
  case cursor.chars {
    [] -> #(taken, cursor)
    ["\\", escaped, ..] -> take_string(advance(next), [escaped, "\\", ..taken])
    ["\"", ..] -> #(["\"", ..taken], next)
    [char, ..] -> take_string(next, [char, ..taken])
  }
}

pub fn error(cursor: Cursor, message: String) -> Diagnostic {
  Diagnostic(message:, line: cursor.line, column: cursor.column)
}
