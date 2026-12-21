//// The CSS scoper. It adds a scope class to the selectors of a style block,
//// so that the rules apply only to the elements of one component.

import gleam/list
import gleam/string
import gleamfc/text

/// Scopes each rule in `css` with `class`. The class name has no dot.
pub fn scope(css: String, class: String) -> String {
  css
  |> remove_comments
  |> string.to_graphemes
  |> rules(class, [])
  |> string.join("\n")
}

/// Removes the comments and keeps the CSS as it is.
pub fn unscoped(css: String) -> String {
  css |> remove_comments |> string.trim
}

const scoped_at_rules = ["@media", "@supports", "@container", "@layer"]

fn rules(
  chars: List(String),
  class: String,
  out: List(String),
) -> List(String) {
  let chars = list.drop_while(chars, is_space)
  case chars {
    [] -> list.reverse(out)
    _ -> {
      let #(prelude, stop, rest) = read_prelude(chars, 0, [])
      let prelude = string.trim(prelude)
      case stop {
        ";" -> rules(rest, class, [prelude <> ";", ..out])
        "{" -> {
          let #(body, rest) = read_block(rest, 0, False, [])
          rules(rest, class, [rule(prelude, body, class), ..out])
        }
        _ -> list.reverse([prelude, ..out])
      }
    }
  }
}

fn rule(prelude: String, body: String, class: String) -> String {
  let keyword = prelude |> string.split(" ") |> list.first
  case string.starts_with(prelude, "@"), keyword {
    True, Ok(keyword) ->
      case list.contains(scoped_at_rules, string.lowercase(keyword)) {
        True -> {
          let inner = rules(string.to_graphemes(body), class, [])
          prelude <> " {\n" <> indent(string.join(inner, "\n")) <> "\n}"
        }
        False -> prelude <> " {" <> body <> "}"
      }
    _, _ -> scope_selectors(prelude, class) <> " {" <> declarations(body) <> "}"
  }
}

/// Puts each declaration on its own line. A body with nested rules stays
/// as it is.
fn declarations(body: String) -> String {
  case string.contains(body, "{") {
    True -> body
    False ->
      body
      |> text.split_top_level(";")
      |> list.map(string.trim)
      |> list.filter(fn(declaration) { declaration != "" })
      |> list.map(fn(declaration) { "\n  " <> declaration <> ";" })
      |> string.concat
      |> string.append("\n")
  }
}

fn indent(text: String) -> String {
  text
  |> string.split("\n")
  |> list.map(fn(line) { "  " <> line })
  |> string.join("\n")
}

/// Reads up to the first `{` or `;` that is not in parentheses or a string.
fn read_prelude(
  chars: List(String),
  depth: Int,
  taken: List(String),
) -> #(String, String, List(String)) {
  let done = fn(stop, rest) {
    #(string.concat(list.reverse(taken)), stop, rest)
  }
  case chars {
    [] -> done("", [])
    ["{", ..rest] if depth == 0 -> done("{", rest)
    [";", ..rest] if depth == 0 -> done(";", rest)
    ["(" as c, ..rest] | ["[" as c, ..rest] ->
      read_prelude(rest, depth + 1, [c, ..taken])
    [")" as c, ..rest] | ["]" as c, ..rest] ->
      read_prelude(rest, depth - 1, [c, ..taken])
    [c, ..rest] -> read_prelude(rest, depth, [c, ..taken])
  }
}

/// Reads a block body up to the `}` that closes it.
fn read_block(
  chars: List(String),
  depth: Int,
  quote: Bool,
  taken: List(String),
) -> #(String, List(String)) {
  case chars, quote {
    [], _ -> #(string.concat(list.reverse(taken)), [])
    ["\\", c, ..rest], True -> read_block(rest, depth, True, [c, "\\", ..taken])
    ["\"", ..rest], _ -> read_block(rest, depth, !quote, ["\"", ..taken])
    [c, ..rest], True -> read_block(rest, depth, True, [c, ..taken])
    ["}", ..rest], False if depth == 0 -> #(
      string.concat(list.reverse(taken)),
      rest,
    )
    ["}", ..rest], False -> read_block(rest, depth - 1, False, ["}", ..taken])
    ["{", ..rest], False -> read_block(rest, depth + 1, False, ["{", ..taken])
    [c, ..rest], False -> read_block(rest, depth, False, [c, ..taken])
  }
}

