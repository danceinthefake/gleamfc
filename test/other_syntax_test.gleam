//// Tests for the messages about the syntax of other frameworks.

import gleam/list
import gleam/string
import gleamfc/compiler
import gleamfc/sourcemap

/// The warnings of a file as `line:column start of the message`.
fn warnings(source: String) -> List(String) {
  let assert Ok(output) =
    compiler.compile(source:, path: "src/a.gleamfc", module_name: "a")
  use warning <- list.map(output.warnings)
  string.inspect(warning.line)
  <> ":"
  <> string.inspect(warning.column)
  <> " "
  <> warning.message
}

fn has_warning(source: String, start: String) -> Nil {
  let assert [warning] = warnings(source)
  assert string.starts_with(warning, start)
}

fn has_error(source: String, part: String) -> Nil {
  let assert Error(error) = compiler.compile(source, "src/a.gleamfc", "a")
  assert string.contains(error.message, part)
}

pub fn a_directive_of_vue_has_a_warning_test() {
  has_warning("<p v-if=\"a\">b</p>", "1:4 gleamfc has no v-if. Write {#if")
  has_warning(
    "<ul>\n  <li id=\"b\" v-for=\"a in b\">c</li>\n</ul>",
    "2:14 gleamfc has no v-for. Write {#each",
  )
  has_warning("<p @click.stop=\"a\">b</p>", "1:4 gleamfc has no @click.stop")
  has_warning("<p :class=\"a\">b</p>", "1:4 gleamfc has no :class. Write class")
  let has_part = fn(source, part) {
    assert list.any(warnings(source), string.contains(_, part))
  }
  has_part("<p :class=\"{ a: b }\">c</p>", "class:done={condition}")
  has_part("<select v-model=\"a\"></select>", "on each <option>")
  has_part("<input type=\"checkbox\" v-model=\"a\">", "on:check={DoneChanged}")
  has_warning("<my-card v-bind:id=\"a\" />", "1:10 gleamfc has no v-bind:id")
  has_error("<x.view v-if=\"a\" />", "Write {#if condition}")
  has_error("<x.view className=\"a\" />", "Use class")
  has_error("<x.view @click=\"a\" />", "not a Gleam argument name")
}

pub fn alpine_has_no_warning_test() {
  assert warnings("<p x-data><b @click=\"a\" :class=\"b\">c</b></p>") == []
  assert warnings("<p {attribute.attribute(\"@click\", \"a\")}>b</p>") == []
}

pub fn an_attribute_with_no_effect_has_a_warning_test() {
  has_warning("<li key={a}>b</li>", "1:5 HTML has no key attribute")
  has_warning("<button disabled=\"false\">b</button>", "1:9 In HTML, disabled")
  has_warning("<p id=\"a\" lang=\"b\" id=\"c\">d</p>", "1:20 This tag already")
  has_warning("<p on:keyDown={a}>b</p>", "1:4 A browser has no event keyDown")
  has_warning("<p on:click={a} on:click={b}>c</p>", "1:17 This tag already")
}

pub fn a_correct_attribute_has_no_warning_test() {
  use source <- list.each([
    "<my-list key={a} open=\"false\" on:keyDown={b} />",
    "<p class=\"a\" class=\"b\" style=\"c\" style=\"d\" class:e={f}>g</p>",
    "<p {#if a}id=\"b\"{:else}id=\"c\"{/if}>d</p>",
    "<p aria-hidden=\"false\" draggable=\"false\" contenteditable=\"false\">a</p>",
    "<button disabled=\"disabled\" on:click={a}>b</button>",
    "<x.view key={a} open=\"false\" />",
    "<p hx-on:click=\"a\" data-v-if=\"b\">c</p>",
  ])
  assert warnings(source) == []
}

pub fn a_module_name_as_an_element_has_a_warning_test() {
  let script = "<script>\nimport ui/card\nimport ui/option\n</script>\n"
  has_warning(script <> "<card title=\"a\" />", "5:1 HTML has no <card>")
  assert warnings(
      script <> "<!-- <card /> --><card.view /><card-list /><option>a</option>",
    )
    == []
  assert warnings("<card />") == []
}

