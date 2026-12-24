//// Reads the classes and their rules in the style of a component file.

import gleam/list
import gleam/result
import gleam/string
import gleamfc/css
import gleamfc/language_server/outline.{type Symbol, Class, Group}
import gleamfc/language_server/positions.{type Range, Range}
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

/// The places of a class in the selectors of the style, in the order of the
/// file. Each rule gives one place.
pub fn places_of(source: String, class: String) -> List(Range) {
  let source = string.replace(source, "\r\n", "\n")
  outline.symbols(source)
  |> list.filter(fn(symbol) { symbol.kind == Group })
  |> list.flat_map(selectors)
  |> list.filter_map(fn(range) {
    let #(before, _) = positions.split_at(source, range.end)
    let #(_, selector) = positions.split_at(before, range.start)
    let parts = string.split(css.blank_comments(selector), ".")
    use before <- result.map(before_class(list.drop(parts, 1), class, parts, 1))
    let start = positions.after(range.start, before)
    Range(start, positions.after(start, class))
  })
}

/// The places of all selectors in an item of the outline.
fn selectors(symbol: Symbol) -> List(Range) {
  let inside = list.flat_map(symbol.children, selectors)
  case symbol.kind {
    Class -> [symbol.name_range, ..inside]
    _ -> inside
  }
}

/// The text of a selector before the name of a class. `parts` is the selector
/// without its dots, and `rest` has the parts from `index`.
fn before_class(
  rest: List(String),
  class: String,
  parts: List(String),
  index: Int,
) -> Result(String, Nil) {
  use #(part, rest) <- result.try(case rest {
    [part, ..rest] -> Ok(#(part, rest))
    [] -> Error(Nil)
  })
  case class_at_start(part) == class {
    True -> Ok(string.join(list.take(parts, index), ".") <> ".")
    False -> before_class(rest, class, parts, index + 1)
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

fn class_at_start(text: String) -> String {
  string.to_graphemes(text) |> list.take_while(is_class_char) |> string.concat
}

fn is_class_char(char: String) -> Bool {
  !string.contains(" \t\n.:#>+~,[]()*&\"'", char)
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
