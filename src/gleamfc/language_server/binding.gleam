//// Changes a binding of Svelte or Vue, for example `bind:value={draft}`, to
//// the value and the event: `value={model.draft} on:input={DraftChanged}`.
////
//// The name of the message comes from the name of the state. If the control or
//// the value needs a decision of the author, there is no change.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/cursor
import gleamfc/language_server/element_text.{
  type AttributeText, type ElementText, Braces, Quoted,
}
import gleamfc/other_syntax
import gleamfc/text

/// The new text for the attribute `found` of an element, and its title.
/// `before` and `after` are all text of the file around the element.
pub fn change(
  before: String,
  element: ElementText,
  after: String,
  found: AttributeText,
) -> Result(#(String, String), Nil) {
  use control <- result.try(control(element, found.name))
  let is_svelte = string.starts_with(found.name, "bind:")
  use code <- result.try(case found.value {
    // Svelte permits quotes around the braces.
    Some(Quoted("{" <> code)) if is_svelte ->
      string.split_once(code, "}")
      |> result.try(fn(parts) {
        case parts.1 {
          "" -> Ok(string.trim(parts.0))
          _ -> Error(Nil)
        }
      })
    Some(Braces(code)) | Some(Quoted(code)) -> Ok(string.trim(code))
    // In Svelte, `bind:value` is the same as `bind:value={value}`.
    None ->
      string.split_once(found.name, ":")
      |> result.map(fn(parts) { parts.1 })
  })
  let path = string.split(code, ".")
  use first <- result.try(list.first(path))
  let names = case path {
    ["model", ..names] -> names
    _ -> path
  }
  let names = list.map(names, other_syntax.gleam_name)
  let is_clear =
    names != []
    && first != "props"
    && list.all(names, text.is_module_segment)
    && !is_local(before, first)
    && !is_prop(before <> after, first)
  use <- bool.guard(!is_clear, Error(Nil))
  let value = string.join(["model", ..names], ".")
  let message = string.concat(list.map(names, constructor)) <> "Changed"
  let new =
    control.attribute
    <> "={"
    <> value
    <> "} "
    <> control.event
    <> "={"
    <> message
    <> "}"
  let title =
    "Change `"
    <> found.name
    <> "` to `"
    <> control.attribute
    <> "` and `"
    <> control.event
    <> "`"
  Ok(#(title, new))
}

type Control {
  Control(attribute: String, event: String)
}

/// The attribute and the event for a form control. Some controls have no simple
/// form. A `<select>` has its value in the options, and a number needs a
/// conversion from a text.
fn control(element: ElementText, name: String) -> Result(Control, Nil) {
  let attributes = element_text.attributes(element)
  let has = fn(names) {
    list.any(attributes, fn(other) { list.contains(names, other.name) })
  }
  let type_ = case list.find(attributes, fn(other) { other.name == "type" }) {
    Ok(found) -> found.value
    Error(Nil) -> Some(Quoted("text"))
  }
  // The code of a dynamic type can give each control.
  use <- bool.guard(has([":type", "v-bind:type"]), Error(Nil))
  let kind = kind(element.tag, type_)
  let events = fn(event) {
    [event, "on:" <> event, "on" <> event, "@" <> event, "v-on:" <> event]
  }
  let text_event = case name {
    "v-model.lazy" -> "change"
    _ -> "input"
  }
  case kind, name {
    TextField, "bind:value"
    | TextField, "v-model"
    | TextField, "v-model.lazy"
    -> {
      let others = ["value", ":value", "v-bind:value", ..events(text_event)]
      use <- bool.guard(has(others), Error(Nil))
      Ok(Control("value", "on:" <> text_event))
    }
    Checkbox, "bind:checked" | Checkbox, "v-model" -> {
      // With a value, the state of Vue is a list of all values that are on.
      let others = [
        "value",
        ":value",
        "v-bind:value",
        "checked",
        ":checked",
        "true-value",
        ..list.append(events("check"), events("change"))
      ]
      use <- bool.guard(has(others), Error(Nil))
      Ok(Control("checked", "on:check"))
    }
    _, _ -> Error(Nil)
  }
}

type Kind {
  TextField
  Checkbox
  OtherControl
}

fn kind(tag: String, type_: Option(element_text.Value)) -> Kind {
  let text_types = [
    "text", "search", "email", "password", "tel", "url", "date", "time",
    "datetime-local", "month", "week", "color",
  ]
  case tag, type_ {
    "textarea", _ -> TextField
    "input", Some(Quoted("checkbox")) -> Checkbox
    "input", Some(Quoted(type_)) ->
      case list.contains(text_types, type_) {
        True -> TextField
        False -> OtherControl
      }
    _, _ -> OtherControl
  }
}

/// `open_only` is `OpenOnly`.
fn constructor(name: String) -> String {
  string.split(name, "_") |> list.map(string.capitalise) |> string.concat
}

/// True if a name is the item of a list or another value of a block around the
/// element.
fn is_local(before: String, name: String) -> Bool {
  // The text before the names, and the text after them.
  let places = [
    #("{#each", " as ", "}"),
    #("{#await", " then ", "}"),
    #("{:then", "", "}"),
    #("{#if", " is ", "}"),
    #("{:is", "", "}"),
    #("{#snippet", "", "}"),
    #("{#view", "", "}"),
    #("{#slot", " as ", "}"),
    #("{@", "", "="),
    #("v-for=\"", "", "\""),
    #("v-slot", "", ">"),
    #("args=\"", "", "\""),
    #("args='", "", "'"),
  ]
  use #(start, middle, end) <- list.any(places)
  string.split(before, start)
  |> list.drop(1)
  |> list.any(fn(after) {
    let inside = before_text(after, end)
    let names = case string.split_once(inside, middle) {
      _ if middle == "" -> inside
      Ok(#(_, names)) -> names
      Error(Nil) -> ""
    }
    has_word(names, name)
  })
}

fn before_text(text: String, end: String) -> String {
  case string.split_once(text, end) {
    Ok(#(before, _)) -> before
    Error(Nil) -> text
  }
}

/// True if a parent gives the value. Then a message of this component cannot
/// change it. In a file of Vue, the script can be after the markup.
fn is_prop(source: String, name: String) -> Bool {
  let svelte_props = case string.split_once(source, "$props()") {
    Ok(#(script, _)) ->
      list.last(string.split(script, "let {")) |> result.unwrap("")
    Error(Nil) -> ""
  }
  let lines =
    string.split(source, "\n")
    |> list.filter(fn(line) {
      use start <- list.any(["export let ", "defineModel", "@Prop"])
      string.contains(line, start)
    })
  let vue_props =
    ["props:", "defineProps"]
    |> list.flat_map(fn(start) { string.split(source, start) |> list.drop(1) })
    |> list.map(first_group)
  list.any([svelte_props, ..list.append(lines, vue_props)], has_word(_, name))
}

/// The text in the first brackets or braces, for example the names in
/// `props: ["size"]`.
fn first_group(code: String) -> String {
  let #(_, rest) =
    cursor.new(code, 1, 1)
    |> cursor.take_while(fn(char) { char != "{" && char != "[" })
  let inside = cursor.advance(rest)
  case cursor.peek(rest), cursor.take_expression(inside) {
    Ok("{"), Ok(#(names, _)) -> names
    _, _ -> before_text(string.concat(inside.chars), "]")
  }
}

fn has_word(code: String, name: String) -> Bool {
  words(text.graphemes(code), "", []) |> list.contains(name)
}

fn words(
  chars: List(String),
  word: String,
  found: List(String),
) -> List(String) {
  case chars {
    [] -> [word, ..found]
    [char, ..rest] ->
      case text.is_name_char(string.lowercase(char)) || char == "$" {
        True -> words(rest, word <> char, found)
        False -> words(rest, "", [word, ..found])
      }
  }
}
