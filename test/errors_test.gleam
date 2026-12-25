//// Tests of `compiler.errors`, which finds all errors of a component file.

import gleam/list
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
      "1:19 The script language ",
      "2:4 Use class, not class",
      "3:15 The <style> block ha",
      "4:1 This file has more t",
      "5:1 The argument b has n",
    ]
}

pub fn errors_after_a_wrong_block_test() {
  assert errors("<script args=\"a: String = \"b\"\"></script>\n<p>{}</p>")
    == ["1:29 Expected an attribut", "2:4 Expected a Gleam exp"]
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
