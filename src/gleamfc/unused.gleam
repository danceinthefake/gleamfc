//// Finds the parts of a scoped style that have no effect. A scoped rule
//// applies only to the elements of its file. Thus, a rule for `body` or for a
//// misspelled class has no effect. Scoped keyframes are only for the
//// animations of the same style.
////
//// The check is careful. If a class or an ID is not known before run time,
//// each class or each ID is accepted.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleamfc/css
import gleamfc/cursor.{type Cursor, Cursor}
import gleamfc/diagnostic.{type Diagnostic}
import gleamfc/template.{
  type Attribute, type Node, Call, Case, ClassIf, Each, Element, Flag, If, Key,
  Literal, Slot, Spread, Value,
}
import gleamfc/text

/// The names of an element that a selector can use.
type Target {
  Target(
    /// It is `None` for a call to an element function.
    tag: Option(String),
    classes: List(String),
    ids: List(String),
    /// True if the element can have other classes at run time.
    any_class: Bool,
    any_id: Bool,
  )
}

/// One simple selector in the last part of a selector.
type Simple {
  Tag(String)
  Class(String)
  Id(String)
}

/// A part of the style to look at, with its position.
type Found {
  Selector(text: String, at: Cursor)
  Keyframes(name: String, at: Cursor)
  /// A declaration such as `animation: spin 1s`.
  Declaration(String)
}

/// Returns a warning for each selector that matches no element, and for
/// keyframes with no animation. `css` is the content of the style block, which
/// starts at `line` and `column`.
pub fn styles(
  css: String,
  line: Int,
  column: Int,
  nodes: List(Node),
) -> List(Diagnostic) {
  let targets = list.flat_map(nodes, node_targets)
  let parts = cursor.new(css.blank_comments(css), line, column) |> rules([])
  use part <- list.filter_map(parts)
  case part {
    Declaration(_) -> Error(Nil)
    Keyframes(name:, at:) -> {
      let is_used =
        list.any(parts, fn(part) {
          case part {
            Declaration(text) -> css.uses_keyframes(text, name)
            _ -> False
          }
        })
      case is_used {
        True -> Error(Nil)
        False ->
          Ok(cursor.error(
            at,
            "No animation in this style uses the keyframes "
              <> name
              <> ". To use them in a different place, write @keyframes :global("
              <> name
              <> ").",
          ))
      }
    }
    Selector(text: selector, at:) ->
      case simple_selectors(css.last_compound(selector), []) {
        Ok(simple) -> {
          let is_used =
            list.any(targets, fn(target) {
              list.all(simple, matches(target, _))
            })
          case is_used {
            True -> Error(Nil)
            False ->
              Ok(cursor.error(
                at,
                "No element in this file matches the selector "
                  <> selector
                  <> ". For an element of a different file, use :global(...).",
              ))
          }
        }
        Error(Nil) -> Error(Nil)
      }
  }
}

fn matches(target: Target, simple: Simple) -> Bool {
  case simple {
    Tag(name) ->
      case target.tag {
        Some(tag) -> string.lowercase(tag) == string.lowercase(name)
        None -> True
      }
    Class(name) -> target.any_class || list.contains(target.classes, name)
    Id(name) -> target.any_id || list.contains(target.ids, name)
  }
}

// STYLE -----------------------------------------------------------------------

/// The parts of a style, in order.
fn rules(cur: Cursor, found: List(Found)) -> List(Found) {
  let cur = cursor.skip_space(cur)
  let #(prelude, stop, _) = css.read_prelude(cur.chars, 0, [])
  case cur.chars, stop {
    [], _ -> list.reverse(found)
    _, "{" -> {
      let body = cur |> cursor.skip(prelude) |> cursor.advance
      let #(content, _) = css.read_block(body.chars, 0, [])
      let next = body |> cursor.skip(content) |> cursor.advance
      let inner = Cursor(..body, chars: string.to_graphemes(content))
      let found = case prelude_kind(prelude) {
        // A global rule can use the scoped keyframes.
        Selectors(True) ->
          rules(inner, [])
          |> list.filter(fn(part) {
            case part {
              Declaration(_) -> True
              _ -> False
            }
          })
          |> list.append(found)
        Selectors(False) ->
          rules(inner, list.append(selector_places(prelude, cur), found))
          |> list.reverse
        Rules -> rules(inner, found) |> list.reverse
        Other ->
          case css.keyframes_name(prelude) {
            css.Local(name) -> [Keyframes(name, cur), ..found]
            _ -> found
          }
      }
      rules(next, found)
    }
    _, _ ->
      rules(cur |> cursor.skip(prelude) |> cursor.advance, [
        Declaration(prelude),
        ..found
      ])
  }
}

type Kind {
  /// The selectors of a rule. True if all of them are global.
  Selectors(all_global: Bool)
  /// An at-rule that has rules, for example `@media`.
  Rules
  /// Another at-rule, or a custom property with braces in its value.
  Other
}