pub fn a_wrong_word_or_sign_has_the_correct_form_test() {
  has_error("{#for a in b}c{/for}", "{#each items as item}")
  has_error("{#match a}b{/match}", "{#case value}")
  has_error("{#unless a}b{/unless}", "{#if !condition}")
  has_error("{@const a = 1}{a}", "{@let name = value}")
  has_error("{@html a}", "element.unsafe_raw_html")
  has_error("<p>{/* a */}b</p>", "<!-- text -->")
  has_error("<p {/* a */}>b</p>", "comment is not permitted")
  has_error("<p {...a}>b</p>", "{..a}")
  has_error("<x.view {name} />", "Write name={name}")
  has_error("{#view Row(a: Int)}b{/view}", "lowercase letter")
  has_error("<svelte:head><title>a</title></svelte:head>", "set_title")
  has_error("<p id = \"a\">b</p>", "no space before and after =")
  has_error("<p id= \"a\">b</p>", "no space before and after =")
  has_error("<p id=\"a\", lang=\"b\">c</p>", "Remove the comma")
}

pub fn a_comment_of_jsx_hides_no_other_error_test() {
  let source = "<p>{/* } */}<b className=\"a\">b</b></p>"
  let assert Error(first) = compiler.compile(source, "x", "x")
  let errors = compiler.errors(source:, first:)
  assert list.map(errors, fn(error) { error.column }) == [4, 16]
}

pub fn a_word_in_a_condition_test() {
  has_error("{#if a and b}c{/if}", "Write &&")
  has_error("{#if a}b{:else if c == \"d\" or e(f)}g{/if}", "Write ||")
  has_error("{#if not a}b{/if}", "Write !")
  use code <- list.each([
    "a == \"b and c\"", "and == or", "a == and && b", "not == a", "not(a)",
    "f(a, or) || not",
  ])
  assert warnings("{#if " <> code <> "}b{/if}") == []
}

pub fn a_condition_that_is_not_complete_test() {
  let message = "I was not expecting this\nFound `->`, expected one of: \n- `}`"
  assert sourcemap.condition_message(message)
    == "I was not expecting this\nThis condition is not complete.\n"
}

pub fn code_of_javascript_has_a_hint_test() {
  let hint = fn(message, part) {
    let assert Ok(hint) = sourcemap.hint(message)
    assert string.contains(hint, part)
  }
  let types = fn(expected, found) {
    "Type mismatch\n\nExpected type:\n\n    "
    <> expected
    <> "\n\nFound type:\n\n    "
    <> found
  }
  hint(types("String", "Int"), "int.to_string")
  hint(types("String", "Bool"), "{#if value}")
  hint(types("String", "option.Option(String)"), "is Some(text)")
  hint(types("Bool", "String"), "value != \"\"")
  hint(types("Bool", "List(a.Item)"), "value != []")
  hint("Unknown variable\n\nThe name `null` is not in scope here.", "Option")
  hint("Unknown variable\n\nThe name `true` is not in scope here.", "True")
  hint("I was not expecting this\n\nFound `[`, expected one of:", "list.first")
  let on_change = fn(found) {
    types("fn(String) -> Msg", found) <> "\n\n<input on:change={A}>"
  }
  hint(on_change("fn(Bool) -> Msg"), "gives a Bool")
  hint(on_change("Msg"), "NameChanged(String)")
  assert sourcemap.hint(on_change("fn(Int) -> Msg")) == Error(Nil)
  assert sourcemap.hint(types("fn(String) -> Msg", "Msg")) == Error(Nil)
  let syntax = "This parenthesis cannot be understood here\n\n"
  hint(syntax <> "<b on:click={() => save()}>", "on:click={Saved}")
  assert sourcemap.hint(syntax <> "<b>{(a)}</b>") == Error(Nil)
  hint(
    "I can't figure out what to do with this character\n\n{$emit('close')}",
    "The parent gives its message",
  )
  assert sourcemap.hint(types("Int", "String")) == Error(Nil)
  assert sourcemap.hint("The name `nullable` is not in scope here.")
    == Error(Nil)
}
