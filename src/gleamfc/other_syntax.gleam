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
    "await" ->
      Ok(
        "{#case value} with a branch for each state of the request, for example Loading, Failed, and Loaded",
      )
    _ -> Error(Nil)
  }
  use tag <- result.map(tag)
  "Write " <> tag <> "."
}

const raw_html =
  "{@render element.unsafe_raw_html(\"\", \"div\", [], html)}, and only for HTML that you trust"

/// The correct start of a tag, without its `{`. The result is only for a word
/// that has one clear correction.
pub fn correct_block(word: String) -> Result(String, Nil) {
  case word {
    "if" | "each" | "case" | "key" | "slot" | "view" -> Ok("#" <> word)
    "for" -> Ok("#each")
    "match" | "switch" -> Ok("#case")
    "snippet" -> Ok("#view")
    "else" | "is" -> Ok(":" <> word)
    "elseif" | "elif" -> Ok(":else if")
    "render" | "let" -> Ok("@" <> word)
    "const" -> Ok("@let")
    _ -> Error(Nil)
  }
}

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
    "svelte:component" ->
      Ok(
        "gleamfc has no <svelte:component>. To select one of some components, write {#case value}.",
      )
    "svelte:window" | "svelte:document" | "svelte:body" ->
      Ok(
        "gleamfc has no <"
        <> tag
        <> ">. For an event outside the component, use an effect of your app.",
      )
    "svelte:" <> _ -> Ok("gleamfc has no <" <> tag <> ">.")
    _ -> Error(Nil)
  }
}

/// The message for a tag name with an uppercase letter.
pub fn component_name(tag: String) -> String {
  "A tag name must not start with an uppercase letter. To call a component, write <"
  <> result.unwrap(correct_component(tag), "module.view")
  <> " />."
}

/// The call of a component with a name such as `DropdownMenu`. Its module is
/// usually `dropdown_menu`. A name with a dot is a part of a component, and a
/// `{#view}` has the same task.
pub fn correct_component(tag: String) -> Result(String, Nil) {
  let names = string.split(tag, ".") |> list.map(gleam_name)
  use <- bool.guard(!list.all(names, text.is_module_segment), Error(Nil))
  case names {
    [module] -> Ok(module <> ".view")
    [module, view] -> Ok(module <> "." <> view)
    _ -> Error(Nil)
  }
}

/// `DropdownMenu` is `dropdown_menu`, and `HTMLView` is `html_view`.
pub fn gleam_name(name: String) -> String {
  gleam_name_loop(text.graphemes(name), "", "")
}

fn gleam_name_loop(
  chars: List(String),
  before: String,
  done: String,
) -> String {
  case chars {
    [] -> done
    [char, ..rest] -> {
      let starts_word =
        is_upper(char)
        && before != ""
        && before != "_"
        && {
          !is_upper(before) || result.unwrap(list.first(rest), "A") |> is_lower
        }
      let space = case starts_word {
        True -> "_"
        False -> ""
      }
      gleam_name_loop(rest, char, done <> space <> string.lowercase(char))
    }
  }
}

fn is_upper(char: String) -> Bool {
  char != string.lowercase(char)
}

fn is_lower(char: String) -> Bool {
  char != string.uppercase(char)
}

/// Finds an element that a browser accepts, but that does nothing without a
/// different framework.
pub fn element_warning(tag: String) -> Result(String, Nil) {
  let form = case tag {
    "router-link" -> Ok("Write <a href=\"/path\">.")
    "router-view" -> Ok("Write {#case model.page} with a branch for each page.")
    "transition" | "transition-group" -> Ok(css_animation)
    "keep-alive" ->
      Ok("The state of an app is in its model, so remove the tags.")
    "teleport" ->
      Ok("For content above the page, use the HTML element <dialog>.")
    "suspense" ->
      Ok("Write {#case value} with a branch for each state of the request.")
    _ -> Error(Nil)
  }
  use form <- result.map(form)
  "gleamfc has no <" <> tag <> ">. " <> form
}

