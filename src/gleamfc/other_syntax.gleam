//// Finds the syntax of other frameworks, for example `v-if` of Vue, and tells
//// the gleamfc form.
////
//// If a text can never be correct, there is an error. If a browser accepts it
//// and only ignores it, there is a warning, because a script in the page can
//// use an attribute that gleamfc does not know.

import gleam/bool
import gleam/list
import gleam/option.{type Option, Some}
import gleam/result
import gleam/string
import gleamfc/diagnostic.{type Diagnostic, Diagnostic}
import gleamfc/html_names
import gleamfc/text

// BLOCKS ----------------------------------------------------------------------

/// The message for a tag in braces that has a wrong sign or a wrong word, for
/// example `{#else}` or `{#for}`. `word` is the first word in the tag.
pub fn block(word: String) -> Result(String, Nil) {
  let tag = case word {
    "if" -> Ok("{#if condition}")
    "unless" -> Ok("{#if !condition}")
    "each" | "for" -> Ok("{#each items as item}")
    "case" | "match" | "switch" -> Ok("{#case value}")
    "key" -> Ok("{#key value}")
    "slot" -> Ok("{#slot name}")
    "view" | "snippet" -> Ok("{#view name(argument: Type)}")
    "else" -> Ok("{:else} or {:else if condition}")
    "elseif" | "elif" -> Ok("{:else if condition}")
    "is" -> Ok("{:is pattern}")
    "render" -> Ok("{@render element}")
    "let" | "const" -> Ok("{@let name = value}")
    "html" -> Ok(raw_html)
    _ -> Error(Nil)
  }
  use tag <- result.map(tag)
  "Write " <> tag <> "."
}

const raw_html =
  "{@render element.unsafe_raw_html(\"\", \"div\", [], html)}, and only for HTML that you trust"

/// The message for a comment of JSX.
pub const comment = "Write a comment as <!-- text -->."

// ELEMENTS --------------------------------------------------------------------

/// The message for an element that only a different framework has.
pub fn element(tag: String) -> Result(String, Nil) {
  case tag {
    "svelte:head" ->
      Ok(
        "gleamfc has no <svelte:head>. To change the title of the page, use the effect set_title of gleamfc/document.",
      )
    "svelte:" <> _ -> Ok("gleamfc has no <" <> tag <> ">.")
    _ -> Error(Nil)
  }
}

/// Returns a warning for each element that has the name of an imported module,
/// for example `<card />` in place of `<card.view />`. A browser accepts each
/// element name, so the page shows nothing useful and gives no error.
/// `modules` has the names of the modules in the code.
pub fn components(markup: String, modules: List(String)) -> List(Diagnostic) {
  use module <- list.flat_map(list.unique(modules))
  use <- bool.guard(html_names.is_element(module), [])
  use #(line, column) <- list.map(text.tag_places(markup, module))
  let message =
    "HTML has no <"
    <> module
    <> "> element. To call the component, write <"
    <> module
    <> ".view />."
  Diagnostic(message:, line:, column:)
}

// ATTRIBUTES ------------------------------------------------------------------

