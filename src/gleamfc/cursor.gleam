//// A read position in a text. The parsers move a cursor forward one
//// grapheme at a time and keep the line and column for error messages.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/diagnostic.{type Diagnostic, Diagnostic}
import gleamfc/text

pub type Cursor {
  /// `warnings` has the warnings before the cursor, the last one first.
  Cursor(
    chars: List(String),
    line: Int,
    column: Int,
    mode: Mode,
    warnings: List(Diagnostic),
  )
}

/// What a parser does after an error.
pub type Mode {
  /// It stops at the first error.
  Strict
  /// It goes on to find more errors. `errors` has the errors before the
  /// cursor, the last one first. After an error that hides the end of its
  /// element, the cursor is at the end of the input, and `resume` is the next
  /// place where the parser can read again.
  Tolerant(errors: List(Diagnostic), resume: Option(Cursor), stopped: Bool)
}

/// Makes a cursor at the start of `text`. `line` and `column` give the
/// position of the first grapheme in the original file.
pub fn new(text: String, line: Int, column: Int) -> Cursor {
  Cursor(
    chars: text.graphemes(text),
    line:,
    column:,
    mode: Strict,
    warnings: [],
  )
}

/// Makes a cursor at the start of `text` for a parser that finds all errors.
pub fn tolerant(text: String) -> Cursor {
  let mode = Tolerant(errors: [], resume: None, stopped: False)
  Cursor(..new(text, 1, 1), mode:)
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
    ["\n", ..rest] ->
      Cursor(..cursor, chars: rest, line: cursor.line + 1, column: 1)
    [_, ..rest] -> Cursor(..cursor, chars: rest, column: cursor.column + 1)
  }
}