fn remove_comments(css: String) -> String {
  case string.split_once(css, "/*") {
    Error(Nil) -> css
    Ok(#(before, after)) ->
      case string.split_once(after, "*/") {
        Ok(#(_, rest)) -> before <> remove_comments(rest)
        Error(Nil) -> before
      }
  }
}

// SELECTORS -------------------------------------------------------------------

/// Scopes each selector in a comma-separated list.
pub fn scope_selectors(selectors: String, class: String) -> String {
  selectors
  |> text.split_top_level(",")
  |> list.map(normalize_space)
  |> list.map(scope_selector(_, class))
  |> string.join(", ")
}

fn scope_selector(selector: String, class: String) -> String {
  case string.contains(selector, ":global(") {
    True -> remove_global(selector)
    False -> {
      let chars = string.to_graphemes(selector)
      let cut = last_combinator(chars, 0, 0, 0)
      let #(head, compound) = list.split(chars, cut)
      let #(base, pseudo) =
        list.split(compound, pseudo_element_index(compound, 0, 0))
      string.concat(head)
      <> string.concat(base)
      <> "."
      <> class
      <> string.concat(pseudo)
    }
  }
}

/// Returns the index after the last combinator that is not in parentheses
/// or brackets. If there is no combinator, the result is 0.
fn last_combinator(
  chars: List(String),
  index: Int,
  depth: Int,
  cut: Int,
) -> Int {
  case chars {
    [] -> cut
    ["(", ..rest] | ["[", ..rest] ->
      last_combinator(rest, index + 1, depth + 1, cut)
    [")", ..rest] | ["]", ..rest] ->
      last_combinator(rest, index + 1, depth - 1, cut)
    [c, ..rest]
      if depth == 0 && { c == " " || c == ">" || c == "+" || c == "~" }
    -> last_combinator(rest, index + 1, depth, index + 1)
    [_, ..rest] -> last_combinator(rest, index + 1, depth, cut)
  }
}

const legacy_pseudo_elements = ["before", "after", "first-line", "first-letter"]

/// Returns the index of the pseudo-element in a compound selector, or the
/// length of the compound if it has no pseudo-element.
fn pseudo_element_index(chars: List(String), index: Int, depth: Int) -> Int {
  case chars {
    [] -> index
    ["(", ..rest] -> pseudo_element_index(rest, index + 1, depth + 1)
    [")", ..rest] -> pseudo_element_index(rest, index + 1, depth - 1)
    [":", ":", ..] if depth == 0 -> index
    [":", ..rest] if depth == 0 -> {
      let name =
        rest |> list.take_while(fn(c) { c != ":" && c != "(" }) |> string.concat
      case list.contains(legacy_pseudo_elements, string.lowercase(name)) {
        True -> index
        False -> pseudo_element_index(rest, index + 1, depth)
      }
    }
    [_, ..rest] -> pseudo_element_index(rest, index + 1, depth)
  }
}

/// Changes each `:global(x)` into `x`.
fn remove_global(selector: String) -> String {
  case string.split_once(selector, ":global(") {
    Error(Nil) -> selector
    Ok(#(before, after)) -> {
      let #(inner, rest) = until_close(string.to_graphemes(after), 0, [])
      before <> inner <> remove_global(rest)
    }
  }
}

fn until_close(
  chars: List(String),
  depth: Int,
  taken: List(String),
) -> #(String, String) {
  case chars {
    [] -> #(string.concat(list.reverse(taken)), "")
    [")", ..rest] if depth == 0 -> #(
      string.concat(list.reverse(taken)),
      string.concat(rest),
    )
    [")", ..rest] -> until_close(rest, depth - 1, [")", ..taken])
    ["(", ..rest] -> until_close(rest, depth + 1, ["(", ..taken])
    [c, ..rest] -> until_close(rest, depth, [c, ..taken])
  }
}

fn normalize_space(selector: String) -> String {
  selector
  |> string.to_graphemes
  |> list.map(fn(c) {
    case is_space(c) {
      True -> " "
      False -> c
    }
  })
  |> string.concat
  |> string.split(" ")
  |> list.filter(fn(word) { word != "" })
  |> string.join(" ")
}

fn is_space(char: String) -> Bool {
  char == " " || char == "\n" || char == "\t" || char == "\r"
}
