//// The text that an editor shows for a name in the markup: a component, an
//// argument, an HTML attribute, an event, a class, or a block.

import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/language_server/components.{type Project, GleamModule}
import gleamfc/language_server/html
import gleamfc/language_server/json_value.{type JsonValue, Null, Object, String}
import gleamfc/language_server/place.{
  Attribute, Block, Class, ClassCode, ClosingTag, Code, Other, Slot, Tag,
  TagBlock,
}
import gleamfc/language_server/positions.{type Position, Position, Range}
import gleamfc/language_server/style
import gleamfc/sfc
import gleamfc/template
import gleamfc/text

/// The answer to a hover request. It is null for a place with no text. The
/// result is an error if Gleam knows more: in Gleam code, and in the call of a
/// function that the server cannot read.
pub fn hover(
  source: String,
  at: Position,
  project: Project,
) -> Result(JsonValue, Nil) {
  let #(before, after) = positions.split_at(source, at)
  let rest = place.rest_of_name(after)
  let script =
    sfc.only_block(source, "script")
    |> result.map(fn(block) { block.content })
    |> result.unwrap("")
  let place = place.at_end(before <> rest)
  let gleam_knows = case place {
    Code -> True
    Tag(prefix: tag, ..) | ClosingTag(prefix: tag, ..) | Attribute(tag:, ..) ->
      string.contains(tag, ".")
      && components.find(tag, source, script, project) == Error(Nil)
    _ -> False
  }
  use <- bool.guard(gleam_knows, Error(Nil))
  let found = case place {
    Tag(prefix:, ..) | ClosingTag(prefix:, ..) ->
      tag(prefix, source, script, project) |> with(prefix)
    Attribute(tag:, prefix:, ..) ->
      attribute(tag, prefix, before, source, script, project)
    Slot(prefix:, call:) ->
      argument(call, prefix, source, script, project) |> with(prefix)
    Class(prefix:) -> class(prefix, source) |> with(prefix)
    Block(prefix:, ..) | TagBlock(prefix:, ..) -> block(prefix) |> with(prefix)
    Code | ClassCode(_) | Other -> Error(Nil)
  }
  case found {
    Error(Nil) -> Ok(Null)
    Ok(#(name, text)) -> Ok(answer(name, text, before, rest, at))
  }
}

/// `name` is the last text with this value in `before` and `rest`. It can be a
/// part of a longer name, for example a modifier of an event.
fn answer(
  name: String,
  text: String,
  before: String,
  rest: String,
  at: Position,
) -> JsonValue {
  let after_name =
    string.split(before <> rest, name) |> list.last |> result.unwrap("")
  let to_cursor = string.length(rest) - string.length(after_name)
  let right = string.slice(rest, 0, to_cursor)
  let end = Position(..at, character: at.character + utf16(right))
  let start = Position(..at, character: end.character - utf16(name))
  Object([
    #(
      "contents",
      Object([#("kind", String("markdown")), #("value", String(text))]),
    ),
    #("range", positions.range_to_json(Range(start, end))),
  ])
}

fn utf16(text: String) -> Int {
  positions.utf16_length(text)
}

fn with(
  text: Result(String, Nil),
  name: String,
) -> Result(#(String, String), Nil) {
  use <- bool.guard(name == "", Error(Nil))
  use text <- result.map(text)
  #(name, text)
}

fn code(text: String) -> String {
  "```gleam\n" <> text <> "\n```"
}

fn paragraphs(parts: List(String)) -> String {
  list.filter(parts, fn(part) { part != "" }) |> string.join("\n\n")
}

fn page(address: Result(String, Nil)) -> String {
  case address {
    Ok(address) -> "[MDN reference](" <> address <> ")"
    Error(Nil) -> ""
  }
}

// TAGS ------------------------------------------------------------------------

fn tag(
  tag: String,
  source: String,
  script: String,
  project: Project,
) -> Result(String, Nil) {
  use <- bool.lazy_guard(!string.contains(tag, "."), fn() {
    use address <- result.map(html.element_page(tag))
    "`<" <> tag <> ">`\n\n" <> page(Ok(address))
  })
  use #(module, view) <- result.map(components.find(
    tag,
    source,
    script,
    project,
  ))
  let place = case module, project.source_of(module) {
    "", _ -> "A small view of this file."
    _, Ok(GleamModule(_)) -> "From `" <> module <> ".gleam`."
    _, _ -> "From `" <> module <> ".gleamfc`."
  }
  paragraphs([code(call(tag, view)), view.documentation, place])
  <> local_state(tag, script, project)
}

/// The tag with one argument on each line.
fn call(tag: String, view: components.View) -> String {
  let arguments =
    codegen.parse_parameters(view.args)
    |> list.map(fn(parameter) { "  " <> declaration(parameter) <> ",\n" })
    |> string.concat
  case arguments {
    "" -> tag <> "()"
    _ -> tag <> "(\n" <> arguments <> ")"
  }
}

