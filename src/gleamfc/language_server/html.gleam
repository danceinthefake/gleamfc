//// The attributes of HTML and SVG that the language server knows.

import gleam/list
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/html_names
import gleamfc/template

/// The value that an attribute takes.
pub type Value {
  Boolean
  /// `true` or `false` from a `Bool`. In quotes, it can have other values.
  Aria
  Text
}

pub fn value(attribute: String) -> Value {
  let is_aria =
    list.contains(codegen.boolean_aria, attribute)
    || list.contains(codegen.mixed_aria, attribute)
  let is_boolean =
    list.contains(html_names.boolean_attributes, attribute)
    || attribute == "default_checked"
    || attribute == "default_selected"
  case is_boolean {
    True -> Boolean
    False if is_aria -> Aria
    False -> Text
  }
}

pub fn is_svg(tag: String) -> Bool {
  tag == "svg" || list.contains(codegen.svg_elements, tag)
}

/// The attributes that only some elements have.
pub fn own_attributes(tag: String) -> List(String) {
  let own = list.key_find(element_attributes, tag) |> result.unwrap([])
  case is_svg(tag) {
    True -> list.append(own, svg_attributes)
    False -> own
  }
}

/// All attributes that an element can have. Its own ones are first.
pub fn attributes(tag: String) -> List(String) {
  let aria =
    list.flatten([codegen.boolean_aria, codegen.mixed_aria, aria_attributes])
    |> list.sort(string.compare)
  list.flatten([own_attributes(tag), global_attributes, aria])
}

pub fn events() -> List(String) {
  list.append(html_names.dom_events, template.value_events)
  |> list.unique
  |> list.sort(string.compare)
}

const reference = "https://developer.mozilla.org/docs/Web/"

/// The address of the page about an element in the MDN reference.
pub fn element_page(tag: String) -> Result(String, Nil) {
  let is_html = list.contains(html_names.elements, tag)
  case tag {
    "h1" | "h2" | "h3" | "h4" | "h5" | "h6" ->
      Ok(reference <> "HTML/Reference/Elements/Heading_Elements")
    "svg" -> Ok(reference <> "SVG/Reference/Element/svg")
    "math" -> Ok(reference <> "MathML/Reference/Element/math")
    _ if is_html -> Ok(reference <> "HTML/Reference/Elements/" <> tag)
    _ ->
      case is_svg(tag) {
        True -> Ok(reference <> "SVG/Reference/Element/" <> tag)
        False -> Error(Nil)
      }
  }
}

/// The address of the page about an attribute of an element.
pub fn attribute_page(tag: String, name: String) -> Result(String, Nil) {
  let is_own = list.contains(own_attributes(tag), name)
  let is_global = list.contains(global_attributes, name)
  case name {
    // These are names of Lustre.
    "default_" <> _ -> Error(Nil)
    "aria-" <> _ ->
      Ok(reference <> "Accessibility/ARIA/Reference/Attributes/" <> name)
    "role" -> Ok(reference <> "Accessibility/ARIA/Reference/Roles")
    _ if is_own ->
      case is_svg(tag) {
        True -> Ok(reference <> "SVG/Reference/Attribute/" <> name)
        False -> element_page(tag) |> result.map(string.append(_, "#" <> name))
      }
    _ if is_global ->
      Ok(reference <> "HTML/Reference/Global_attributes/" <> name)
    _ -> Error(Nil)
  }
}

pub fn property_page(property: String) -> String {
  reference <> "CSS/" <> property
}

/// The attributes that each element can have.
const global_attributes = [
  "class", "id", "style", "title", "hidden", "tabindex", "role", "lang", "dir",
  "autofocus", "contenteditable", "draggable", "enterkeyhint", "inert",
  "inputmode", "popover", "slot", "spellcheck", "translate",
]

const aria_attributes = [
  "aria-activedescendant", "aria-autocomplete", "aria-colcount", "aria-colindex",
  "aria-colspan", "aria-controls", "aria-current", "aria-describedby",
  "aria-description", "aria-details", "aria-errormessage", "aria-flowto",
  "aria-haspopup", "aria-keyshortcuts", "aria-label", "aria-labelledby",
  "aria-level", "aria-live", "aria-orientation", "aria-owns", "aria-placeholder",
  "aria-posinset", "aria-relevant", "aria-roledescription", "aria-rowcount",
  "aria-rowindex", "aria-rowspan", "aria-setsize", "aria-sort", "aria-valuemax",
  "aria-valuemin", "aria-valuenow", "aria-valuetext",
]

/// The attributes that most SVG elements can have.
const svg_attributes = [
  "fill", "stroke", "stroke-width", "stroke-linecap", "stroke-linejoin",
  "stroke-dasharray", "stroke-dashoffset", "opacity", "transform", "clip-path",
  "fill-opacity", "fill-rule", "stroke-opacity",
]

