//// Finds a class in the markup that is probably a misspelled class of the
//// style, for example `crad` for `.card`. The error can also be in the style,
//// so the warning gives the two names and does not select one.
////
//// A class with no rule is usually correct, for example a class of Tailwind.
//// Thus, there is a warning only if one typing error makes the class from a
//// class of the style.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/css
import gleamfc/diagnostic.{type Diagnostic, Diagnostic}
import gleamfc/sourcemap
import gleamfc/template.{
  type Attribute, type Node, type Part, Call, ClassIf, Code, Element, Literal,
  Value,
}
import gleamfc/text

/// Returns a warning for each place of a misspelled class. `css` is the content
/// of the style block.
pub fn classes(
  source: String,
  css: String,
  markup: List(Node),
) -> List(Diagnostic) {
  let known =
    css.blank_comments(css)
    |> string.to_graphemes
    |> css.rules
    |> list.flat_map(fn(rule) { css.classes(rule.0) })
    |> list.unique
  use <- bool.guard(known == [], [])
  let wrong = {
    use class <- list.filter_map(list.flat_map(markup, used) |> list.unique)
    use <- bool.guard(list.contains(known, class), Error(Nil))
    list.find(known, is_similar(class, _))
    |> result.map(fn(correct) { #(class, correct) })
  }
  use <- bool.guard(wrong == [], [])
  let markup = sourcemap.blank_blocks(source)
  use #(class, correct) <- list.flat_map(wrong)
  use #(line, column) <- list.map(places(markup, class))
  let message = start <> class <> middle <> correct <> "."
  Diagnostic(message:, line:, column:)
}

const start = "The style of this file has no rule for the class "

const middle = ", but it has a rule for "

/// Reads the class and the correct class from a warning of this module.
pub fn correction(message: String) -> Result(#(String, String), Nil) {
  use <- bool.guard(!string.starts_with(message, start), Error(Nil))
  text.drop_start(message, string.length(start))
  |> string.drop_end(1)
  |> string.split_once(middle)
}

// SIMILAR NAMES ---------------------------------------------------------------

/// True if one typing error makes a name from the other: a character more, a
/// character less, a different character, or two characters in the wrong order.
///
/// Two different names can also be similar, for example `item` and `items`, or
/// `gap-x` and `gap-y`. The result is False for these.
pub fn is_similar(a: String, b: String) -> Bool {
  use <- bool.guard(string.lowercase(a) == string.lowercase(b), a != b)
  let is_short = string.length(a) < 4 || string.length(b) < 4
  let is_plural = a == b <> "s" || b == a <> "s"
  use <- bool.guard(is_short || is_plural, False)
  let #(first, a_rest, b_rest) =
    after_equal(string.to_graphemes(a), string.to_graphemes(b), None)
  let #(_, a_rest, b_rest) =
    after_equal(list.reverse(a_rest), list.reverse(b_rest), None)
  case first, a_rest, b_rest {
    // A typing error at the first character is rare.
    None, [x, y], [z, w] -> x == w && y == z
    None, _, _ -> False
    _, [x, y], [z, w] -> x == w && y == z && is_letter(x) && is_letter(y)
    _, [x], [] | _, [], [x] -> !is_digit(x) && !is_in_short_part(a, b)
    _, [x], [y] -> !is_digit(x) && !is_digit(y) && !is_in_short_part(a, b)
    _, _, _ -> False
  }
}

/// Removes the equal characters at the start of the two lists. The first item
/// of the result is the last equal character.
fn after_equal(
  a: List(String),
  b: List(String),
  last: Option(String),
) -> #(Option(String), List(String), List(String)) {
  case a, b {
    [x, ..a], [y, ..b] if x == y -> after_equal(a, b, Some(x))
    _, _ -> #(last, a, b)
  }
}

/// True if the names are different only in a short part, for example `sm` and
/// `md` in `text-sm` and `text-md`. Short parts are often names of variants.
fn is_in_short_part(a: String, b: String) -> Bool {
  let a = string.split(a, "-")
  let b = string.split(b, "-")
  use <- bool.guard(list.length(a) != list.length(b), False)
  use #(a, b) <- list.any(list.zip(a, b))
  a != b && string.length(a) < 4 && string.length(b) < 4
}

fn is_digit(char: String) -> Bool {
  string.contains("0123456789", char)
}

fn is_letter(char: String) -> Bool {
  string.lowercase(char) != string.uppercase(char)
}

// MARKUP ----------------------------------------------------------------------

/// The classes of the elements that get the scope class.
fn used(node: Node) -> List(String) {
  let all = list.flat_map(_, used)
  case node {
    Element(attributes:, children:, ..) ->
      list.append(classes_of(attributes), all(children))
    Call(function:, attributes:, children:) ->
      case string.ends_with(function, ".element") {
        True -> list.append(classes_of(attributes), all(children))
        False -> all(children)
      }
    _ -> all(template.inner_nodes(node))
  }
}

fn classes_of(attributes: List(Attribute)) -> List(String) {
  template.all_attributes(attributes) |> list.flat_map(names)
}

fn names(attribute: Attribute) -> List(String) {
  case attribute {
    Value(name: "class", parts:) -> words(parts, False, [])
    ClassIf(name:, ..) -> [name]
    _ -> []
  }
}

/// The complete words of a class value. In `button-{kind}`, `button-` is only
/// a part of a class.
fn words(
  parts: List(Part),
  is_after_code: Bool,
  found: List(String),
) -> List(String) {
  case parts {
    [] -> found
    [Code(_), ..rest] -> words(rest, True, found)
    [Literal(text), ..rest] -> {
      let all = css.words(text)
      let all = case is_after_code && string.trim_start(text) == text {
        True -> list.drop(all, 1)
        False -> all
      }
      let all = case rest != [] && string.trim_end(text) == text {
        True -> list.take(all, list.length(all) - 1)
        False -> all
      }
      words(rest, False, list.append(found, all))
    }
  }
}

/// The line and the column of each use of a class.
fn places(markup: String, class: String) -> List(#(Int, Int)) {
  places_loop(string.split(markup, class), class, "", [])
}

fn places_loop(
  parts: List(String),
  class: String,
  before: String,
  found: List(#(Int, Int)),
) -> List(#(Int, Int)) {
  case parts {
    [part, next, ..rest] -> {
      let before = before <> part
      let found = case is_class(before, next) {
        True -> [position(before), ..found]
        False -> found
      }
      places_loop([next, ..rest], class, before <> class, found)
    }
    _ -> list.reverse(found)
  }
}

/// True if the place between the texts is a full class in a `class` or `class:`
/// attribute.
fn is_class(before: String, after: String) -> Bool {
  let is_end = string.contains(" \n\t\r\"'=", string.slice(after, 0, 1))
  use <- bool.guard(!is_end, False)
  use <- bool.guard(string.ends_with(before, "class:"), True)
  let in_value = fn(quote) {
    string.split(before, "class=" <> quote)
    |> list.last
    |> result.map(fn(value) {
      value != before
      && !string.contains(value, quote)
      && list.contains(["", " ", "\n", "\t"], string.slice(value, -1, 1))
    })
    |> result.unwrap(False)
  }
  in_value("\"") || in_value("'")
}

fn position(before: String) -> #(Int, Int) {
  let lines = string.split(before, "\n")
  let last = list.last(lines) |> result.unwrap("")
  #(list.length(lines), string.length(last) + 1)
}
