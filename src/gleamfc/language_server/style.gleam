//// Reads the classes and their rules in the style of a component file.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string
import gleamfc/css
import gleamfc/language_server/outline.{type Symbol, Class, Group}
import gleamfc/language_server/positions.{type Position, type Range, Range}
import gleamfc/sfc

/// The class names in the style.
pub fn classes(source: String) -> List(String) {
  rules(content(source))
  |> list.flat_map(fn(rule) { names(rule.0) })
  |> list.unique
  |> list.sort(string.compare)
}

/// The rules that have a class in their selector.
pub fn rules_of(source: String, class: String) -> List(String) {
  rules(content(source))
  |> list.filter(fn(rule) { list.contains(names(rule.0), class) })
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
  outline.symbols(source)
  |> list.filter(fn(symbol) { symbol.kind == Group })
  |> list.flat_map(selectors)
  |> list.filter_map(fn(range) {
    let #(before, _) = positions.split_at(source, range.end)
    let #(_, selector) = positions.split_at(before, range.start)
    let parts = string.split(css.blank_comments(selector), ".")
    case places_loop(parts, class, range.start, []) {
      [] -> Error(Nil)
      found -> Ok(#(selector, found))
    }
  })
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
      let found = case class_at_start(next) == class {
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

/// Each selector with the body of its rule, also for a rule in a rule.
fn rules(chars: List(String)) -> List(#(String, String)) {
  case chars {
    [] -> []
    _ -> {
      let #(prelude, stop, rest) = css.read_prelude(chars, 0, [])
      case stop {
        "{" -> {
          let #(body, rest) = css.read_block(rest, 0, [])
          let selector = string.trim(prelude)
          [#(selector, body), ..rules(string.to_graphemes(body))]
          |> list.append(rules(rest))
        }
        _ -> rules(rest)
      }
    }
  }
}

/// The classes in a selector.
fn names(selector: String) -> List(String) {
  case string.starts_with(selector, "@") {
    True -> []
    False ->
      string.split(selector, ".")
      |> list.drop(1)
      |> list.map(class_at_start)
      |> list.filter(fn(name) { name != "" })
  }
}

/// The characters of a class name at the start of a text.
pub fn class_at_start(text: String) -> String {
  string.to_graphemes(text) |> list.take_while(is_class_char) |> string.concat
}

fn is_class_char(char: String) -> Bool {
  !string.contains(" \t\n.:#<>+~,[](){}=;*&\"'", char)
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
          True -> string.drop_start(line, string.length(last))
          False -> string.trim_start(line)
        }
      })
      |> string.join("\n")
  }
}