fn declaration(parameter: codegen.Parameter) -> String {
  let name = result.unwrap(parameter.label, parameter.names)
  case components.signature(parameter), parameter.annotation {
    "", _ -> name
    signature, Some(_) -> name <> ": " <> signature
    signature, None -> name <> " " <> signature
  }
}

fn local_state(tag: String, script: String, project: Project) -> String {
  let #(attributes, events) = components.state_names(tag, script, project)
  let names = fn(title, names) {
    case names {
      [] -> ""
      _ -> {
        let names = list.map(names, fn(name) { "`" <> name <> "`" })
        "\n\n" <> title <> ": " <> string.join(names, ", ")
      }
    }
  }
  names("Attributes", attributes)
  <> names("Events", list.map(events, string.append("on:", _)))
}

// ATTRIBUTES ------------------------------------------------------------------

fn attribute(
  tag: String,
  name: String,
  before: String,
  source: String,
  script: String,
  project: Project,
) -> Result(#(String, String), Nil) {
  let is_call = string.contains(tag, ".") && !string.ends_with(tag, ".element")
  use <- bool.lazy_guard(is_call, fn() {
    argument(tag, name, source, script, project) |> with(name)
  })
  let #(attributes, events) = components.state_names(tag, script, project)
  let is_state = list.contains(attributes, name)
  case tag, name {
    "<script", _ | "<style", _ -> block_attribute(name) |> with(name)
    _, "on:" <> _ -> event(name, before, events)
    _, "class:" <> class ->
      paragraphs([
        "The element has the class `"
          <> class
          <> "` while the condition is `True`.",
        class_rules(class, source),
      ])
      |> Ok
      |> with(name)
    _, "style:" <> property ->
      paragraphs([
        "Sets the CSS property `" <> property <> "` of the element.",
        page(Ok(html.property_page(property))),
      ])
      |> Ok
      |> with(name)
    _, _ if is_state ->
      Ok("`" <> name <> "` is an attribute of this component.") |> with(name)
    _, _ -> html_attribute(tag, name) |> with(name)
  }
}

/// The text for an argument of a component call.
fn argument(
  tag: String,
  name: String,
  source: String,
  script: String,
  project: Project,
) -> Result(String, Nil) {
  components.parameters(tag, source, script, project)
  |> list.find(fn(parameter) { parameter.label == Ok(name) })
  |> result.map(fn(parameter) {
    let is_optional = case parameter.default {
      Some(_) -> "You can omit this argument."
      None -> ""
    }
    paragraphs([
      code(declaration(parameter)),
      "An argument of `" <> tag <> "`.",
      is_optional,
    ])
  })
}

fn block_attribute(name: String) -> Result(String, Nil) {
  case name {
    "args" ->
      Ok(
        "The arguments of the view, with their types. An argument with a default is optional:\n\n```html\n<script args='label: String, kind: String = \"plain\"'>\n```",
      )
    "component" ->
      Ok(
        "Makes a component with local state. The value is the name of its custom element, for example `my-clock`. The script needs the functions `init` and `update`.",
      )
    "lang" -> Ok("The language of the script. Only `gleam` is permitted.")
    "global" -> Ok("The styles apply to the whole page, not only to this file.")
    _ -> Error(Nil)
  }
}

fn html_attribute(tag: String, name: String) -> Result(String, Nil) {
  let example = fn(value) { "`" <> name <> value <> "`" }
  let address = html.attribute_page(tag, name)
  let is_known =
    list.contains(html.attributes(tag), name) || html.value(name) != html.Text
  use <- bool.guard(!is_known, Error(Nil))
  let text = case html.value(name) {
    html.Boolean ->
      example("={condition}")
      <> " takes a `Bool`. "
      <> example("")
      <> " alone is always true."
    html.Aria ->
      example("={condition}")
      <> " takes a `Bool`. For another value, use quotes: "
      <> example("=\"{text}\"")
      <> "."
    html.Text -> example("={text}") <> " takes a `String`."
  }
  let owner = case name {
    "default_" <> _ ->
      "The first value of the field. After that, the browser owns the value, so a new render does not change it."
    _ -> ""
  }
  Ok(paragraphs([text, owner, page(address)]))
}

// EVENTS ----------------------------------------------------------------------

/// The text for the event or for the modifier at the cursor.
fn event(
  name: String,
  before: String,
  own_events: List(String),
) -> Result(#(String, String), Nil) {
  let parts = string.split(name, ".")
  let event = list.first(parts) |> result.unwrap(name)
  let has_decoder = list.contains(list.drop(parts, 1), "decode")
  // The dots between the start of the event and the cursor.
  let typed = string.split(before, "on:") |> list.last |> result.unwrap("")
  let index = list.length(string.split(typed, ".")) - 1
  case list.drop(parts, index) {
    [part, ..] if index > 0 -> modifier(part) |> with(part)
    _ ->
      Ok(event_text(text.drop_start(event, 3), has_decoder, own_events))
      |> with(event)
  }
}