const css_animation = "Write a transition or an animation in the <style>."

/// The message for a `<template>` around the markup of a file.
pub const root_template =
  "A browser does not show the content of a <template>. A gleamfc file needs no <template> around its markup, so remove the two tags."

/// Returns a warning for each element that has the name of an imported module,
/// for example `<card />` in place of `<card.view />`. A browser accepts each
/// element name, so the page shows nothing useful and gives no error.
/// `modules` has the names of the modules in the code.
pub fn components(markup: String, modules: List(String)) -> List(Diagnostic) {
  use module <- list.flat_map(list.unique(modules))
  use <- bool.guard(module == "" || html_names.is_element(module), [])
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
pub fn attribute_error(
  tag: String,
  name: String,
  is_code: Bool,
) -> Result(Nil, String) {
  let prefix = case string.split_once(name, ":") {
    Ok(#(prefix, _)) -> prefix
    Error(Nil) -> ""
  }
  case name, prefix {
    "className", _ -> Error("Use class, not className.")
    "htmlFor", _ -> Error("Use for, not htmlFor.")
    "defaultValue", _ -> Error("Use default_value, not defaultValue.")
    "defaultChecked", _ -> Error("Use default_checked, not defaultChecked.")
    "bind:this", _ ->
      Error(
        "gleamfc has no bind:this. Give the element an id, and use an effect with this id, for example document.focus(\"name\") of gleamfc/document.",
      )
    "bind:checked", _ ->
      Error(
        "gleamfc has no bind:checked. Give the value and the event, for example checked={model.done} on:check={DoneChanged}.",
      )
    "bind:value", _ if tag == "select" -> Error(no_select_binding(name))
    _, "bind" -> Error(no_binding(name))
    _, "use" ->
      Error(
        "gleamfc has no use: attributes. To run code for an element, return an effect from update.",
      )
    _, "transition" | _, "in" | _, "out" | _, "animate" ->
      Error("gleamfc has no " <> prefix <> ": attributes. " <> css_animation)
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

/// The gleamfc name for an attribute of a different framework.
pub fn correct_attribute(name: String) -> Result(String, Nil) {
  case name {
    "className" -> Ok("class")
    "htmlFor" -> Ok("for")
    "defaultValue" -> Ok("default_value")
    "defaultChecked" -> Ok("default_checked")
    // Only here, the event can also be one of a custom element.
    "@" <> event | "v-on:" <> event -> correct_event(event, True)
    "on:" <> event | "on" <> event -> correct_event(event, False)
    ":" <> attribute | "v-bind:" <> attribute ->
      case string.contains(attribute, ".") || attribute == "is" {
        True -> Error(Nil)
        False -> Ok(attribute)
      }
    _ -> Error(Nil)
  }
}

fn correct_event(event: String, can_be_custom: Bool) -> Result(String, Nil) {
  let #(name, modifiers) = case string.split(event, ".") {
    [name, ..modifiers] -> #(name, modifiers)
    [] -> #("", [])
  }
  let is_known = list.contains(html_names.dom_events, string.lowercase(name))
  let is_wrong = name == "" || !is_known && !can_be_custom
  use <- bool.guard(is_wrong, Error(Nil))
  let name = case is_known {
    True -> string.lowercase(name)
    False -> name
  }
  use modifiers <- result.map(
    list.try_map(modifiers, fn(modifier) {
      case modifier {
        "stop" | "stop_propagation" -> Ok(".stop_propagation")
        "prevent" | "prevent_default" -> Ok(".prevent_default")
        _ -> Error(Nil)
      }
    }),
  )
  "on:" <> name <> string.concat(modifiers)
}

/// The message for `{...props}` in a component call.
pub const no_argument_list =
  "A component call cannot have a list of attributes. Write each argument with its name."

/// The message for an attribute of a component call that is not a Gleam name.
pub fn argument(name: String) -> Result(String, Nil) {
  // A component call has no events.
  let is_event =
    string.starts_with(name, "@") || string.starts_with(name, "v-on:")
  use <- bool.guard(is_event, Error(Nil))
  use <- bool.guard(name == "v-bind", Ok(no_argument_list))
  let is_binding =
    string.starts_with(name, "bind:")
    && name != "bind:this"
    || name == "v-model"
    || string.starts_with(name, "v-model:")
  use <- bool.guard(
    is_binding,
    Ok(
      "gleamfc has no "
      <> name
      <> ". Give the component the value and the message as two arguments, for example value={model.name} on_input={NameChanged}.",
    ),
  )
  case directive(name), attribute_error("", name, False), gleam_name(name) {
    // An argument is not an attribute, so a script cannot read it.
    Ok(message), _, _ ->
      Ok(string.split(message, for_script) |> list.first |> result.unwrap(""))
    _, Error(message), _ -> Ok(message)
    _, _, correct -> {
      let correct = string.replace(correct, "-", "_")
      use <- bool.guard(!text.is_label(correct), Error(Nil))
      Ok(name <> no_label <> correct <> ".")
    }
  }
}

const no_label = " is not a Gleam argument name. Write "

/// Reads the wrong and the correct name of an argument from a message of
/// `argument`.
pub fn argument_name(message: String) -> Result(#(String, String), Nil) {
  use #(name, correct) <- result.map(string.split_once(message, no_label))
  #(name, string.drop_end(correct, 1))
}

/// Reads the name of the attribute from a message of `argument`.
pub fn wrong_argument(message: String) -> Result(String, Nil) {
  let after = case message {
    _ if message == no_key -> Ok(#(":key", ""))
    "gleamfc has no " <> name -> string.split_once(name, ". ")
    "Use " <> rest ->
      string.split_once(rest, ", not ")
      |> result.try(fn(parts) { string.split_once(parts.1 <> " ", ". ") })
    _ -> Error(Nil)
  }
  result.map(after, fn(parts) { parts.0 })
}

/// The message for `{name}` in a component call.
pub fn no_name(name: String) -> String {
  no_name_start <> name <> "={" <> name <> "}."
}

const no_name_start = "An argument needs its name. Write "

/// Reads the name from a message of `no_name`.
pub fn missing_name(message: String) -> Result(String, Nil) {
  use <- bool.guard(!string.starts_with(message, no_name_start), Error(Nil))
  text.drop_start(message, string.length(no_name_start))
  |> string.split_once("=")
  |> result.map(fn(parts) { parts.0 })
}

fn no_binding(name: String) -> String {
  "gleamfc has no "
  <> name
  <> ". Give the value and the event, for example value={model.name} on:input={NameChanged}."
}

/// HTML has no value for a `<select>`.
fn no_select_binding(name: String) -> String {
  "gleamfc has no "
  <> name
  <> ". Write on:change={NameChanged} on the <select>, and selected={name == model.name} on each <option>."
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
  let is_select_binding = tag == "select" && string.starts_with(name, "v-model")
  use <- bool.guard(is_select_binding, Ok(no_select_binding(name)))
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
  "HTML has no key attribute. Write the key in the block, for example {#each items as item (item.id)}. With no list, write {#key value} and {/key} around the element."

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
    "v-model" | "v-model." <> _ ->
      Ok(
        no_binding(name)
        <> " For a checkbox, write checked={model.done} on:check={DoneChanged}.",
      )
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
    "#" <> _ ->
      Ok(
        "gleamfc has no "
        <> name
        <> ". Write {#slot name} and {/slot} in the component call.",
      )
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
    "class" ->
      "gleamfc has no "
      <> name
      <> ". Write class={...}, or class:done={condition} for the class done."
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

// BLOCKS OF A FILE ------------------------------------------------------------

/// The message for an attribute of a `<script>` or a `<style>` that gleamfc
/// does not know.
pub fn block_attribute(block: String, name: String, value: String) -> String {
  let text = case value {
    "" -> name
    _ -> name <> "=\"" <> value <> "\""
  }
  case block, name {
    "script", "lang"
    | "script", "setup"
    | "script", "context"
    | "script", "module"
    | "script", "generic"
    | "script", "generics"
    ->
      "A gleamfc script has Gleam code. Remove "
      <> text
      <> ", and write the code in Gleam."
    "style", "scoped" -> style_scoped
    "style", "lang" ->
      "A gleamfc style has CSS, which can also have rules in rules. Remove "
      <> text
      <> "."
    _, _ ->
      "The <" <> block <> "> block has an unknown attribute: " <> name <> "."
  }
}

pub const style_scoped =
  "The rules of a gleamfc style are always only for this component. Remove scoped."

/// Finds a script that is not Gleam. It reads only the first line of code,
/// because a later line can be in a string. The result has the message and the
/// number of lines before that line.
pub fn script(code: String) -> Result(#(String, Int), Nil) {
  let #(before, after) =
    string.split(code, "\n")
    |> list.split_while(fn(line) {
      let line = string.trim(line)
      line == "" || string.starts_with(line, "//")
    })
  use line <- result.try(list.first(after))
  let code = string.split(line, "//") |> list.first |> result.unwrap("")
  let line = string.trim(code)
  let is_other =
    list.any(
      [
        "let ", "var ", "export ", "function ", "async ", "class ", "interface ",
        "import {", "import * ", "import \"", "import '", "$: ", "/*", "enum ",
      ],
      string.starts_with(line, _),
    )
    || string.starts_with(line, "import ")
    && { string.contains(line, " from \"") || string.contains(line, " from '") }
    // Gleam has no semicolon, but a string can have one.
    || string.starts_with(line, "const ")
    && string.ends_with(line, ";")
    && !string.contains(line, "\"")
  use <- bool.guard(!is_other, Error(Nil))
  Ok(#(
    "This is not Gleam code. A gleamfc script has Gleam imports, types, and functions.",
    list.length(before),
  ))
}

// CONDITIONS ------------------------------------------------------------------

/// Finds `and`, `or`, and `not` in a condition. They are names in Gleam, and no
/// Gleam expression has two names with only a space between them. A single `&`
/// or `|` is also not possible there.
pub fn condition(code: String) -> Result(String, Nil) {
  let has_word = fn(word) {
    case text.split_top_level(code, " " <> word <> " ") {
      [before, after, ..] -> ends_value(before) && starts_value(after)
      _ -> {
        // The condition can stop after the word, or start with it.
        let #(first, last) = #(word <> " ", " " <> word)
        string.ends_with(code, last)
        && ends_value(string.drop_end(code, string.length(last)))
        || string.starts_with(code, first)
        && starts_value(text.drop_start(code, string.length(first)))
      }
    }
  }
  let has_sign = fn(sign) {
    list.length(text.split_top_level(code, " " <> sign <> " ")) > 1
  }
  use <- bool.guard(
    has_sign("&"),
    Ok("Gleam has no &. Write && between two conditions."),
  )
  use <- bool.guard(
    has_sign("|"),
    Ok("Gleam has no |. Write || between two conditions."),
  )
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

/// Writes the operators of Gleam for the words that `condition` finds.
pub fn correct_condition(code: String) -> String {
  let joined = fn(code, word, operator) {
    text.split_top_level(code, " " <> word <> " ")
    |> string.join(" " <> operator <> " ")
  }
  let code =
    joined(code, "and", "&&")
    |> joined("or", "||")
    |> joined("&", "&&")
    |> joined("|", "||")
  case code {
    "not " <> rest -> "!" <> string.trim_start(rest)
    _ -> code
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