/// Finds an attribute of Svelte or React that has no effect in HTML. The
/// error tells the gleamfc syntax. `is_code` is True for `name={code}`.
pub fn attribute_error(name: String, is_code: Bool) -> Result(Nil, String) {
  let prefix = case string.split_once(name, ":") {
    Ok(#(prefix, _)) -> prefix
    Error(Nil) -> ""
  }
  case name, prefix {
    "className", _ -> Error("Use class, not className.")
    "htmlFor", _ -> Error("Use for, not htmlFor.")
    "defaultValue", _ -> Error("Use default_value, not defaultValue.")
    "defaultChecked", _ -> Error("Use default_checked, not defaultChecked.")
    _, "bind" -> Error(no_binding(name))
    _, "use" | _, "transition" | _, "in" | _, "out" | _, "animate" ->
      Error("gleamfc has no " <> prefix <> ": attributes.")
    "on" <> event, "" if is_code -> {
      let event = string.lowercase(event)
      case list.contains(html_names.dom_events, event) {
        True -> Error("For an event handler, use on:" <> event <> "={...}.")
        False -> Ok(Nil)
      }
    }
    _, _ -> Ok(Nil)
  }
}

fn no_binding(name: String) -> String {
  "gleamfc has no "
  <> name
  <> ". Give the value and the event, for example value={model.name} on:input={NameChanged}."
}

/// Finds an attribute that a browser accepts, but that does not do what its
/// author expects. `value` is the text of a value with no expression.
pub fn attribute_warning(
  tag: String,
  name: String,
  value: Option(String),
) -> Result(String, Nil) {
  // The author of a custom element decides what its attributes do.
  let is_custom = string.contains(tag, "-") || string.contains(tag, ".")
  use <- result.lazy_or(directive(name))
  use <- bool.guard(is_custom, Error(Nil))
  let is_boolean = list.contains(html_names.boolean_attributes, name)
  case name, value {
    "key", _ -> Ok(no_key)
    "on:" <> event, _ -> event_name(event)
    _, Some("false") if is_boolean ->
      Ok(
        "In HTML, "
        <> name
        <> "=\"false\" is the same as "
        <> name
        <> ". Remove the attribute, or write "
        <> name
        <> "={condition}.",
      )
    _, _ -> Error(Nil)
  }
}

const no_key =
  "HTML has no key attribute. Write the key in the block, for example {#each items as item (item.id)}."

/// Finds an uppercase letter in the name of a usual event.
fn event_name(event: String) -> Result(String, Nil) {
  let name = string.split(event, ".") |> list.first |> result.unwrap("")
  let correct = string.lowercase(name)
  let is_wrong =
    name != correct && list.contains(html_names.dom_events, correct)
  use <- bool.guard(!is_wrong, Error(Nil))
  Ok("A browser has no event " <> name <> ". Write on:" <> correct <> ".")
}

/// The gleamfc form for a directive of Vue.
pub fn directive(name: String) -> Result(String, Nil) {
  case name {
    "v-if" | "v-else-if" | "v-else" ->
      Ok(
        "gleamfc has no "
        <> name
        <> ". Write {#if condition}, {:else}, and {/if} around the elements.",
      )
    "v-for" ->
      Ok(
        "gleamfc has no v-for. Write {#each items as item} and {/each} around the element.",
      )
    "v-show" -> Ok("gleamfc has no v-show. Write hidden={!condition}.")
    "v-model" | "v-model." <> _ -> Ok(no_binding(name))
    "v-html" -> Ok("gleamfc has no v-html. Write " <> raw_html <> ".")
    "v-text" -> Ok("gleamfc has no v-text. Write {text} in the element.")
    "v-bind" ->
      Ok("gleamfc has no v-bind. For a list of attributes, write {..list}.")
    "v-on:" <> event -> Ok(handler(name, event))
    "v-bind:" <> attribute -> Ok(binding(name, attribute))
    "v-slot" | "v-slot:" <> _ ->
      Ok(
        "gleamfc has no "
        <> name
        <> ". Write {#slot name} and {/slot} in the component call.",
      )
    "v-" <> _ -> Ok("gleamfc has no " <> name <> " attribute.")
    "@" <> event if event != "" -> Ok(handler(name, event) <> escape(name))
    ":" <> attribute if attribute != "" ->
      Ok(binding(name, attribute) <> escape(name))
    _ -> Error(Nil)
  }
}

fn handler(name: String, event: String) -> String {
  let event = string.split(event, ".") |> list.first |> result.unwrap("")
  "gleamfc has no " <> name <> ". Write on:" <> event <> "={...}."
}

fn binding(name: String, attribute: String) -> String {
  let attribute =
    string.split(attribute, ".") |> list.first |> result.unwrap("")
  case attribute {
    "key" -> no_key
    "is" ->
      "gleamfc has no "
      <> name
      <> ". To select one of some components, write {#case value}."
    _ -> "gleamfc has no " <> name <> ". Write " <> attribute <> "={...}."
  }
}

const for_script =
  " If a script in the page reads it, write {attribute.attribute("

fn escape(name: String) -> String {
  for_script <> "\"" <> name <> "\", \"...\")}."
}

/// Alpine.js also has attributes such as `@click` and `:class`, and they work
/// in the HTML of a server. A file that uses it has attributes such as
/// `x-data`, and then these warnings are wrong.
pub fn without_alpine(
  warnings: List(Diagnostic),
  source: String,
) -> List(Diagnostic) {
  let uses_alpine =
    list.any([" x-", "\nx-", "\tx-"], string.contains(source, _))
  use <- bool.guard(!uses_alpine, warnings)
  use warning <- list.filter(warnings)
  !string.contains(warning.message, for_script)
}

/// The message for the second one of two attributes with the same name.
pub fn second_attribute(name: String) -> String {
  "This tag already has the attribute "
  <> name
  <> ". Only one of the two has an effect."
}

/// True if a tag can have more than one attribute with this name. Lustre joins
/// the values of `class` and `style`.
pub fn can_repeat(name: String) -> Bool {
  name == "class" || name == "style"
}

// CONDITIONS ------------------------------------------------------------------

/// Finds `and`, `or`, and `not` in a condition. They are names in Gleam, and no
/// Gleam expression has two values with only a name between them.
pub fn condition(code: String) -> Result(String, Nil) {
  let has_word = fn(word) {
    case text.split_top_level(code, " " <> word <> " ") {
      [before, after, ..] -> ends_value(before) && starts_value(after)
      _ -> False
    }
  }
  let is_not = case code {
    "not " <> rest -> starts_value(rest)
    _ -> False
  }
  case has_word("and"), has_word("or"), is_not {
    True, _, _ -> Ok("Gleam has no and. Write && between two conditions.")
    _, True, _ -> Ok("Gleam has no or. Write || between two conditions.")
    _, _, True -> Ok("Gleam has no not. Write ! before the condition.")
    _, _, _ -> Error(Nil)
  }
}

fn ends_value(code: String) -> Bool {
  case string.last(string.trim_end(code)) {
    Ok(char) -> is_name_char(char) || list.contains([")", "]", "\"", "}"], char)
    Error(Nil) -> False
  }
}

fn starts_value(code: String) -> Bool {
  case string.first(string.trim_start(code)) {
    Ok(char) -> is_name_char(char) || char == "\"" || char == "!"
    Error(Nil) -> False
  }
}

fn is_name_char(char: String) -> Bool {
  char == "_" || text.is_name(string.lowercase(char)) || is_digit(char)
}

fn is_digit(char: String) -> Bool {
  string.contains("0123456789", char)
}
