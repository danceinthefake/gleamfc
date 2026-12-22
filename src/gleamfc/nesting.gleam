//// The nesting rules of the HTML parser in a browser.
////
//// A browser does not keep all HTML as it is written. For example, it adds a
//// `<tbody>` to a `<table>` that has a `<tr>`, and it closes a `<p>` before a
//// `<div>`. The page from a server then has other elements than the view, and
//// hydration replaces them. Thus, gleamfc reports such markup as an error.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string

/// The open elements around a place in the markup, with the nearest one
/// first. The list is empty if the parent is unknown, for example at the
/// root of a component or in a component call.
pub type Parents =
  List(String)

/// True in an SVG or MathML element.
pub fn is_foreign(parents: Parents) -> Bool {
  parents == svg || parents == math
}

/// The parents of the content of an SVG or MathML element. The rules of HTML
/// do not apply there.
const svg = ["svg"]

const math = ["math"]

/// The parents of the children of `tag`.
pub fn inside(tag: String, parents: Parents) -> Parents {
  case tag {
    "template" | "foreignObject" -> []
    "svg" -> svg
    "math" -> math
    _ ->
      case is_foreign(parents) {
        True -> parents
        False -> [tag, ..parents]
      }
  }
}

/// Makes sure that a browser keeps the element `tag` at this place. The error
/// is a message for the user.
pub fn check(tag: String, parents: Parents) -> Result(Nil, String) {
  let is_free =
    is_foreign(parents) || list.contains(["script", "style", "template"], tag)
  case parents {
    _ if parents == svg ->
      case list.contains(html_in_svg, tag) {
        True ->
          Error(closes(tag, "svg") <> " Put HTML in a <foreignObject> element.")
        False -> Ok(Nil)
      }
    [parent, ..] if !is_free -> {
      use Nil <- result.try(check_parent(tag, parent))
      list.try_each(closing_rules(tag), check_rule(tag, parents, _))
    }
    _ -> Ok(Nil)
  }
}

/// Makes sure that a browser keeps text at this place.
pub fn check_text(parents: Parents) -> Result(Nil, String) {
  case parents {
    [parent, ..] ->
      case permitted_children(parent) {
        [] -> Ok(Nil)
        children ->
          Error(
            "Text is not permitted directly in <"
            <> parent
            <> ">, because a browser moves it. Put it in "
            <> tag_list(children)
            <> ".",
          )
      }
    [] -> Ok(Nil)
  }
}

fn check_parent(tag: String, parent: String) -> Result(Nil, String) {
  let children = permitted_children(parent)
  let required = required_parents(tag)
  let is_heading = list.contains(headings, _)
  use <- bool.lazy_guard(is_heading(tag) && is_heading(parent), fn() {
    Error(closes(tag, parent))
  })
  case
    children == [] || list.contains(children, tag),
    required == [] || list.contains(required, parent)
  {
    _, False ->
      Error(
        "<"
        <> tag
        <> "> is not permitted directly in <"
        <> parent
        <> ">, because a browser changes it. Put it in "
        <> tag_list(required)
        <> ".",
      )
    False, True ->
      Error(
        "<"
        <> tag
        <> "> is not permitted directly in <"
        <> parent
        <> ">, because a browser moves it. Permitted there: "
        <> tag_list(children)
        <> ".",
      )
    True, True -> Ok(Nil)
  }
}

/// The elements that a browser keeps directly in `parent`. The list is empty
/// if the parent has no such limit.
fn permitted_children(parent: String) -> List(String) {
  case parent {
    "table" -> ["caption", "colgroup", "thead", "tbody", "tfoot"]
    "thead" | "tbody" | "tfoot" -> ["tr"]
    "tr" -> ["th", "td"]
    "colgroup" -> ["col"]
    "html" -> ["head", "body"]
    "head" -> ["title", "meta", "link", "base", "noscript"]
    _ -> []
  }
}

/// The parents that an element must have. The list is empty if a browser
/// keeps the element in each parent.
fn required_parents(tag: String) -> List(String) {
  case tag {
    "caption" | "colgroup" | "thead" | "tbody" | "tfoot" -> ["table"]
    "tr" -> ["thead", "tbody", "tfoot"]
    "th" | "td" -> ["tr"]
    "col" -> ["colgroup"]
    "head" | "body" -> ["html"]
    _ -> []
  }
}

/// A start tag closes an open element in `targets`, unless an element in
/// `limits` is between them.
type Rule {
  Rule(targets: List(String), limits: List(String))
}

fn check_rule(
  tag: String,
  parents: Parents,
  rule: Rule,
) -> Result(Nil, String) {
  let nearest =
    list.find(parents, fn(parent) {
      list.contains(rule.targets, parent) || list.contains(rule.limits, parent)
    })
  case nearest {
    Ok(parent) ->
      case list.contains(rule.targets, parent) {
        True -> Error(closes(tag, parent))
        False -> Ok(Nil)
      }
    Error(Nil) -> Ok(Nil)
  }
}

fn closes(tag: String, parent: String) -> String {
  "<"
  <> tag
  <> "> is not permitted in <"
  <> parent
  <> ">, because a browser closes the <"
  <> parent
  <> "> before it."
}

const headings = ["h1", "h2", "h3", "h4", "h5", "h6"]

/// The elements that close an open `<p>`.
const blocks = [
  "address", "article", "aside", "blockquote", "center", "dd", "details",
  "dialog", "dir", "div", "dl", "dt", "fieldset", "figcaption", "figure",
  "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hgroup", "hr",
  "li", "main", "menu", "nav", "ol", "p", "pre", "search", "section", "summary",
  "table", "ul",
]

/// The HTML elements that close an open `<svg>`.
const html_in_svg = [
  "b", "big", "blockquote", "body", "br", "center", "code", "dd", "div", "dl",
  "dt", "em", "embed", "h1", "h2", "h3", "h4", "h5", "h6", "head", "hr", "i",
  "img", "li", "menu", "meta", "ol", "p", "pre", "ruby", "s", "small", "span",
  "strong", "sub", "sup", "table", "u", "ul", "var",
]

/// The elements that a start tag does not close across.
const scope = ["caption", "marquee", "object", "table", "td", "th"]

/// The elements that let a list item have another list item in them.
const item_limits = [
  "article", "aside", "blockquote", "button", "caption", "center", "details",
  "dir", "dl", "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2",
  "h3", "h4", "h5", "h6", "header", "hgroup", "main", "marquee", "menu", "nav",
  "object", "ol", "pre", "section", "select", "summary", "table", "td", "th",
  "ul",
]

fn closing_rules(tag: String) -> List(Rule) {
  let own = case tag {
    "a" -> [Rule(["a"], ["caption", "marquee", "object", "td", "th"])]
    "button" -> [Rule(["button"], scope)]
    "form" -> [Rule(["form"], [])]
    "li" -> [Rule(["li"], ["dd", "dt", ..item_limits])]
    "dd" | "dt" -> [Rule(["dd", "dt"], ["li", ..item_limits])]
    _ -> []
  }
  case list.contains(blocks, tag) {
    True -> [Rule(["p"], ["button", ..scope]), ..own]
    False -> own
  }
}

fn tag_list(tags: List(String)) -> String {
  let tags = list.map(tags, fn(tag) { "<" <> tag <> ">" })
  case list.reverse(tags) {
    [last, second, ..rest] ->
      list.reverse([second <> " or " <> last, ..rest])
      |> string.join(", ")
    _ -> string.concat(tags)
  }
}
