//// Reads the classes and their rules in the style of a component file.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import gleamfc/css
import gleamfc/language_server/outline.{type Symbol, Class, Group}
import gleamfc/language_server/positions.{
  type Position, type Range, Position, Range,
}
import gleamfc/sfc
import gleamfc/text

/// The class names in the style.
pub fn classes(source: String) -> List(String) {
  css.rules(content(source))
  |> list.flat_map(fn(rule) { css.classes(rule.0) })
  |> list.unique
  |> list.sort(string.compare)
}

/// The rules that have a class in their selector.
pub fn rules_of(source: String, class: String) -> List(String) {
  css.rules(content(source))
  |> list.filter(fn(rule) { list.contains(css.classes(rule.0), class) })
  |> list.map(fn(rule) { rule.0 <> " {" <> dedent(rule.1) <> "}" })
}

/// The first place of a class in each selector that has it, in the order of
/// the file.
pub fn places_of(source: String, class: String) -> List(Range) {
  places(source, class)
  |> list.filter_map(fn(selector) { list.first(selector.1) })
}

/// All places of a class in the selectors.
pub fn all_places_of(source: String, class: String) -> List(Range) {
  list.flat_map(places(source, class), fn(selector) { selector.1 })
}

/// True if a rule of the class also applies to other files.
pub fn is_global(source: String, class: String) -> Bool {
  let has_attribute =
    sfc.only_block(source, "style")
    |> result.try(fn(block) { list.key_find(block.attributes, "global") })
    |> result.is_ok
  has_attribute
  || list.any(places(source, class), fn(selector) {
    string.contains(selector.0, ":global(")
  })
}

/// The selectors that have a class, with its places.
fn places(source: String, class: String) -> List(#(String, List(Range))) {
  let source = string.replace(source, "\r\n", "\n")
  use <- bool.guard(!string.contains(source, "." <> class), [])
  let lines =
    string.split(source, "\n")
    |> list.index_map(fn(line, index) { #(index, line) })
    |> dict.from_list
  outline.symbols(source)
  |> list.filter(fn(symbol) { symbol.kind == Group })
  |> list.flat_map(selectors)
  |> list.filter_map(fn(range) {
    let selector = text_in(lines, range)
    let parts = string.split(css.blank_comments(selector), ".")
    case places_loop(parts, class, range.start, []) {
      [] -> Error(Nil)
      found -> Ok(#(selector, found))
    }
  })
}

/// The text of a range. It reads only the lines of the range, because a style
/// can have many selectors.
fn text_in(lines: Dict(Int, String), range: Range) -> String {
  let Range(start:, end:) = range
  let count = end.line - start.line + 1
  let text =
    list.repeat(start.line, count)
    |> list.index_map(int.add)
    |> list.filter_map(dict.get(lines, _))
    |> string.join("\n")
  let #(text, _) =
    positions.split_at(text, Position(end.line - start.line, end.character))
  positions.split_at(text, Position(0, start.character)).1
}

/// `parts` is the selector without its dots. A class is at the start of each
/// part after the first one. `at` is the place of the first part.
fn places_loop(
  parts: List(String),
  class: String,
  at: Position,
  found: List(Range),
) -> List(Range) {
  case parts {
    [part, next, ..rest] -> {
      let start = positions.after(at, part <> ".")
      let found = case css.class_at_start(next) == class {
        True -> [Range(start, positions.after(start, class)), ..found]
        False -> found
      }
      places_loop([next, ..rest], class, start, found)
    }
    _ -> list.reverse(found)
  }
}

/// The places of all selectors in an item of the outline.
fn selectors(symbol: Symbol) -> List(Range) {
  let inside = list.flat_map(symbol.children, selectors)
  case symbol.kind {
    Class -> [symbol.name_range, ..inside]
    _ -> inside
  }
}

fn content(source: String) -> List(String) {
  sfc.only_block(source, "style")
  |> result.map(fn(block) { css.blank_comments(block.content) })
  |> result.unwrap("")
  |> string.to_graphemes
}

/// Removes the white space that all lines of a rule body have.
fn dedent(body: String) -> String {
  let lines = string.split(body, "\n")
  let last = list.last(lines) |> result.unwrap("")
  case list.length(lines) > 1 && string.trim(last) == "" {
    False -> body
    True ->
      list.map(lines, fn(line) {
        case string.starts_with(line, last) {
          True -> text.drop_start(line, string.length(last))
          False -> string.trim_start(line)
        }
      })
      |> string.join("\n")
  }
}
