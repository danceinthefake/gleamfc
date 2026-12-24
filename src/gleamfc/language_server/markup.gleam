//// The completion in the markup of a component file: tags, attributes,
//// events, classes, and blocks. `gleam lsp` does not know these names.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/css
import gleamfc/language_server/actions
import gleamfc/language_server/json_value.{
  type JsonValue, Array, Bool, Int, Object, String,
}
import gleamfc/language_server/place.{
  type Open, type Place, Attribute, Block, Class, ClosingTag, Code, OpenBlock,
  OpenTag, Other, Slot, Tag,
}
import gleamfc/language_server/positions.{type Position, Position, Range}
import gleamfc/sfc
import gleamfc/template

/// What the server knows about the project of a component file.
pub type Project {
  Project(
    /// The text of the component file of a module.
    source_of: fn(String) -> Result(String, Nil),
    /// The names of all modules that come from a component file.
    modules: fn() -> List(String),
    /// True if the editor can put the cursor in an inserted text.
    has_snippets: Bool,
  )
}

type Item {
  Item(
    /// The full text that the item puts in the place of the prefix.
    label: String,
    kind: Kind,
    /// The text to insert. `$1` is a place for the cursor.
    insert: String,
    detail: String,
    /// The module that the item needs in an import.
    needs: Option(String),
  )
}

type Kind {
  Element
  Component
  Property
  EventName
  ClassName
  Keyword
}

/// The answer to a completion request at a position of a component file. The
/// result is an error if the position is in Gleam code.
pub fn complete(
  source: String,
  at: Position,
  project: Project,
) -> Result(JsonValue, Nil) {
  let #(before, after) = positions.split_at(source, at)
  let place = place.at_end(before)
  use <- bool.guard(place == Code, Error(Nil))
  let script =
    sfc.only_block(source, "script")
    |> result.map(fn(block) { block.content })
    |> result.unwrap("")
  let #(prefix, items) = items(place, source, script, after, project)
  let start =
    Position(..at, character: at.character - positions.utf16_length(prefix))
  // An editor can add the closing sign when a person types the opening one.
  let closing = case place {
    Block(..) -> "}"
    ClosingTag(..) -> ">"
    _ -> ""
  }
  let end = case closing != "" && string.starts_with(after, closing) {
    True -> Position(..at, character: at.character + 1)
    False -> at
  }
  let range = positions.range_to_json(Range(start, end))
  let items =
    list.index_map(items, fn(item, index) {
      let edits = case item.needs {
        Some(module) -> actions.import_edits(source, module)
        None -> []
      }
      to_json(item, index, range, edits, project.has_snippets)
    })
  Ok(Object([#("isIncomplete", Bool(False)), #("items", Array(items))]))
}

fn to_json(
  item: Item,
  index: Int,
  range: JsonValue,
  edits: List(JsonValue),
  has_snippets: Bool,
) -> JsonValue {
  let #(format, text) = case has_snippets, string.split(item.insert, "$1") {
    True, _ -> #(2, item.insert)
    // The cursor stays at the first place that needs text.
    False, [text, ..] -> #(1, string.replace(text, "\\$", "$"))
    False, [] -> #(1, "")
  }
  let kind = case item.kind {
    Element -> 10
    Component -> 3
    Property -> 5
    EventName -> 23
    ClassName -> 12
    Keyword -> 14
  }
  // The editor sorts by this text. It keeps the order of the list.
  let order = string.pad_start(int.to_string(index), 4, "0")
  Object([
    #("label", String(item.label)),
    #("kind", Int(kind)),
    #("detail", String(item.detail)),
    #("sortText", String(order)),
    #("filterText", String(item.label)),
    #("insertTextFormat", Int(format)),
    #("textEdit", Object([#("range", range), #("newText", String(text))])),
    #("additionalTextEdits", Array(edits)),
  ])
}

fn items(
  place: Place,
  source: String,
  script: String,
  after: String,
  project: Project,
) -> #(String, List(Item)) {
  case place {
    Tag(prefix:, open:) -> #(prefix, tags(open, source, script, project))
    ClosingTag(prefix:, open:) -> #(prefix, closing_tag(open))
    Attribute(tag:, prefix:, used:) -> {
      let used = list.append(used, place.names_after(after))
      let items =
        attributes(tag, prefix, source, script, project)
        |> list.filter(fn(item) { !list.contains(used, item.label) })
      #(prefix, items)
    }
    Class(prefix:) -> #(
      prefix,
      list.map(classes(source), fn(name) { plain(name, ClassName, "") }),
    )
    Block(prefix:, open:) -> #(prefix, blocks(prefix, open))
    Slot(prefix:, call:) -> #(prefix, slots(call, source, script, project))
    Code | Other -> #("", [])
  }
}