/// The attributes that only some elements can have.
const element_attributes = [
  #("a", ["href", "target", "rel", "download", "hreflang", "type"]),
  #("area", ["alt", "coords", "href", "shape", "target", "rel", "download"]),
  #("audio", [
    "src",
    "controls",
    "autoplay",
    "loop",
    "muted",
    "preload",
    "crossorigin",
  ]),
  #("base", ["href", "target"]),
  #("blockquote", ["cite"]),
  #("button", [
    "type", "disabled", "name", "value", "form", "formaction", "formmethod",
    "formnovalidate", "popovertarget", "popovertargetaction",
  ]),
  #("canvas", ["width", "height"]),
  #("col", ["span"]),
  #("colgroup", ["span"]),
  #("data", ["value"]),
  #("del", ["cite", "datetime"]),
  #("details", ["open", "name"]),
  #("dialog", ["open"]),
  #("embed", ["src", "type", "width", "height"]),
  #("fieldset", ["disabled", "form", "name"]),
  #("form", [
    "action", "method", "autocomplete", "enctype", "name", "novalidate",
    "target", "rel",
  ]),
  #("html", ["lang"]),
  #("iframe", [
    "src", "srcdoc", "name", "width", "height", "allow", "allowfullscreen",
    "loading", "referrerpolicy", "sandbox",
  ]),
  #("img", [
    "src", "alt", "width", "height", "loading", "srcset", "sizes", "decoding",
    "fetchpriority", "crossorigin", "referrerpolicy", "ismap", "usemap",
  ]),
  #("input", [
    "type", "value", "default_value", "name", "placeholder", "checked",
    "default_checked", "disabled", "required", "readonly", "autocomplete", "min",
    "max", "step", "minlength", "maxlength", "pattern", "multiple", "accept",
    "list", "size", "form", "alt", "src", "width", "height", "capture",
  ]),
  #("ins", ["cite", "datetime"]),
  #("label", ["for"]),
  #("li", ["value"]),
  #("link", [
    "rel", "href", "as", "type", "media", "sizes", "crossorigin", "integrity",
    "hreflang", "referrerpolicy",
  ]),
  #("map", ["name"]),
  #("meta", ["name", "content", "charset", "http-equiv", "property"]),
  #("meter", ["value", "min", "max", "low", "high", "optimum"]),
  #("object", ["data", "type", "name", "width", "height", "form"]),
  #("ol", ["reversed", "start", "type"]),
  #("optgroup", ["label", "disabled"]),
  #("option", ["value", "selected", "default_selected", "disabled", "label"]),
  #("output", ["for", "form", "name"]),
  #("progress", ["value", "max"]),
  #("q", ["cite"]),
  #("select", ["name", "multiple", "required", "disabled", "size", "form"]),
  #("source", ["src", "srcset", "type", "media", "sizes", "width", "height"]),
  #("script", [
    "src",
    "type",
    "async",
    "defer",
    "nomodule",
    "crossorigin",
    "integrity",
    "referrerpolicy",
  ]),
  #("style", ["media"]),
  #("svg", ["viewBox", "width", "height", "preserveAspectRatio", "xmlns"]),
  #("circle", ["cx", "cy", "r", "pathLength"]),
  #("clipPath", ["clipPathUnits"]),
  #("ellipse", ["cx", "cy", "rx", "ry"]),
  #("image", ["href", "x", "y", "width", "height"]),
  #("line", ["x1", "y1", "x2", "y2"]),
  #("linearGradient", ["x1", "y1", "x2", "y2", "gradientUnits"]),
  #("mask", ["x", "y", "width", "height"]),
  #("path", ["d", "pathLength"]),
  #("pattern", ["x", "y", "width", "height", "patternUnits"]),
  #("polygon", ["points"]),
  #("polyline", ["points"]),
  #("radialGradient", ["cx", "cy", "r", "fx", "fy", "gradientUnits"]),
  #("rect", ["x", "y", "width", "height", "rx", "ry"]),
  #("stop", ["offset", "stop-color", "stop-opacity"]),
  #("symbol", ["viewBox"]),
  #("text", [
    "x",
    "y",
    "dx",
    "dy",
    "text-anchor",
    "dominant-baseline",
    "font-size",
    "font-weight",
    "font-family",
    "textLength",
  ]),
  #("tspan", ["x", "y", "dx", "dy"]),
  #("use", ["href", "x", "y", "width", "height"]),
  #("td", ["colspan", "rowspan", "headers"]),
  #("textarea", [
    "name", "value", "default_value", "rows", "cols", "placeholder", "required",
    "disabled", "readonly", "minlength", "maxlength", "wrap", "form",
    "autocomplete",
  ]),
  #("th", ["colspan", "rowspan", "headers", "scope", "abbr"]),
  #("time", ["datetime"]),
  #("track", ["src", "kind", "label", "srclang", "default"]),
  #("video", [
    "src", "controls", "autoplay", "loop", "muted", "playsinline", "poster",
    "preload", "width", "height", "crossorigin",
  ]),
]
