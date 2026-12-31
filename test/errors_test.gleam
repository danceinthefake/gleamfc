//// Tests of `compiler.errors`, which finds all errors of a component file.

import gleam/list
import gleam/result
import gleam/string
import gleamfc/compiler

/// The errors of a file as `line:column start of the message`.
fn errors(source: String) -> List(String) {
  let assert Error(first) = compiler.compile(source, "x", "x")
  use error <- list.map(compiler.errors(source:, first:))
  let start = string.slice(error.message, 0, 20)
  string.inspect(error.line)
  <> ":"
  <> string.inspect(error.column)
  <> " "
  <> start
}

pub fn errors_in_one_element_test() {
  assert errors(
      "<div className=\"a\" on:click.foo={X}>
  <p class=lead>a &foo; b</p>
  <Button label=\"x\">{else}</Button>
</div>",
    )
    == [
      "1:6 Use class, not class",
      "1:20 Unknown event modifi",
      "2:12 Put the attribute va",
      "2:19 Unknown character re",
      "3:3 A tag name must not ",
      "3:21 Write {:else} or {:e",
    ]
}

pub fn errors_in_blocks_test() {
  assert errors(
      "<ul>
  {#each names}<li>a</li>{/each}
  {#foo a}<li>b</li>{/foo}
  {#if a}<li><b>c{:else}d</b></li>{/if}
</ul>
{#view a.b()}<i>{}</i>{/view}",
    )
    == [
      "2:3 Expected {#each item",
      "3:3 Unknown block. Use {",
      "4:18 Expected </b> to clo",
      "6:1 Expected {#view name",
      "6:17 Expected a Gleam exp",
    ]
}

/// A wrong closing tag also leaves its element open, but it is one mistake.
pub fn wrong_closing_tag_is_one_error_test() {
  assert errors("<div><b>x</srong> <i>y</i></div>\n{#view a()}<p>{/view}")
    == ["1:10 Expected </b> to clo", "2:15 Expected </p> to clo"]
}

pub fn missing_closing_tag_is_one_error_test() {
  assert errors("<main>\n<p>a\n<div>b</div>\n<ul></ul>\n</main>")
    == ["3:1 <div> is not permitt"]
}

/// The end of the input is one place, also for more than one open element.
pub fn end_of_input_is_one_error_test() {
  assert errors("<div>\n  <section>\n    <b>x") == ["3:9 Expected </b> to clo"]
}

/// After a quote or a brace with no end, the parser goes on at the next
/// top-level node.
pub fn errors_after_hidden_text_test() {
  assert errors(
      "<div className=\"a\">
  <p {#each b}>x</p>
  <p htmlFor=\"c\">not found</p>
</div>

<!--
<p className=\"in a comment\"></p>
-->
<i className=\"d\"></i>",
    )
    == [
      "1:6 Use class, not class",
      "2:6 In a tag, {#if} is t",
      "9:4 Use class, not class",
    ]
}

pub fn text_after_an_open_comment_is_no_error_test() {
  assert errors("<b className=\"a\"></b>\n<!-- a\n<p className=\"b\"></p>")
    == ["1:4 Use class, not class", "2:1 This comment has no "]
}

pub fn a_view_after_an_open_element_test() {
  assert errors("<div>\n  <p>x\n\n{#view a()}<b>{}</b>{/view}")
    == ["4:1 Put {#view} at the t", "4:15 Expected a Gleam exp"]
}

pub fn a_slot_after_a_wrong_call_is_no_error_test() {
  assert errors("<Panel>{#slot title}{}{/slot}</Panel>")
    == ["1:1 A tag name must not ", "1:21 Expected a Gleam exp"]
}

/// Errors of the markup do not hide the errors of the blocks.
pub fn errors_in_all_blocks_test() {
  assert errors(
      "<script lang=\"ts\"></script>
<p className=\"a\"></p>
<style scoped></style>
<script></script>
{#view a(b: Int = )}<b></b>{/view}",
    )
    == [
      "1:1 A gleamfc script has",
      "2:4 Use class, not class",
      "3:1 The rules of a gleam",
      "4:1 This file has more t",
      "5:1 The argument b has n",
    ]
}

pub fn errors_after_a_wrong_block_test() {
  assert errors("<script args=\"a: String = \"b\"\"></script>\n<p>{}</p>")
    == ["1:29 Expected an attribut", "2:4 Expected a Gleam exp"]
}

/// The end of a branch also ends a value with no quotes.
pub fn value_without_quotes_in_a_branch_test() {
  assert errors("<p {#if a}lang=b{:else}lang=c{/if}>{}</p>")
    == [
      "1:16 Put the attribute va",
      "1:29 Put the attribute va",
      "1:36 Expected a Gleam exp",
    ]
}

/// Without its first quote, a value makes the rest of its tag unclear.
pub fn missing_first_quote_is_one_error_test() {
  assert errors("<p class=a title=\"b\">x</p>\n<p class=a\" id=\"b\">x</p>")
    == ["1:10 Put the attribute va", "2:10 Put the attribute va"]
}

pub fn an_open_textarea_is_one_error_test() {
  assert errors(
      "<form>\n  <textarea value={a}>\n  <b>x</b>\n  <i>y</i>\n</form>",
    )
    == ["3:3 <textarea> can have "]
}

const no_string_end = " This string has no c"

const no_value_end = " This value has no cl"

/// The message is at the first quote of the string, not at the `{`, and the
/// parser goes on after the `}`.
pub fn string_without_closing_quote_test() {
  assert errors("<div>\n  <p>{\"a}</p>\n  <p class=\"b\">{}</p>\n</div>")
    == ["2:7" <> no_string_end, "3:16 Expected a Gleam exp"]
  assert errors("<p>{\"a} and {\"b\"}</p>") == ["1:5" <> no_string_end]
  assert errors("<b on:click={Add(\"a)}>x</b>\n<b class=\"b\">{}</b>")
    == ["1:18" <> no_string_end, "2:14 Expected a Gleam exp"]
  assert errors("{#if a == \"x}\n  <b class=\"b\">b</b>\n{/if}")
    == ["1:11" <> no_string_end]
  assert errors("<p>{\"a") == ["1:5" <> no_string_end]
}

/// The quotes after the missing one have the wrong role, so the first string
/// is the one with the mistake.
pub fn first_of_two_strings_without_closing_quote_test() {
  assert errors("{#each [\"a, \"b\"] as c}<b>{c}</b>{/each}\n<i id=\"d\"></i>")
    == ["1:9" <> no_string_end]
  assert errors(
      "<p>{case a { True -> \"x False -> \"y\" }}</p>\n<i id=\"d\"></i>",
    )
    == ["1:22" <> no_string_end]
}

pub fn value_without_closing_quote_test() {
  assert errors("<p title=\"a>x</p>\n<p class=\"b\">{}</p>")
    == ["1:10" <> no_value_end, "2:14 Expected a Gleam exp"]
  assert errors("<p title=\"a class=\"b\">{}</p>")
    == ["1:10" <> no_value_end, "1:23 Expected a Gleam exp"]
  assert errors("<a.view label=\"two words />\n<p class=\"b\">{}</p>")
    == ["1:15" <> no_value_end, "2:14 Expected a Gleam exp"]
  assert errors("<div class=\"a>\n  {#if b}<i id=\"c\">{}</i>{/if}\n</div>")
    == ["1:12" <> no_value_end, "2:20 Expected a Gleam exp"]
  assert errors("<link rel=\"a href=\"/b.css\" />") == ["1:11" <> no_value_end]
}

/// Each of these texts looks like a missing quote but is correct.
pub fn correct_quotes_have_no_error_test() {
  let is_correct = fn(source) {
    result.is_ok(compiler.compile(source, "x", "x"))
  }
  assert is_correct("<p>{\"a}\n  </p> <p class=\" <> \"b\"}</p>")
  assert is_correct("<p title=\"a > b\" lang=\"x= y\" class=\"{\"a}\"}\">x</p>")
  assert is_correct("<p>{[\"}\", \"{\"] |> string.join(\"}\")}</p>")
  assert is_correct("<a href=\"/b?c=\" id=\"d e=\">x</a>")
  assert is_correct("<a href=\"b c=\"/>")
}

/// A block in a value is still a different mistake.
pub fn block_in_a_value_test() {
  assert errors("<p class=\"a {#if b}c{/if}\">x</p>")
    == ["1:13 A control block is n"]
}

/// The end tag of a block with no sign must not close the block around it.
/// If it does, correct code after it looks wrong.
pub fn errors_after_a_block_with_no_sign_test() {
  let message = " Write {#if condition"
  assert errors(
      "<box.view>{#if a}{if b}x{/if}{:else}{@let n = 1}{n}{/if}</box.view>",
    )
    == ["1:18" <> message]
  assert errors(
      "<table>{#if a}<tbody><tr><td>{@if b}x{:else}y{/if}</td></tr><tr><td>{}</td></tr></tbody>{/if}</table>",
    )
    == ["1:30" <> message, "1:69 Expected a Gleam exp"]
  assert errors("{#each a as b}{each c as d}{d}{/each}{}{/each}")
    == ["1:15 Write {#each items a", "1:38 Expected a Gleam exp"]
}

pub fn a_file_with_an_error_also_has_warnings_test() {
  let source = "<p v-if=\"a\">&foo;</p>\n<p class=b @click=\"a\">c</p>"
  let assert Error(first) = compiler.compile(source, "x", "x")
  let #(errors, warnings) = compiler.messages(source:, first:)
  assert list.length(errors) == 2
  assert list.map(warnings, fn(warning) { #(warning.line, warning.column) })
    == [#(1, 4), #(2, 12)]
}

pub fn a_script_of_another_language_test() {
  let first = fn(script) {
    errors("<script>\n" <> script <> "\n</script>\n<p>a</p>")
    |> list.map(string.slice(_, 0, 24))
  }
  assert first("\n// a\nimport a from \"b\"") == ["4:1 This is not Gleam co"]
  assert first("let a = 1") == ["2:1 This is not Gleam co"]
  assert first("const a = b;") == ["2:1 This is not Gleam co"]
  // These lines are correct in Gleam.
  let is_gleam = fn(script) {
    let source = "<script>\n" <> script <> "\n</script>\n<p>a</p>"
    let assert Ok(_) = compiler.compile(source:, path: "a", module_name: "a")
  }
  let _ = is_gleam("const a = \"b;\nlet c\"")
  let _ = is_gleam("import a/b.{c} // from \"d\"\n")
  is_gleam("import a\nconst b = \"\nimport c from 'd'\"")
}