pub fn starts_with(cursor: Cursor, prefix: String) -> Bool {
  case cursor.chars {
    // Most texts differ in the first character, so this check comes first.
    [char, ..] if prefix != "" ->
      string.starts_with(prefix, char)
      && has_prefix(cursor.chars, text.graphemes(prefix))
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
  list.fold(text.graphemes(prefix), cursor, fn(cursor, _) { advance(cursor) })
}

/// Moves forward over a number of graphemes.
pub fn drop(cursor: Cursor, count: Int) -> Cursor {
  case count > 0 {
    True -> drop(advance(cursor), count - 1)
    False -> cursor
  }
}

/// Changes `{if a}` or `{@if a}` at the cursor to `{#if a}`. Each position
/// after the sign stays correct.
pub fn with_block_sign(cursor: Cursor) -> Cursor {
  case cursor.chars {
    ["{", "@", ..rest] -> Cursor(..cursor, chars: ["{", "#", ..rest])
    ["{", ..rest] ->
      Cursor(..cursor, chars: ["{", "#", ..rest], column: cursor.column - 1)
    _ -> cursor
  }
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
  take_until_loop(cursor, text.graphemes(stop), [])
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

/// Finds a string with no closing quote in the expression at the cursor. Such
/// a string ends at a later quote, which starts another string or a value. The
/// result is the cursor on the first quote of the string. `is_open` is True if
/// `take_expression` finds no end.
pub fn open_string(cursor: Cursor, is_open: Bool) -> Result(Cursor, Nil) {
  open_string_loop(cursor, 0, is_open, Error(Nil))
}

/// `first` is the first string that has a wrong character directly after it.
/// Only a string that hides a `}` shows that a quote is missing.
fn open_string_loop(
  cursor: Cursor,
  depth: Int,
  is_open: Bool,
  first: Result(Cursor, Nil),
) -> Result(Cursor, Nil) {
  let next = advance(cursor)
  case cursor.chars {
    [] -> Error(Nil)
    ["\"", ..] -> {
      let #(taken, rest) = take_string(next, [])
      let is_joined = case rest.chars {
        [] -> list.first(taken) != Ok("\"")
        [after, ..] -> !ends_string(after)
      }
      let first = case first, is_joined {
        Error(Nil), True -> Ok(cursor)
        _, _ -> first
      }
      let hides_end = rest.chars == [] || list.contains(taken, "}")
      case is_joined && hides_end, is_open && has_brace_in_line(taken) {
        True, _ -> first
        False, True -> Ok(result.unwrap(first, cursor))
        False, False -> open_string_loop(rest, depth, is_open, first)
      }
    }
    ["/", "/", ..] -> {
      let #(_, rest) = take_while(cursor, fn(char) { char != "\n" })
      open_string_loop(rest, depth, is_open, first)
    }
    ["}", ..] if depth == 0 -> Error(Nil)
    ["}", ..] -> open_string_loop(next, depth - 1, is_open, first)
    ["{", ..] -> open_string_loop(next, depth + 1, is_open, first)
    _ -> open_string_loop(next, depth, is_open, first)
  }
}

/// The text from one cursor to a later one.
pub fn text_between(from: Cursor, to: Cursor) -> String {
  text_between_loop(from, to.line, to.column, [])
}

fn text_between_loop(
  cursor: Cursor,
  line: Int,
  column: Int,
  taken: List(String),
) -> String {
  case cursor.chars {
    [char, ..] if cursor.line != line || cursor.column != column ->
      text_between_loop(advance(cursor), line, column, [char, ..taken])
    _ -> string.concat(list.reverse(taken))
  }
}

/// True if the character can come directly after a string in Gleam.
fn ends_string(char: String) -> Bool {
  is_space(char) || string.contains(")]},<|=!:.-+/", char)
}

/// True if a string with more than one line has a `}` in its first line.
/// `taken` has the characters of the string in reverse order.
fn has_brace_in_line(taken: List(String)) -> Bool {
  let #(line, rest) =
    list.reverse(taken) |> list.split_while(fn(char) { char != "\n" })
  rest != [] && list.contains(line, "}")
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

/// Adds a warning about the text at `at`. The parser goes on at the cursor.
pub fn warn(cursor: Cursor, at: Cursor, message: String) -> Cursor {
  Cursor(..cursor, warnings: [error(at, message), ..cursor.warnings])
}

// MORE THAN ONE ERROR ---------------------------------------------------------

pub fn is_tolerant(cursor: Cursor) -> Bool {
  cursor.mode != Strict
}

/// The errors before the cursor, in the order of the parser.
pub fn errors(cursor: Cursor) -> List(Diagnostic) {
  case cursor.mode {
    Strict -> []
    Tolerant(errors:, ..) -> list.reverse(errors)
  }
}

/// Reports an error that does not hide the text after it. A strict parser
/// stops. A tolerant parser goes on with the cursor in the result.
pub fn report(cursor: Cursor, error: Diagnostic) -> Result(Cursor, Diagnostic) {
  case cursor.mode {
    Strict -> Error(error)
    // The end of the input is not the end of the file, so an error such as a
    // missing closing tag is not real.
    Tolerant(stopped: True, ..) -> Ok(cursor)
    Tolerant(errors:, ..) as mode ->
      Ok(Cursor(..cursor, mode: Tolerant(..mode, errors: [error, ..errors])))
  }
}

/// The same as `report`, for an error that is often only a result of an
/// earlier error. `start` is the start of the element or the block. After an
/// error in it, there is no report.
pub fn report_result(
  cursor: Cursor,
  start: #(Int, Int),
  error: Diagnostic,
) -> Result(Cursor, Diagnostic) {
  use <- bool.guard(has_error_from(cursor, start), Ok(cursor))
  report(cursor, error)
}

/// True if a tolerant parser found an error at `start` or after it.
pub fn has_error_from(cursor: Cursor, start: #(Int, Int)) -> Bool {
  list.any(errors(cursor), fn(error) {
    error.line > start.0 || error.line == start.0 && error.column >= start.1
  })
}

/// Moves a tolerant cursor to the end of the input. The parser can read again
/// at `resume`.
pub fn stop(cursor: Cursor, resume: Option(Cursor)) -> Cursor {
  let mode =
    Tolerant(errors: list.reverse(errors(cursor)), resume:, stopped: True)
  Cursor(..cursor, chars: [], mode:)
}

/// The place where the parser can read again after `stop`.
pub fn resume(cursor: Cursor) -> Result(Cursor, Nil) {
  case cursor.mode {
    Tolerant(errors:, resume: Some(place), ..) -> {
      let mode = Tolerant(errors:, resume: None, stopped: False)
      Ok(Cursor(..place, warnings: cursor.warnings, mode:))
    }
    _ -> Error(Nil)
  }
}
