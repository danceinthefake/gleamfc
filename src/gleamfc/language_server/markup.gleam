//// The completion in the markup of a component file: tags, attributes,
//// events, classes, and blocks. `gleam lsp` does not know these names.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/html_names
import gleamfc/language_server/actions
import gleamfc/language_server/components.{type Project, type Source}
import gleamfc/language_server/html
import gleamfc/language_server/json_value.{
  type JsonValue, Array, Bool, Int, Object, String,
}
import gleamfc/language_server/outline
import gleamfc/language_server/place.{
  type Open, type Place, Attribute, Block, Class, ClassCode, ClosingTag, Code,
  OpenBlock, OpenTag, Other, Slot, Tag, TagBlock,
}
import gleamfc/language_server/positions.{type Position, Position, Range}
import gleamfc/language_server/style
import gleamfc/sfc
import gleamfc/template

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
    documentation: String,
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
    Block(..) | TagBlock(..) -> "}"
    ClosingTag(..) -> ">"
    _ -> ""
  }
  let end = case closing != "" && string.starts_with(after, closing) {
    True -> Position(..at, character: at.character + 1)
    False -> at
  }
  let range = positions.range_to_json(Range(start, end))
  let import_edits = actions.importer(source)
  let items =
    list.index_map(items, fn(item, index) {
      let edits = case item.needs {
        Some(module) -> import_edits(module)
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
    #(
      "documentation",
      Object([
        #("kind", String("markdown")),
        #("value", String(item.documentation)),
      ]),
    ),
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
      list.map(style.classes(source), fn(name) { plain(name, ClassName, "") }),
    )
    Block(prefix:, open:) -> #(prefix, blocks(prefix, open))
    TagBlock(prefix:, tag:, in_if:) -> #(prefix, tag_blocks(prefix, tag, in_if))
    Slot(prefix:, call:) -> #(prefix, slots(call, source, script, project))
    Code | ClassCode(_) | Other -> #("", [])
  }
}

fn plain(label: String, kind: Kind, detail: String) -> Item {
  Item(label:, kind:, insert: label, detail:, needs: None, documentation: "")
}

fn snippet(label: String, kind: Kind, insert: String, detail: String) -> Item {
  Item(label:, kind:, insert:, detail:, needs: None, documentation: "")
}

// TAGS ------------------------------------------------------------------------

fn tags(
  open: List(Open),
  source: String,
  script: String,
  project: Project,
) -> List(Item) {
  let local = list.map(components.small_views(source), component(".", _))
  let imports = codegen.imports(script)
  let imported =
    list.flat_map(imports, fn(pair) {
      project.source_of(pair.0)
      |> result.map(functions(pair.0, pair.1, _))
      |> result.unwrap([])
    })
  let others =
    project.modules()
    |> list.filter(fn(pair) { list.key_find(imports, pair.0) == Error(Nil) })
    |> list.flat_map(fn(pair) {
      let #(module, source) = pair
      let alias =
        string.split(module, "/") |> list.last |> result.unwrap(module)
      let is_free = !list.any(imports, fn(pair) { pair.1 == alias })
      use <- bool.guard(!is_free, [])
      functions(module, alias, source)
      |> list.map(fn(item) {
        let detail = "import " <> module <> "  " <> item.detail
        Item(..item, detail:, needs: Some(module))
      })
    })
  list.map(elements(open), plain(_, Element, ""))
  |> list.append(local, _)
  |> list.append(imported, _)
  |> list.append(others)
}

/// The tags that call the views of a module.
fn functions(module: String, alias: String, source: Source) -> List(Item) {
  components.module_views(module, source)
  |> list.map(component(alias <> ".", _))
}

/// `start` is the part of the tag before the name of the view.
fn component(start: String, view: components.View) -> Item {
  let detail = outline.parameters(view.args)
  let item = plain(start <> view.name, Component, detail)
  Item(..item, documentation: view.documentation)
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
    components.parameters(tag, source, script, project)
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
  let #(attributes, events) = components.state_names(tag, script, project)
  let attributes = {
    use name <- list.map(attributes)
    snippet(name, Property, name <> "=\"$1\"", "Attribute")
  }
  let events = {
    use name <- list.map(events)
    snippet("on:" <> name, EventName, "on:" <> name <> "={$1}", "Event")
  }
  list.append(attributes, events)
}

fn argument(parameter: codegen.Parameter) -> Result(Item, Nil) {
  use label <- result.map(parameter.label)
  let insert = case parameter.annotation {
    Some("String") -> label <> "=\"$1\""
    _ -> label <> "={$1}"
  }
  snippet(label, Property, insert, components.signature(parameter))
}

fn html_attributes(tag: String) -> List(Item) {
  use name <- list.map(html.attributes(tag))
  case html.value(name) {
    html.Boolean -> plain(name, Property, "Bool")
    html.Aria -> snippet(name, Property, name <> "={$1}", "Bool")
    html.Text -> snippet(name, Property, name <> "=\"$1\"", "")
  }
}

fn events() -> List(Item) {
  use event <- list.map(html.events())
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
  use name <- list.map(style.classes(source))
  let label = "class:" <> name
  snippet(label, ClassName, label <> "={$1}", "Bool")
}

/// The elements that can be in the open tags. A small view can be a part of an
/// `<svg>` in another place, so its first level can have each element.
fn elements(open: List(Open)) -> List(String) {
  let parents =
    list.filter_map(open, fn(item) {
      case item {
        OpenTag(name) if name != "" ->
          case string.contains(name, ".") {
            True -> Error(Nil)
            False -> Ok(name)
          }
        _ -> Error(Nil)
      }
    })
  let svg = ["a", "title", ..codegen.svg_elements]
  case parents {
    [] -> list.append(html_names.elements, codegen.svg_elements) |> list.unique
    ["foreignObject", ..] -> html_names.elements
    ["a", ..rest] | ["title", ..rest] ->
      case list.any(rest, html.is_svg) {
        True -> svg
        False -> html_names.elements
      }
    [tag, ..] ->
      case html.is_svg(tag) {
        True -> svg
        False -> html_names.elements
      }
  }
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
  let item = block_item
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
    "{:" <> _, Ok("if") -> else_items()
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

fn block_item(label: String, insert: String, detail: String) -> Item {
  snippet(label, Keyword, insert, detail)
}

fn else_items() -> List(Item) {
  [
    block_item("{:else}", "{:else}", ""),
    block_item("{:else if}", "{:else if $1}", ""),
  ]
}

/// The blocks in a tag. A component call and the main tags of the file can have
/// none.
fn tag_blocks(prefix: String, tag: String, in_if: Bool) -> List(Item) {
  let is_call = string.contains(tag, ".") && !string.ends_with(tag, ".element")
  case prefix {
    _ if is_call -> []
    "{#" <> _ -> [
      block_item("{#if}", "{#if $1}{/if}", "Attributes for a condition"),
    ]
    "{:" <> _ if in_if -> else_items()
    "{/" <> _ if in_if -> [block_item("{/if}", "{/if}", "")]
    _ -> []
  }
}

/// The arguments of a component call that can get markup.
fn slots(
  call: String,
  source: String,
  script: String,
  project: Project,
) -> List(Item) {
  components.parameters(call, source, script, project)
  |> list.filter_map(fn(parameter) {
    let type_ = option.unwrap(parameter.annotation, "")
    use label <- result.try(parameter.label)
    case label != "children" && string.contains(type_, "Element(") {
      True -> Ok(plain(label, Property, components.signature(parameter)))
      False -> Error(Nil)
    }
  })
}
