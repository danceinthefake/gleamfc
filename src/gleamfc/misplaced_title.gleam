//// Finds a `<title>` that does not change the title of the page. A browser
//// uses only the first `<title>` of a page, and that one is in the `<head>`.
////
//// The check is careful, because a component can be a part of a `<head>`, and
//// a `<title>` in an `<svg>` is a tooltip. Thus, there is a warning only if an
//// element of the visible page is around the `<title>` or next to it.

import gleam/bool
import gleam/list
import gleam/string
import gleamfc/diagnostic.{type Diagnostic, Diagnostic}
import gleamfc/sourcemap
import gleamfc/template.{type Node, Call, Element}
import gleamfc/text

const message =
  "This <title> does not change the title of the page, because it is not in the <head>. In an app, use the effect set_title of gleamfc/document."

/// Returns a warning for each `<title>` with no effect.
pub fn titles(source: String, markup: List(Node)) -> List(Diagnostic) {
  let titles = find(markup, Unknown)
  use <- bool.guard(!list.contains(titles, True), [])
  let places = places(sourcemap.blank_blocks(source))
  let wrong = case list.strict_zip(titles, places) {
    Ok(all) ->
      list.filter(all, fn(title) { title.0 })
      |> list.map(fn(title) { title.1 })
    // A string in the markup also has the text `<title`.
    Error(Nil) -> list.take(places, 1)
  }
  use #(line, column) <- list.map(wrong)
  Diagnostic(message:, line:, column:)
}

/// What is known about the place of some nodes.
type Place {
  Unknown
  /// In an element of the visible page, or next to one.
  Visible
  /// In a `<head>` or in a drawing.
  Correct
}

/// One item for each `<title>`, in the order of the file. It is True if the
/// element has no effect.
fn find(nodes: List(Node), place: Place) -> List(Bool) {
  let place = case place == Unknown && list.any(nodes, is_visible) {
    True -> Visible
    False -> place
  }
  use node <- list.flat_map(nodes)
  case node {
    Element(tag: "title", ..) -> [place == Visible]
    Element(tag:, children:, ..) if tag == "head" || tag == "svg" ->
      find(children, Correct)
    Element(tag: "html", children:, ..) -> find(children, Unknown)
    Element(children:, ..) ->
      case is_visible(node) && place == Unknown {
        True -> find(children, Visible)
        False -> find(children, place)
      }
    // The other component decides where its children go.
    Call(children:, ..) -> find(children, Unknown)
    _ -> find(template.inner_nodes(node), place)
  }
}

/// True for an element that is never in a `<head>` or in a drawing.
fn is_visible(node: Node) -> Bool {
  case node {
    Element(tag:, ..) -> list.contains(visible, tag)
    _ -> False
  }
}

const visible = [
  "article", "aside", "body", "button", "dialog", "div", "footer", "form", "h1",
  "h2", "h3", "h4", "h5", "h6", "header", "img", "input", "label", "li", "main",
  "nav", "ol", "p", "section", "span", "table", "ul",
]

/// The line and the column of each `<title>`.
fn places(markup: String) -> List(#(Int, Int)) {
  let tag = "<title"
  let #(_, _, found) =
    string.split(markup, tag)
    |> list.fold(#("", True, []), fn(state, part) {
      let #(before, is_first, found) = state
      let is_tag =
        !is_first
        && list.contains([">", " ", "\n", "\r", "\t", "/"], first(part))
      let found = case is_tag {
        True -> [text.position(before), ..found]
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

fn first(part: String) -> String {
  string.slice(part, 0, 1)
}
