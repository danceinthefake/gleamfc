//// Small text helpers that the parsers share.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string

/// Splits Gleam code at each `separator` that is not in parentheses,
/// brackets, braces, or a string literal. A space in the separator matches
/// each white space character. The parts are not trimmed.
pub fn split_top_level(text: String, separator: String) -> List(String) {
  split(text, separator, ["\""])
}

/// The same as `split_top_level`, for CSS. There, a string can also have
/// single quotes.
pub fn split_css(text: String, separator: String) -> List(String) {
  split(text, separator, ["\"", "'"])
}

fn split(
  text: String,
  separator: String,
  quotes: List(String),
) -> List(String) {
  // A text without a group or a string needs no search for their ends.
  let is_flat =
    !string.contains(separator, " ")
    && !list.any(["(", "[", "{", "\"", "'", "\\", "}", "]", ")"], fn(char) {
      string.contains(text, char)
    })
  use <- bool.lazy_guard(is_flat, fn() { string.split(text, separator) })
  // Most texts do not have the separator.
  let is_whole =
    !string.contains(separator, " ") && !string.contains(text, separator)
  use <- bool.guard(is_whole, [text])
  split_loop(graphemes(text), graphemes(separator), quotes, 0, [], [])
}

fn split_loop(
  chars: List(String),
  separator: List(String),
  quotes: List(String),
  depth: Int,
  current: List(String),
  parts: List(String),
) -> List(String) {
  let finish = fn(current) { string.concat(list.reverse(current)) }
  case chars {
    [] -> list.reverse([finish(current), ..parts])
    ["\\", escaped, ..rest] ->
      split_loop(
        rest,
        separator,
        quotes,
        depth,
        [escaped, "\\", ..current],
        parts,
      )
    [char, ..rest] ->
      case
        depth == 0 && starts_with(chars, separator),
        list.contains(quotes, char)
      {
        True, _ ->
          split_loop(
            list.drop(chars, list.length(separator)),
            separator,
            quotes,
            depth,
            [],
            [finish(current), ..parts],
          )
        False, True -> {
          let #(current, rest) = take_string(rest, char, [char, ..current])
          split_loop(rest, separator, quotes, depth, current, parts)
        }
        False, False -> {
          let depth = case char {
            "(" | "[" | "{" -> depth + 1
            ")" | "]" | "}" -> depth - 1
            _ -> depth
          }
          split_loop(rest, separator, quotes, depth, [char, ..current], parts)
        }
      }
  }
}

/// Moves the rest of a string literal, with its closing `quote`, from
/// `chars` to the front of `taken`. Returns `taken` and the other
/// characters. An escaped quote does not close the string.
pub fn take_string(
  chars: List(String),
  quote: String,
  taken: List(String),
) -> #(List(String), List(String)) {
  case chars {
    [] -> #(taken, [])
    ["\\", escaped, ..rest] ->
      take_string(rest, quote, [escaped, "\\", ..taken])
    [char, ..rest] if char == quote -> #([char, ..taken], rest)
    [char, ..rest] -> take_string(rest, quote, [char, ..taken])
  }
}

fn starts_with(chars: List(String), prefix: List(String)) -> Bool {
  case chars, prefix {
    _, [] -> True
    [c, ..chars], [" ", ..prefix] ->
      { c == " " || c == "\n" || c == "\t" } && starts_with(chars, prefix)
    [c, ..chars], [p, ..prefix] if c == p -> starts_with(chars, prefix)
    _, _ -> False
  }
}

const reserved_words = [
  "as", "assert", "auto", "case", "const", "delegate", "derive", "echo", "else",
  "fn", "if", "implement", "import", "let", "macro", "opaque", "panic", "pub",
  "test", "todo", "type", "use",
]

/// True if `name` can be the label of a Gleam argument.
pub fn is_label(name: String) -> Bool {
  is_name(name) && !list.contains(reserved_words, name)
}

/// True if `text` is one Gleam name, for example `item` or `_`.
pub fn is_name(text: String) -> Bool {
  case graphemes(text) {
    [] -> False
    [first, ..] as chars ->
      { is_lower(first) || first == "_" } && list.all(chars, is_name_char)
  }
}

/// True if `name` can be one part of a Gleam module name.
pub fn is_module_segment(name: String) -> Bool {
  is_label(name) && !string.starts_with(name, "_")
}

/// True if a Gleam name can have this character.
pub fn is_name_char(char: String) -> Bool {
  is_lower(char) || is_digit(char) || char == "_"
}

fn is_lower(char: String) -> Bool {
  string.contains("abcdefghijklmnopqrstuvwxyz", char) && char != ""
}

fn is_digit(char: String) -> Bool {
  string.contains("0123456789", char) && char != ""
}

/// Changes a string into a Gleam string literal, with quotes.
pub fn gleam_string(text: String) -> String {
  let escaped =
    text
    |> string.replace("\\", "\\\\")
    |> string.replace("\"", "\\\"")
    |> string.replace("\n", "\\n")
    |> string.replace("\r", "\\r")
    |> string.replace("\t", "\\t")
  "\"" <> escaped <> "\""
}

/// The text without its first characters. In many versions of the standard
/// library, `string.drop_start` cuts at the wrong place on JavaScript if the
/// dropped part has a character that is not ASCII, for example `—`.
pub fn drop_start(text: String, count: Int) -> String {
  // The text starts with `dropped`, so the split is at the first character.
  // This does not read the rest of the text, which can be a full file.
  let dropped = string.slice(text, 0, count)
  case string.split_once(text, dropped) {
    Ok(#("", rest)) if count > 0 -> rest
    _ -> text
  }
}

/// The characters of a text. The result is the same as the one of
/// `string.to_graphemes`, but this function is much faster for a text that has
/// mostly ASCII characters. Each parser starts with it.
pub fn graphemes(text: String) -> List(String) {
  graphemes_of(text, string.to_graphemes)
}

/// The number of characters. It is the same as `string.length`, but faster.
pub fn length(text: String) -> Int {
  list.length(graphemes(text))
}

@external(erlang, "gleamfc_text_ffi", "graphemes")
@external(javascript, "../gleamfc_text_ffi.mjs", "graphemes")
fn graphemes_of(text: String, slow: fn(String) -> List(String)) -> List(String)

/// The text before the first line break.
pub fn first_line(text: String) -> String {
  case string.split_once(text, "\n") {
    Ok(#(line, _)) -> line
    Error(Nil) -> text
  }
}

/// The line and the column of the character after the text `before`.
pub fn position(before: String) -> #(Int, Int) {
  let lines = string.split(before, "\n")
  let last = list.last(lines) |> result.unwrap("")
  #(list.length(lines), string.length(last) + 1)
}

/// The line and the column of each opening tag of an element in the markup.
pub fn tag_places(markup: String, tag: String) -> List(#(Int, Int)) {
  let tag = "<" <> tag
  let #(_, _, found) =
    string.split(markup, tag)
    |> list.fold(#("", True, []), fn(state, part) {
      let #(before, is_first, found) = state
      let is_tag =
        !is_first
        && list.contains(
          [">", " ", "\n", "\r", "\t", "/"],
          string.slice(part, 0, 1),
        )
      let found = case is_tag {
        True -> [position(before), ..found]
        False -> found
      }
      let before = case is_first {
        True -> part
        False -> before <> tag <> part
      }
      #(before, False, found)
    })
  list.reverse(found)
}
