//// Finds Gleam code that is not complete, for example `name <>` or
//// `list.length(items`. Without this check, Gleam reports the generated code
//// after it, and the user did not write that code.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/text

/// The operators that need a value on their two sides.
const operators = [
  "&&", "||", "<>", "==", "!=", "|>", "<=", ">=", "<", ">", "+", "-", "*", "/",
  "%", "+.", "-.", "*.", "/.", "<.", ">.", "<=.", ">=.",
]

/// The operators that can never start an expression. A `-` can start a number,
/// and `<<` starts a bit array.
const inner_operators = ["&&", "||", "<>", "==", "!=", "|>", "<=", ">=", "%"]

/// Returns the message for the first problem and its place: the number of
/// characters before it.
pub fn problem(code: String) -> Result(#(String, Int), Nil) {
  let read = read(code)
  let text = string.concat(list.map(read.code, fn(item) { item.0 }))
  // JavaScript and markup have messages of their own.
  let is_other =
    string.contains(text, "'")
    || string.contains(text, "`")
    || string.contains(text, "</")
    || string.contains(text, "/>")
  use <- bool.guard(is_other || read.end != InCode, Error(Nil))
  let bracket =
    option.to_result(read.wrong, Nil)
    |> result.lazy_or(fn() { list.last(read.open) })
  case bracket {
    Ok(#(bracket, at)) -> Ok(#(no_pair(bracket), at))
    Error(Nil) ->
      result.lazy_or(operator_at_end(read.code), fn() {
        operator_at_start(read.code, text)
      })
  }
}

/// The text that makes the start of an expression complete. The result is an
/// error in a string and in a comment, because no name is possible there.
pub fn ending(code: String) -> Result(String, Nil) {
  let read = read(code)
  use <- bool.guard(read.end != InCode || read.wrong != None, Error(Nil))
  let brackets =
    list.map(read.open, fn(bracket) { pair(bracket.0) }) |> string.concat
  let before = string.concat(list.map(read.code, fn(item) { item.0 }))
  let needs_value =
    result.is_ok(operator_at_end(read.code))
    || list.any(["->", "=", ":", "("], string.ends_with(
      string.trim_end(before),
      _,
    ))
  case string.trim(before), needs_value {
    // The cursor must be directly before the value.
    "", _ -> Ok("todo")
    _, True -> Ok(" todo" <> brackets)
    _, False -> Ok(brackets)
  }
}

// OPERATORS -------------------------------------------------------------------

type Characters =
  List(#(String, Int))

fn operator_at_end(code: Characters) -> Result(#(String, Int), Nil) {
  let signs =
    list.reverse(code)
    |> list.drop_while(fn(item) { string.trim(item.0) == "" })
    |> list.take_while(fn(item) { string.contains("&|<>=!+-*/%.", item.0) })
    |> list.reverse
  let sign = string.concat(list.map(signs, fn(item) { item.0 }))
  use first <- result.try(list.first(signs))
  case list.contains(["!", "|", ..operators], sign) {
    True -> Ok(#("There is no value after " <> sign <> ".", first.1))
    False -> Error(Nil)
  }
}

fn operator_at_start(
  code: Characters,
  text: String,
) -> Result(#(String, Int), Nil) {
  let start = string.trim_start(text)
  use sign <- result.try(
    list.find(inner_operators, string.starts_with(start, _)),
  )
  use first <- result.map(
    list.find(code, fn(item) { string.trim(item.0) != "" }),
  )
  #("There is no value before " <> sign <> ".", first.1)
}

// BRACKETS --------------------------------------------------------------------

type End {
  InCode
  InString
  InComment
}

type Read {
  Read(
    /// The characters that are not in a string or a comment, with their places.
    /// A string is only its two quotes.
    code: Characters,
    /// The brackets with no end. The first one is the innermost one.
    open: Characters,
    /// The first bracket with no pair, if a closing bracket shows it.
    wrong: Option(#(String, Int)),
    end: End,
  )
}

fn read(code: String) -> Read {
  let read =
    read_loop(text.graphemes(code), 0, InCode, Read([], [], None, InCode))
  Read(..read, code: list.reverse(read.code))
}

fn read_loop(chars: List(String), at: Int, place: End, read: Read) -> Read {
  let add = fn(char) { Read(..read, code: [#(char, at), ..read.code]) }
  case place, chars {
    _, [] -> Read(..read, end: place)
    InString, ["\\", _, ..rest] -> read_loop(rest, at + 2, InString, read)
    InString, ["\"", ..rest] -> read_loop(rest, at + 1, InCode, add("\""))
    InComment, ["\n", ..rest] -> read_loop(rest, at + 1, InCode, add("\n"))
    InCode, ["\"", ..rest] -> read_loop(rest, at + 1, InString, add("\""))
    InCode, ["/", "/", ..rest] -> read_loop(rest, at + 2, InComment, read)
    InCode, [char, ..rest] ->
      read_loop(rest, at + 1, InCode, bracket(add(char), char, at))
    _, [_, ..rest] -> read_loop(rest, at + 1, place, read)
  }
}

fn bracket(read: Read, char: String, at: Int) -> Read {
  case char, read.open {
    "(", _ | "[", _ | "{", _ -> Read(..read, open: [#(char, at), ..read.open])
    ")", [#("(", _), ..open]
    | "]", [#("[", _), ..open]
    | "}", [#("{", _), ..open]
    -> Read(..read, open:)
    ")", [] | "]", [] | "}", [] ->
      Read(..read, wrong: option.or(read.wrong, Some(#(char, at))))
    // Another bracket closes, so the innermost open one has no end.
    ")", [open, ..] | "]", [open, ..] | "}", [open, ..] ->
      Read(..read, wrong: option.or(read.wrong, Some(open)))
    _, _ -> read
  }
}

fn no_pair(bracket: String) -> String {
  let side = case string.contains("([{", bracket) {
    True -> "closing"
    False -> "opening"
  }
  "This " <> bracket <> " has no " <> side <> " " <> pair(bracket) <> "."
}

fn pair(bracket: String) -> String {
  case bracket {
    "(" -> ")"
    "[" -> "]"
    "{" -> "}"
    ")" -> "("
    "]" -> "["
    _ -> "{"
  }
}