fn plain(label: String, kind: Kind, detail: String) -> Item {
  Item(label:, kind:, insert: label, detail:, needs: None)
}

fn snippet(label: String, kind: Kind, insert: String, detail: String) -> Item {
  Item(label:, kind:, insert:, detail:, needs: None)
}

// TAGS ------------------------------------------------------------------------

fn tags(
  open: List(Open),
  source: String,
  script: String,
  project: Project,
) -> List(Item) {
  let local =
    list.map(sfc.views(source), fn(view) {
      plain("." <> view.0, Component, "(" <> view.1 <> ")")
    })
  let imports = codegen.imports(script)
  let imported =
    list.flat_map(imports, fn(pair) { functions(pair.0, pair.1, project) })
  let others =
    project.modules()
    |> list.filter(fn(module) { list.key_find(imports, module) == Error(Nil) })
    |> list.sort(string.compare)
    |> list.flat_map(fn(module) {
      let alias =
        string.split(module, "/") |> list.last |> result.unwrap(module)
      let is_free = !list.any(imports, fn(pair) { pair.1 == alias })
      use <- bool.guard(!is_free, [])
      functions(module, alias, project)
      |> list.map(fn(item) {
        let detail = "import " <> module <> "  " <> item.detail
        Item(..item, detail:, needs: Some(module))
      })
    })
  let elements = case list.contains(open, OpenTag("svg")) {
    True -> codegen.svg_elements
    False -> template.html_names
  }
  list.map(elements, plain(_, Element, ""))
  |> list.append(local, _)
  |> list.append(imported, _)
  |> list.append(others)
}

/// The tags that call the views of a module.
fn functions(module: String, alias: String, project: Project) -> List(Item) {
  let views = views(module, project)
  use #(name, args) <- list.map(views)
  plain(alias <> "." <> name, Component, "(" <> args <> ")")
}

