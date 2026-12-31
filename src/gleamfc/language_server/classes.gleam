//// Renames a class, and finds its uses, in the markup and in the style of a
//// component file. It uses only the text of the file.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleamfc/css
import gleamfc/language_server/place.{Attribute, Class, OpenCode}
import gleamfc/language_server/positions.{type Position, type Range, Range}
import gleamfc/language_server/style
import gleamfc/text

/// The class at the cursor, with its place. The cursor can be in the markup or
/// in a selector.
pub fn at(source: String, at: Position) -> Result(#(String, Range), Nil) {
  let source = string.replace(source, "\r\n", "\n")
  let #(before, after) = positions.split_at(source, at)
  let start = string.reverse(before) |> css.class_at_start |> string.reverse
  let class = start <> css.class_at_start(after)
  use <- bool.guard(class == "", Error(Nil))
  let before = string.drop_end(before, string.length(start))
  let after =
    text.drop_start(after, string.length(class) - string.length(start))
  let character = at.character - positions.utf16_length(start)
  let from = positions.Position(..at, character:)
  let range = Range(from, positions.after(from, class))
  let is_class =
    is_use(before, class, after)
    || list.contains(style.all_places_of(source, class), range)
  case is_class {
    True -> Ok(#(class, range))
    False -> Error(Nil)
  }
}

/// The places of a class in the markup.
pub fn uses(source: String, class: String) -> List(Range) {
  use #(before, after) <- list.filter_map(occurrences(source, class))
  case is_use(before, class, after) {
    True -> {
      let start = positions.after(positions.Position(0, 0), before)
      Ok(Range(start, positions.after(start, class)))
    }
    False -> Error(Nil)
  }
}

/// The places that a new name changes. The result is an error with the reason
/// if the rename cannot be complete.
pub fn rename(
  source: String,
  class: String,
  to new_name: String,
) -> Result(List(Range), String) {
  let source = string.replace(source, "\r\n", "\n")
  let rules = style.all_places_of(source, class)
  let found = uses(source, class)
  let exists =
    style.all_places_of(source, new_name) != [] || uses(source, new_name) != []
  let is_correct = is_class_name(new_name)
  let problem = case
    style.is_global(source, class),
    line_in_code(source, class)
  {
    _, _ if new_name == class -> None
    _, _ if !is_correct ->
      Some("\"" <> new_name <> "\" is not a correct name for a class.")
    _, _ if exists ->
      Some("This file already has the class \"" <> new_name <> "\".")
    _, _ if rules == [] ->
      Some("The style of this file has no rule for \"" <> class <> "\".")
    True, _ ->
      Some("\"" <> class <> "\" is a global class. Other files can use it.")
    _, Some(line) ->
      Some(
        "The expression on line "
        <> int.to_string(line)
        <> " also has \""
        <> class
        <> "\". Rename this class by hand.",
      )
    _, _ if found == [] ->
      Some(
        "The markup of this file does not have \""
        <> class
        <> "\". Its name can come from an expression.",
      )
    _, _ -> None
  }
  case problem {
    Some(problem) -> Error(problem)
    None -> Ok(list.append(found, rules))
  }
}

/// The line of a class expression that has the class in a string.
fn line_in_code(source: String, class: String) -> Option(Int) {
  occurrences(source, class)
  |> list.find_map(fn(found) {
    let #(before, _) = found
    case place.at_exact_end(before) {
      OpenCode(code:, in_class: True, ..) ->
        case is_in_string(text.graphemes(code)) {
          True -> Ok(list.length(string.split(before, "\n")))
          False -> Error(Nil)
        }
      _ -> Error(Nil)
    }
  })
  |> option.from_result
}

fn is_in_string(code: List(String)) -> Bool {
  case list.drop_while(code, fn(char) { char != "\"" }) {
    [] -> False
    [_, ..rest] ->
      case text.take_string(rest, "\"", []) {
        #(["\"", ..], after) -> is_in_string(after)
        _ -> True
      }
  }
}

/// True if the text between `before` and `after` is a class of the markup.
fn is_use(before: String, class: String, after: String) -> Bool {
  use <- bool.guard(!is_word_end(after), False)
  case place.at_end(before <> class) {
    // `{kind}card` is a part of a name.
    Class(prefix:) if prefix == class -> !string.ends_with(before, "}")
    Attribute(prefix:, ..) -> prefix == "class:" <> class
    _ -> False
  }
}

fn is_word_end(after: String) -> Bool {
  after == ""
  || list.any([" ", "\n", "\t", "\"", "'", "=", ">", "/"], string.starts_with(
    after,
    _,
  ))
}

/// The texts before and after each place that has the name as a full word.
fn occurrences(source: String, class: String) -> List(#(String, String)) {
  use <- bool.guard(class == "", [])
  occurrences_loop(source, class, "", [])
}

fn occurrences_loop(
  source: String,
  class: String,
  before: String,
  found: List(#(String, String)),
) -> List(#(String, String)) {
  case string.split_once(source, class) {
    Error(Nil) -> list.reverse(found)
    Ok(#(start, after)) -> {
      let before = before <> start
      let is_word =
        is_word_end(after)
        && {
          before == ""
          || list.any([" ", "\n", "\t", "\"", "'", ":", "}"], string.ends_with(
            before,
            _,
          ))
        }
      let found = case is_word {
        True -> [#(before, after), ..found]
        False -> found
      }
      occurrences_loop(after, class, before <> class, found)
    }
  }
}

/// True for a name that needs no escape in CSS.
fn is_class_name(name: String) -> Bool {
  let is_correct = fn(codepoint) {
    let code = string.utf_codepoint_to_int(codepoint)
    let char = string.from_utf_codepoints([codepoint])
    code > 127 || char == "-" || text.is_name_char(string.lowercase(char))
  }
  let start = case name {
    "-" <> rest -> rest
    _ -> name
  }
  let is_digit = string.contains("0123456789", string.slice(start, 0, 1))
  start != ""
  && !is_digit
  && list.all(string.to_utf_codepoints(name), is_correct)
}