fn event_text(
  event: String,
  has_decoder: Bool,
  own_events: List(String),
) -> String {
  let example = fn(handler) { "`on:" <> event <> "={" <> handler <> "}`" }
  let takes = case event {
    _ if has_decoder ->
      "The handler is a `Decoder(msg)`, because the event has `.decode`."
    "check" ->
      example("Checked")
      <> " sends the message with a `Bool`: the new state of the checkbox."
    "keydown" | "keyup" | "keypress" ->
      example("Pressed") <> " sends the message with a `String`: the key."
    "submit" ->
      example("Sent")
      <> " sends the message. "
      <> example("Sent(_)")
      <> " also gives it the names and the values of the fields. The browser does not load a new page."
    _ ->
      case list.contains(template.value_events, event) {
        True ->
          example("Typed")
          <> " sends the message with a `String`: the value of the field."
        False -> example("Message") <> " sends the message."
      }
  }
  let origin = case list.contains(own_events, event) {
    True -> "An event of this component."
    False -> ""
  }
  paragraphs([takes, origin])
}

fn modifier(part: String) -> Result(String, Nil) {
  let #(name, time) = string.split_once(part, "(") |> result.unwrap(#(part, ""))
  let time = case string.replace(time, ")", "") {
    "" -> "the given number of"
    time -> time
  }
  case name {
    "prevent_default" ->
      Ok("The browser does not do its default action, for example open a link.")
    "stop_propagation" -> Ok("The parent elements do not get the event.")
    "debounce" ->
      Ok(
        "The app gets only the last event of a burst, "
        <> time
        <> " milliseconds after it.",
      )
    "throttle" ->
      Ok("The app gets at most one event in " <> time <> " milliseconds.")
    "decode" ->
      Ok(
        "The handler is a `Decoder(msg)`. It reads data from the event and makes the message.",
      )
    _ -> Error(Nil)
  }
}

// CLASSES ---------------------------------------------------------------------

fn class(name: String, source: String) -> Result(String, Nil) {
  case class_rules(name, source) {
    "" -> Error(Nil)
    rules -> Ok(rules)
  }
}

fn class_rules(name: String, source: String) -> String {
  case style.rules_of(source, name) {
    [] -> ""
    rules -> "```css\n" <> string.join(rules, "\n") <> "\n```"
  }
}

// BLOCKS ----------------------------------------------------------------------

fn block(prefix: String) -> Result(String, Nil) {
  let example = fn(markup, text) {
    Ok("```html\n" <> markup <> "\n```\n\n" <> text)
  }
  case text.drop_start(prefix, 2) {
    "if" ->
      example(
        "{#if count > 9}Many{:else if count > 0}Some{:else}None{/if}",
        "Shows the first branch with a condition that is `True`. A condition can also match a pattern, for example `{#if user is Some(name)}`. In a tag, it can be around attributes.",
      )
    "else" ->
      example(
        "{:else}",
        "Shows this branch if no condition is `True`. In `{#each}`, it shows if the list is empty.",
      )
    "each" ->
      example(
        "{#each items as item, index (item.id)}<li>{item.name}</li>{:else}Empty{/each}",
        "Shows the markup for each item of a list. The index, the key in parentheses, and `{:else}` are optional. With a key, an element stays the same if its item moves.",
      )
    "case" | "is" ->
      example(
        "{#case status}{:is Loading}Wait{:is Failed(reason)}{reason}{/case}",
        "Shows the first branch with a pattern that matches the value. A pattern can have a guard, for example `{:is Some(n) if n > 0}`.",
      )
    "key" ->
      example(
        "{#key round}<clock.element />{/key}",
        "Makes the content new if the value changes. The local state then starts again.",
      )
    "slot" ->
      example(
        "<panel.view>{#slot title}<h2>Title</h2>{/slot}</panel.view>",
        "Gives markup to an argument of a component call. For an argument that is a function, name its parameters: `{#slot row as item}`.",
      )
    "view" ->
      example(
        "{#view pill(text: String)}<b>{text}</b>{/view}\n<.pill text=\"New\" />",
        "Defines a small view. Other files can call it too.",
      )
    "let" ->
      example(
        "{@let total = price * count}",
        "Gives a name to a value. Put it before all other content of its element or block.",
      )
    "render" ->
      example(
        "{@render children}",
        "Shows an `Element(msg)` or a list of them.",
      )
    _ -> Error(Nil)
  }
}