/// The names and the arguments of the functions that a component file gives to
/// a call. A component with local state has the function `element`.
fn views(module: String, project: Project) -> List(#(String, String)) {
  case project.source_of(module) {
    Error(Nil) -> []
    Ok(source) -> {
      let script = sfc.only_block(source, "script")
      let attribute = fn(name) {
        result.try(script, fn(block) { list.key_find(block.attributes, name) })
      }
      let main = case attribute("component"), attribute("args") {
        Ok(_), _ -> [#("element", "")]
        _, Ok(args) -> [#("view", args)]
        _, Error(Nil) -> []
      }
      let small = sfc.views(source)
      case main, small {
        // A file with only markup has a view with no arguments.
        [], [] -> [#("view", "")]
        _, _ -> list.append(main, small)
      }
    }
  }
}

fn closing_tag(open: List(Open)) -> List(Item) {
  case open {
    [OpenTag(name), ..] -> [
      snippet(name, Element, name <> ">", "</" <> name <> ">"),
    ]
    _ -> []
  }
}

// ATTRIBUTES ------------------------------------------------------------------

fn attributes(
  tag: String,
  prefix: String,
  source: String,
  script: String,
  project: Project,
) -> List(Item) {
  let is_call = string.contains(tag, ".") && !string.ends_with(tag, ".element")
  use <- bool.lazy_guard(is_call, fn() {
    parameters(tag, source, script, project)
    |> list.filter(fn(parameter) { parameter.label != Ok("children") })
    |> list.filter_map(argument)
  })
  case tag, prefix {
    "<script", _ -> [
      snippet("args", Property, "args=\"$1\"", "The arguments of the view"),
      snippet("component", Property, "component=\"$1\"", "Local state"),
    ]
    "<style", _ -> [plain("global", Property, "Styles for the whole page")]
    _, "on:" <> event ->
      case string.split_once(event, ".") {
        Ok(#(name, modifiers)) -> event_modifiers(name, modifiers)
        Error(Nil) -> events()
      }
    _, "class:" <> _ -> class_conditions(source)
    _, _ ->
      list.flatten([
        state_attributes(tag, script, project),
        html_attributes(tag),
        events(),
        class_conditions(source),
        [
          snippet("style:", Property, "style:$1", "One CSS property"),
        ],
      ])
  }
}

/// The attributes and the events that a component with local state has. Its
/// script has their names in calls of the Lustre functions.
fn state_attributes(
  tag: String,
  script: String,
  project: Project,
) -> List(Item) {
  let found = {
    use #(alias, _) <- result.try(string.split_once(tag, "."))
    use #(module, _) <- result.try(
      list.find(codegen.imports(script), fn(pair) { pair.1 == alias }),
    )
    use source <- result.try(project.source_of(module))
    sfc.only_block(source, "script")
  }
  case found {
    Error(Nil) -> []
    Ok(block) -> {
      let names = fn(function) { first_strings(block.content, function) }
      let attributes = {
        use name <- list.map(names("on_attribute_change"))
        snippet(name, Property, name <> "=\"$1\"", "Attribute")
      }
      let events = {
        use name <- list.map(names("emit"))
        snippet("on:" <> name, EventName, "on:" <> name <> "={$1}", "Event")
      }
      list.append(attributes, events)
    }
  }
}

/// The string at the start of the arguments in each call of a function.
fn first_strings(code: String, function: String) -> List(String) {
  string.split(code, function <> "(")
  |> list.drop(1)
  |> list.filter_map(fn(text) {
    case string.trim_start(text) {
      "\"" <> text ->
        string.split_once(text, "\"") |> result.map(fn(pair) { pair.0 })
      _ -> Error(Nil)
    }
  })
  |> list.unique
}

/// The parameters of the view that a tag calls.
fn parameters(
  tag: String,
  source: String,
  script: String,
  project: Project,
) -> List(codegen.Parameter) {
  let #(alias, name) = string.split_once(tag, ".") |> result.unwrap(#("", tag))
  let views = case alias {
    "" -> sfc.views(source)
    _ ->
      codegen.imports(script)
      |> list.find(fn(pair) { pair.1 == alias })
      |> result.map(fn(pair) { views(pair.0, project) })
      |> result.unwrap([])
  }
  list.key_find(views, name)
  |> result.map(codegen.parse_parameters)
  |> result.unwrap([])
}

fn argument(parameter: codegen.Parameter) -> Result(Item, Nil) {
  use label <- result.map(parameter.label)
  let insert = case parameter.annotation {
    Some("String") -> label <> "=\"$1\""
    _ -> label <> "={$1}"
  }
  snippet(label, Property, insert, detail(parameter))
}

/// The type and the default of a parameter.
fn detail(parameter: codegen.Parameter) -> String {
  let default = case parameter.default {
    Some(default) -> " = " <> default
    None -> ""
  }
  option.unwrap(parameter.annotation, "") <> default |> string.trim
}

fn html_attributes(tag: String) -> List(Item) {
  let special = list.key_find(element_attributes, tag) |> result.unwrap([])
  let is_svg = tag == "svg" || list.contains(codegen.svg_elements, tag)
  let special = case is_svg {
    True -> list.append(special, svg_attributes)
    False -> special
  }
  let aria =
    list.flatten([codegen.boolean_aria, codegen.mixed_aria, aria_attributes])
    |> list.sort(string.compare)
  use name <- list.map(list.flatten([special, global_attributes, aria]))
  let takes_bool =
    list.contains(codegen.boolean_aria, name)
    || list.contains(codegen.mixed_aria, name)
  case list.contains(codegen.boolean_attributes, name) {
    True -> plain(name, Property, "Bool")
    False if takes_bool -> snippet(name, Property, name <> "={$1}", "Bool")
    False -> snippet(name, Property, name <> "=\"$1\"", "")
  }
}

fn events() -> List(Item) {
  let all = list.append(template.dom_events, template.value_events)
  use event <- list.map(list.unique(all) |> list.sort(string.compare))
  let name = "on:" <> event
  let detail = case list.contains(template.value_events, event) {
    True -> "The message gets a value"
    False -> ""
  }
  snippet(name, EventName, name <> "={$1}", detail)
}

/// The modifiers that the event does not have. `present` is the text after the
/// first dot, and its last part is not complete.
fn event_modifiers(event: String, present: String) -> List(Item) {
  let complete =
    string.split(present, ".") |> list.reverse |> list.drop(1) |> list.reverse
  let start = string.join(["on:" <> event, ..complete], ".") <> "."
  [
    #("prevent_default", "", "No default action of the browser"),
    #("stop_propagation", "", "No event for the outer elements"),
    #("debounce", "($1)", "Wait until there are no more events"),
    #("throttle", "($1)", "At most one event in this time"),
    #("decode", "={$1}", "Read the event with a decoder"),
  ]
  |> list.filter(fn(modifier) {
    !list.any(complete, string.starts_with(_, modifier.0))
  })
  |> list.map(fn(modifier) {
    let label = start <> modifier.0
    snippet(label, Keyword, label <> modifier.1, modifier.2)
  })
}

fn class_conditions(source: String) -> List(Item) {
  use name <- list.map(classes(source))
  let label = "class:" <> name
  snippet(label, ClassName, label <> "={$1}", "Bool")
}

/// The class names in the style of the file.
fn classes(source: String) -> List(String) {
  let style =
    sfc.only_block(source, "style")
    |> result.map(fn(block) { css.blank_comments(block.content) })
    |> result.unwrap("")
  // A selector is the text before `{` and after the last rule or declaration.
  string.split(style, "{")
  |> list.reverse
  |> list.drop(1)
  |> list.reverse
  |> list.flat_map(fn(text) {
    let selector =
      string.replace(text, "}", ";")
      |> string.split(";")
      |> list.last
      |> result.unwrap("")
    use <- bool.guard(string.contains(selector, "@"), [])
    string.split(selector, ".")
    |> list.drop(1)
    |> list.map(fn(text) {
      string.to_graphemes(text)
      |> list.take_while(is_class_char)
      |> string.concat
    })
  })
  |> list.filter(fn(name) { name != "" })
  |> list.unique
  |> list.sort(string.compare)
}

fn is_class_char(char: String) -> Bool {
  !string.contains(" \t\n.:#>+~,[]()*&\"'", char)
}

// BLOCKS ----------------------------------------------------------------------

fn blocks(prefix: String, open: List(Open)) -> List(Item) {
  let block =
    list.find_map(open, fn(item) {
      case item {
        OpenBlock(name) -> Ok(name)
        OpenTag(_) -> Error(Nil)
      }
    })
  let item = fn(label, insert, detail) {
    snippet(label, Keyword, insert, detail)
  }
  case prefix, block {
    "{#" <> _, _ -> {
      let is_in_call = case open {
        [OpenTag(tag), ..] -> string.contains(tag, ".")
        _ -> False
      }
      let slot = item("{#slot}", "{#slot $1}{/slot}", "Markup for an argument")
      let view = item("{#view}", "{#view $1()}{/view}", "A small view")
      [
        item("{#if}", "{#if $1}{/if}", "Show markup for a condition"),
        item("{#each}", "{#each $1 as }{/each}", "Repeat markup for a list"),
        item("{#case}", "{#case $1}{/case}", "Match a value"),
        item("{#key}", "{#key $1}{/key}", "Make the markup new for a new value"),
      ]
      |> list.append(case is_in_call, open {
        True, _ -> [slot]
        False, [] -> [view]
        False, _ -> []
      })
    }
    "{:" <> _, Ok("if") -> [
      item("{:else}", "{:else}", ""),
      item("{:else if}", "{:else if $1}", ""),
    ]
    "{:" <> _, Ok("each") -> [item("{:else}", "{:else}", "For an empty list")]
    "{:" <> _, Ok("case") -> [item("{:is}", "{:is $1}", "A pattern")]
    "{/" <> _, Ok(name) -> {
      let label = "{/" <> name <> "}"
      [item(label, label, "")]
    }
    "{@" <> _, _ -> [
      item("{@let}", "{@let $1 = }", "Name a value"),
      item("{@render}", "{@render $1}", "Show an element"),
    ]
    _, _ -> []
  }
}

/// The arguments of a component call that can get markup.
fn slots(
  call: String,
  source: String,
  script: String,
  project: Project,
) -> List(Item) {
  parameters(call, source, script, project)
  |> list.filter_map(fn(parameter) {
    let type_ = option.unwrap(parameter.annotation, "")
    use label <- result.try(parameter.label)
    case label != "children" && string.contains(type_, "Element(") {
      True -> Ok(plain(label, Property, detail(parameter)))
      False -> Error(Nil)
    }
  })
}

// HTML ------------------------------------------------------------------------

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
    "type", "value", "name", "placeholder", "checked", "disabled", "required",
    "readonly", "autocomplete", "min", "max", "step", "minlength", "maxlength",
    "pattern", "multiple", "accept", "list", "size", "form", "alt", "src",
    "width", "height", "capture",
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
  #("option", ["value", "selected", "disabled", "label"]),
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
  ]),
  #("tspan", ["x", "y", "dx", "dy"]),
  #("use", ["href", "x", "y", "width", "height"]),
  #("td", ["colspan", "rowspan", "headers"]),
  #("textarea", [
    "name", "value", "rows", "cols", "placeholder", "required", "disabled",
    "readonly", "minlength", "maxlength", "wrap", "form", "autocomplete",
  ]),
  #("th", ["colspan", "rowspan", "headers", "scope", "abbr"]),
  #("time", ["datetime"]),
  #("track", ["src", "kind", "label", "srclang", "default"]),
  #("video", [
    "src", "controls", "autoplay", "loop", "muted", "playsinline", "poster",
    "preload", "width", "height", "crossorigin",
  ]),
]