fn prelude_kind(prelude: String) -> Kind {
  let is_property = string.starts_with(prelude, "--")
  case string.starts_with(prelude, "@"), css.has_scoped_rules(prelude) {
    _, True -> Rules
    True, False -> Other
    False, False if is_property -> Other
    False, False -> Selectors(css.is_global(prelude))
  }
}

/// The selectors of a list with their positions, in reverse order.
fn selector_places(prelude: String, cur: Cursor) -> List(Found) {
  let #(places, _) =
    text.split_css(prelude, ",")
    |> list.fold(#([], cur), fn(state, selector) {
      let #(places, cur) = state
      let next = cursor.skip(cur, selector <> ",")
      let place = Selector(string.trim(selector), cursor.skip_space(cur))
      #([place, ..places], next)
    })
  list.filter(places, fn(place) {
    case place {
      Selector(text:, ..) -> text != "" && !string.contains(text, ":global(")
      _ -> True
    }
  })
}

/// Reads the tag, the classes, and the IDs of a compound selector. The result
/// is an error if the selector is for an element outside the markup, or if
/// this function cannot read it.
fn simple_selectors(
  chars: List(String),
  found: List(Simple),
) -> Result(List(Simple), Nil) {
  let name = fn(rest, make) {
    let #(name, rest) = list.split_while(rest, is_name_char)
    simple_selectors(rest, [make(string.concat(name)), ..found])
  }
  case chars {
    [] -> Ok(found)
    ["\\", ..] -> Error(Nil)
    [".", ..rest] -> name(rest, Class)
    ["#", ..rest] -> name(rest, Id)
    ["(", ..rest] | ["[", ..rest] ->
      simple_selectors(css.skip_group(rest), found)
    [":", ":", ..rest] | [":", ..rest] -> {
      let #(name, rest) = list.split_while(rest, is_name_char)
      case string.concat(name) {
        "host" | "host-context" | "slotted" | "part" -> Error(Nil)
        "root" -> simple_selectors(rest, [Tag("html"), ..found])
        _ -> simple_selectors(rest, found)
      }
    }
    [char, ..rest] ->
      case is_name_char(char) {
        True -> name(chars, Tag)
        // `*`, `&`, and the characters that have no meaning here.
        False -> simple_selectors(rest, found)
      }
  }
}

fn is_name_char(char: String) -> Bool {
  !string.contains(" \n\t\r.#:[]()&*>+~|,\"'\\", char)
}

// MARKUP ----------------------------------------------------------------------

/// The elements that get the scope class.
fn node_targets(node: Node) -> List(Target) {
  let all = list.flat_map(_, node_targets)
  case node {
    Element(tag:, attributes:, children:) -> [
      target(Some(tag), attributes),
      ..all(children)
    ]
    Call(function:, attributes:, children:) ->
      case string.ends_with(function, ".element") {
        True -> [target(None, attributes), ..all(children)]
        False -> all(children)
      }
    Slot(body:, ..) | Key(body:, ..) -> all(body)
    If(branches:, otherwise:) ->
      list.flat_map(branches, fn(branch) { all(branch.1) })
      |> list.append(all(otherwise))
    Each(body:, otherwise:, ..) -> list.append(all(body), all(otherwise))
    Case(clauses:, ..) -> list.flat_map(clauses, fn(clause) { all(clause.1) })
    _ -> []
  }
}

/// True for a call to a Lustre function that sets no class and no ID, for
/// example `attribute.value(text)` or `event.on("scroll", decoder)`.
fn sets_no_name(code: String) -> Bool {
  case string.split_once(code, "(") {
    Ok(#("event." <> _, _)) -> True
    Ok(#("attribute." <> function, _)) ->
      !list.contains(
        ["class", "classes", "id", "attribute", "property"],
        function,
      )
    _ -> False
  }
}

fn target(tag: Option(String), attributes: List(Attribute)) -> Target {
  use target, attribute <- list.fold(
    attributes,
    Target(tag:, classes: [], ids: [], any_class: False, any_id: False),
  )
  case attribute {
    Value(name: "class", parts:) -> {
      let words =
        list.filter_map(parts, fn(part) {
          case part {
            Literal(text) -> Ok(css.words(text))
            _ -> Error(Nil)
          }
        })
      let is_static = list.length(words) == list.length(parts)
      Target(
        ..target,
        classes: list.append(list.flatten(words), target.classes),
        any_class: target.any_class || !is_static,
      )
    }
    Value(name: "id", parts: [Literal(id)]) -> Target(..target, ids: [id])
    Value(name: "id", ..) -> Target(..target, any_id: True)
    ClassIf(name:, ..) -> Target(..target, classes: [name, ..target.classes])
    Spread(code) ->
      case sets_no_name(code) {
        True -> target
        False -> Target(..target, any_class: True, any_id: True)
      }
    Value(..) | Flag(..) | _ -> target
  }
}
