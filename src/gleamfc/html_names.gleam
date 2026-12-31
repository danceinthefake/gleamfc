//// The names of HTML that the compiler and the language server know.

import gleam/list

/// The HTML elements that have the form of a Gleam name. A `{#view}` can have
/// the same name, for example `label`.
pub const elements = [
  "a", "abbr", "address", "area", "article", "aside", "audio", "b", "base",
  "bdi", "bdo", "blockquote", "body", "br", "button", "canvas", "caption",
  "cite", "code", "col", "colgroup", "data", "datalist", "dd", "del", "details",
  "dfn", "dialog", "div", "dl", "dt", "em", "embed", "fieldset", "figcaption",
  "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "head",
  "header", "hgroup", "hr", "html", "i", "iframe", "img", "input", "ins", "kbd",
  "label", "legend", "li", "link", "main", "map", "mark", "math", "menu", "meta",
  "meter", "nav", "noscript", "object", "ol", "optgroup", "option", "output",
  "p", "param", "picture", "pre", "progress", "q", "rp", "rt", "ruby", "s",
  "samp", "script", "search", "section", "select", "slot", "small", "source",
  "span", "strong", "style", "sub", "summary", "sup", "svg", "table", "tbody",
  "td", "template", "textarea", "tfoot", "th", "thead", "time", "title", "tr",
  "track", "u", "ul", "var", "video", "wbr",
]

/// The elements of SVG and MathML that have the form of a Gleam name.
const foreign_names = [
  "animate", "circle", "defs", "desc", "ellipse", "filter", "g", "image", "line",
  "marker", "mask", "metadata", "mpath", "path", "pattern", "polygon",
  "polyline", "rect", "set", "stop", "switch", "symbol", "text", "tspan", "use",
  "view", "mfrac", "mi", "mn", "mo", "mover", "mrow", "msqrt", "msub", "msup",
  "mtable", "mtd", "mtext", "mtr", "munder",
]

/// True for an element of HTML, SVG, or MathML with the form of a Gleam name.
pub fn is_element(tag: String) -> Bool {
  list.contains(elements, tag) || list.contains(foreign_names, tag)
}

/// The Boolean attributes of HTML. Lustre has a function for each of them.
pub const boolean_attributes = [
  "autofocus", "autoplay", "checked", "controls", "disabled", "formnovalidate",
  "hidden", "inert", "ismap", "itemscope", "loop", "multiple", "muted",
  "novalidate", "open", "playsinline", "readonly", "required", "selected",
]

/// The usual events of a browser. An attribute such as `onclick={...}` has a
/// Gleam expression where HTML needs JavaScript code.
pub const dom_events = [
  "blur", "change", "click", "close", "contextmenu", "dblclick", "drag",
  "dragend", "dragenter", "dragleave", "dragover", "dragstart", "drop", "error",
  "focus", "focusin", "focusout", "input", "invalid", "keydown", "keypress",
  "keyup", "load", "mousedown", "mouseenter", "mouseleave", "mousemove",
  "mouseout", "mouseover", "mouseup", "paste", "pointercancel", "pointerdown",
  "pointerenter", "pointerleave", "pointermove", "pointerup", "reset", "scroll",
  "select", "submit", "toggle", "touchend", "touchmove", "touchstart", "wheel",
]
