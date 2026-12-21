//// Small text helpers that the parsers share.

import gleam/int
import gleam/list
import gleam/result
import gleam/string

/// Splits `text` at each `separator` that is not in parentheses, brackets,
/// braces, or a string literal. The parts are not trimmed.
pub fn split_top_level(text: String, separator: String) -> List(String) {
  split_loop(
    string.to_graphemes(text),
    string.to_graphemes(separator),
    0,
    False,
    [],
    [],
  )
}

fn split_loop(
  chars: List(String),
  separator: List(String),
  depth: Int,
  in_string: Bool,
  current: List(String),
  parts: List(String),
) -> List(String) {
  let finish = fn(current) { string.concat(list.reverse(current)) }
  case chars, in_string {
    [], _ -> list.reverse([finish(current), ..parts])
    ["\\", escaped, ..rest], True ->
      split_loop(
        rest,
        separator,
        depth,
        True,
        [escaped, "\\", ..current],
        parts,
      )
    ["\"", ..rest], _ ->
      split_loop(rest, separator, depth, !in_string, ["\"", ..current], parts)
    [char, ..rest], True ->
      split_loop(rest, separator, depth, True, [char, ..current], parts)
    [char, ..rest], False -> {
      case depth == 0 && starts_with(chars, separator) {
        True ->
          split_loop(
            list.drop(chars, list.length(separator)),
            separator,
            depth,
            False,
            [],
            [finish(current), ..parts],
          )
        False -> {
          let depth = case char {
            "(" | "[" | "{" -> depth + 1
            ")" | "]" | "}" -> depth - 1
            _ -> depth
          }
          split_loop(rest, separator, depth, False, [char, ..current], parts)
        }
      }
    }
  }
}

fn starts_with(chars: List(String), prefix: List(String)) -> Bool {
  case chars, prefix {
    _, [] -> True
    [c, ..chars], [p, ..prefix] if c == p -> starts_with(chars, prefix)
    _, _ -> False
  }
}

/// True if `text` is one Gleam name, for example `item` or `_`.
pub fn is_name(text: String) -> Bool {
  case string.to_graphemes(text) {
    [] -> False
    [first, ..] as chars ->
      { is_lower(first) || first == "_" }
      && list.all(chars, fn(c) { is_lower(c) || is_digit(c) || c == "_" })
  }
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

/// Decodes the HTML character references that the spec lists. An unknown
/// reference stays as it is.
pub fn decode_entities(text: String) -> String {
  case string.split_once(text, "&") {
    Error(Nil) -> text
    Ok(#(before, after)) -> {
      let decoded = {
        use #(name, rest) <- result.try(string.split_once(after, ";"))
        use char <- result.map(entity(name))
        char <> decode_entities(rest)
      }
      case decoded {
        Ok(tail) -> before <> tail
        Error(Nil) -> before <> "&" <> decode_entities(after)
      }
    }
  }
}

fn entity(name: String) -> Result(String, Nil) {
  case name {
    "amp" -> Ok("&")
    "lt" -> Ok("<")
    "gt" -> Ok(">")
    "quot" -> Ok("\"")
    "apos" -> Ok("'")
    "nbsp" -> Ok("\u{00A0}")
    "#x" <> hex | "#X" <> hex ->
      int.base_parse(hex, 16) |> result.try(codepoint)
    "#" <> decimal -> int.parse(decimal) |> result.try(codepoint)
    _ -> Error(Nil)
  }
}

fn codepoint(value: Int) -> Result(String, Nil) {
  use point <- result.map(string.utf_codepoint(value))
  string.from_utf_codepoints([point])
}
