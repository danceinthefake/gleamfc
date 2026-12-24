//// Reads the classes and their rules in the style of a component file.

import gleam/list
import gleam/result
import gleam/string
import gleamfc/css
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
      |> list.map(fn(text) {
        string.to_graphemes(text)
        |> list.take_while(is_class_char)
        |> string.concat
      })
      |> list.filter(fn(name) { name != "" })
  }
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
