//// Tests for the completion in the markup. The `|` in a text is the cursor.

import gleam/list
import gleam/result
import gleam/string
import gleamfc/language_server/components
import gleamfc/language_server/json_value.{type JsonValue, Array}
import gleamfc/language_server/markup
import gleamfc/language_server/place.{
  Attribute, Block, Class, ClosingTag, Code, OpenBlock, OpenTag, Other, Slot,
  Tag, TagBlock,
}
import gleamfc/language_server/positions.{Position}

pub fn the_place_of_the_cursor_test() {
  use #(text, expected) <- list.each([
    #("<p>a", Other),
    #("<bu", Tag("bu", [])),
    #("<p>a < b <", Tag("", [OpenTag("p")])),
    #("<br><img src=\"a\" /><p></p><i>a</", ClosingTag("", [OpenTag("i")])),
    #("<ul>{#each a as b}<li", Tag("li", [OpenBlock("each"), OpenTag("ul")])),
    #("<p a=\"1\" on:x={b} c", Attribute("p", "c", ["on:x", "a"])),
    #("<p {..a} b='>' ", Attribute("p", "", ["b"])),
    #("<p class=\"a {b} cd", Class("cd")),
    #("<p a {#i", TagBlock("{#i", "p", False)),
    #("<p {#if a}b{:", TagBlock("{:", "p", True)),
    #("<p {#if a}b{/if} {/", TagBlock("{/", "p", False)),
    #("<p a {#if a}b {:else}c {/if}d ", Attribute("p", "", ["d", "c", "a"])),
    #("<p a {#if a}b {:else}", Attribute("p", "", ["a"])),
    #("<p {#if a", Code),
    #("<p {#(", Code),
    #("<p id=\"a", Other),
    #("<p id=\"a {b", Code),
    #("<p on:x={a(\"}\", ", Code),
    #("{#if a}b{/if}{:", Block("{:", [])),
    #("{#if a}b{:e", Block("{:e", [OpenBlock("if")])),
    #("{#if a > ", Code),
    #("{a <> \"<b", Code),
    #("{// it's {\na}<b", Tag("b", [])),
    #("<!-- <p {a", Other),
    #("<a.view>{#slot ti", Slot("ti", "a.view")),
    #("<a.view>{#slot row as x", Code),
    #("<script>\nlet a = \"<b", Code),
    #("<script args=\"a: In", Code),
    #("<script ar", Attribute("<script", "ar", [])),
    #("<div><script>a", Other),
    #("<style>\n.a { c", Other),
    #("<script>\n</script>\n<p ", Attribute("p", "", [])),
  ])
  assert #(text, place.at_end(text)) == #(text, expected)
}

const button =
  "<script args='label: String, kind: String = \"a\", icon: Element(msg), children: List(Element(msg))'></script>"

/// An ordinary Gleam module.
const chart =
  "import lustre/element.{type Element}

/// Draws a line.
///
/// It is red.
@deprecated(\"a\")
pub fn view(
  // The points, from left to right.
  points points: List(#(Int, Int)),
  on_select on_select: fn(Int) -> msg,
  title title: String,
) -> Element(msg) {
  todo
}

pub fn axis(size size: Int, kind: String) -> Element(msg) {
  todo
}

pub fn count(of points: List(Int)) -> Int {
  todo
}

pub fn untyped(draw draw: fn(Int) -> Element(msg)) {
  draw(1)
}

pub fn empty() -> element.Element(msg) {
  element.none()
}

fn private(size size: Int) -> Element(msg) {
  todo
}
"

fn project(has_snippets: Bool) -> components.Project {
  let clock =
    "<script component=\"a-clock\" args=\"model: Model\">
component.on_attribute_change(\"minutes\", a)
event.emit(\"finished\", b)
</script>"
  let kit = "{#view pill(text: String)}{text}{/view}"
  let long = "<script args=\"\n  a: Int,\n  b: Int,\n\"></script>\n<p>a</p>"
  let theme = "<!-- Colors -->\n<style global>p { x: y; }</style>\n"
  let modules = [
    #("ui/button", components.ComponentFile(button)),
    #("ui/clock", components.ComponentFile(clock)),
    #("ui/plain", components.ComponentFile("<p>a</p>")),
    #("ui/kit", components.ComponentFile(kit)),
    #("ui/long", components.ComponentFile(long)),
    #("ui/theme", components.ComponentFile(theme)),
    #("ui/chart", components.GleamModule(chart)),
  ]
  components.Project(
    source_of: list.key_find(modules, _),
    modules: fn() { modules },
    has_snippets:,
  )
}

/// The list at the cursor in a text.
fn complete(text: String, has_snippets: Bool) -> List(JsonValue) {
  let assert Ok(#(before, after)) = string.split_once(text, "|")
  let lines = string.split(before, "\n")
  let last = list.last(lines) |> result.unwrap("")
  let at = Position(list.length(lines) - 1, positions.utf16_length(last))
  let assert Ok(answer) =
    markup.complete(before <> after, at, project(has_snippets))
  let assert Ok(Array(items)) = json_value.get(answer, ["items"])
  items
}

fn labels(text: String) -> List(String) {
  use item <- list.filter_map(complete(text, True))
  json_value.get_string(item, ["label"])
}

/// The text after a person selects an item.
fn select(text: String, label: String, has_snippets: Bool) -> String {
  let assert Ok(item) =
    complete(text, has_snippets)
    |> list.find(fn(item) {
      json_value.get_string(item, ["label"]) == Ok(label)
    })
  let assert Ok(edit) = json_value.get(item, ["textEdit"])
  let assert Ok(Array(edits)) = json_value.get(item, ["additionalTextEdits"])
  use source, edit <- list.fold([edit, ..edits], string.replace(text, "|", ""))
  let assert Ok(range) = json_value.get(edit, ["range"])
  let assert Ok(range) = positions.range_from_json(range)
  let assert Ok(new_text) = json_value.get_string(edit, ["newText"])
  let #(before, _) = positions.split_at(source, range.start)
  let #(_, after) = positions.split_at(source, range.end)
  before <> new_text <> after
}

pub fn a_component_call_has_only_its_arguments_test() {
  let script = "<script>\nimport ui/button\nimport ui/clock\n</script>\n"
  assert labels(script <> "<button.view | />") == ["label", "kind", "icon"]
  assert labels(script <> "<button.view kind=\"b\" l| icon={a} />") == ["label"]
  assert labels(script <> "<button.view>{#slot |}") == ["icon"]
  assert labels("<.a |>{#view a(b: Int)}{/view}") == ["b"]
  assert labels(script <> "<clock.element |") |> list.take(2)
    == ["minutes", "on:finished"]
}

pub fn a_tag_can_add_its_import_test() {
  let script = "<script args=\"a: Int\">\nimport ui/clock\n</script>\n"
  assert select(script <> "é😀 <butt| b", "button.view", True)
    == "<script args=\"a: Int\">\nimport ui/button\nimport ui/clock\n</script>\né😀 <button.view b"
  let all = labels(script <> "<|")
  assert list.contains(all, "clock.element")
  assert list.contains(all, "plain.view")
  assert list.contains(all, "kit.pill")
  assert !list.contains(all, "kit.view")
  assert list.contains(all, "section")
  assert labels("<svg><cir|") |> list.contains("circle")
  assert !list.contains(labels("<svg><di|"), "div")
  assert labels("<g><cir|") |> list.contains("circle")
  assert labels("<svg><foreignObject><di|") |> list.contains("div")
  assert !list.contains(labels("<div><cir|"), "circle")
  // A small view can have only parts of an `<svg>`.
  let view = labels("{#view dot()}{#if a}<|")
  assert list.contains(view, "circle") && list.contains(view, "div")
}

pub fn the_blocks_fit_the_open_block_test() {
  assert labels("{#|") == ["{#if}", "{#each}", "{#case}", "{#key}", "{#view}"]
  assert labels("<a.view>{#|") |> list.last == Ok("{#slot}")
  assert labels("{#if a}{:|") == ["{:else}", "{:else if}"]
  assert labels("{#each a as b}<p>{:|") == ["{:else}"]
  assert labels("{#case a}{:|") == ["{:is}"]
  assert labels("{#key a}{#if b}{/if}{/|") == ["{/key}"]
  assert labels("a{:|") == []
  assert labels("<p {#|") == ["{#if}"]
  assert labels("<p {#if a}b {:|") == ["{:else}", "{:else if}"]
  assert labels("<p {#if a}b {/|") == ["{/if}"]
  assert labels("<p {/|") == []
  assert labels("<button.view {#|") == []
  assert labels("<button.element {#|") == ["{#if}"]
  // Some editors add the closing brace.
  assert select("{#i|}", "{#if}", True) == "{#if $1}{/if}"
  assert select("<p>a</|>", "p", True) == "<p>a</p>"
}

pub fn an_editor_with_no_snippets_gets_the_text_to_the_cursor_test() {
  assert select("<p on:cl|", "on:click", True) == "<p on:click={$1}"
  assert select("<p on:cl|", "on:click", False) == "<p on:click={"
  assert select("<p hid|", "hidden", False) == "<p hidden"
}

pub fn the_modifiers_that_an_event_has_are_not_in_the_list_test() {
  let labels = labels("<p on:click.stop_propagation.|")
  assert list.length(labels) == 4
  assert list.first(labels) == Ok("on:click.stop_propagation.prevent_default")
}

pub fn the_classes_come_from_the_selectors_of_the_style_test() {
  let style =
    "<style>\n.a, p.b:hover { margin: .5em; background: url(x.png); .c { d: e } }\n@media (a: 1.5em) { .f { g: h } }\n/* .no { } */\n</style>"
  assert labels("<p class=\"x |\"></p>" <> style) == ["a", "b", "c", "f"]
  assert labels("<p class:|></p>" <> style)
    == ["class:a", "class:b", "class:c", "class:f"]
}

pub fn a_file_with_only_styles_has_no_component_test() {
  assert labels("<|") |> list.contains("plain.view")
  assert !{ labels("<|") |> list.contains("theme.view") }
}

// ORDINARY GLEAM FUNCTIONS ----------------------------------------------------

pub fn a_tag_can_call_the_functions_of_a_gleam_module_test() {
  let text = "<script>\nimport ui/chart as line\n</script>\n<line.|"
  let calls = list.filter(labels(text), string.starts_with(_, "line."))
  // The other functions have an argument with no label, give no element, have
  // no type for the result, or are private.
  assert calls == ["line.view", "line.empty"]
}

pub fn the_arguments_of_a_gleam_function_are_in_the_list_test() {
  let text =
    "<script>\nimport ui/chart\n</script>\n<chart.view points={a} |></chart.view>"
  assert labels(text) == ["on_select", "title"]
  assert select(text, "title", False) == string.replace(text, "|", "title=\"")
}

pub fn arguments_on_more_than_one_line_are_on_one_line_in_the_list_test() {
  let text = "<script>\nimport ui/long\n</script>\n<long.|"
  let assert Ok(item) =
    list.find(complete(text, True), fn(item) {
      json_value.get_string(item, ["label"]) == Ok("long.view")
    })
  assert json_value.get_string(item, ["detail"]) == Ok("(a: Int, b: Int)")
}

pub fn a_gleam_function_with_no_import_brings_its_import_test() {
  let text = "<script>\nimport gleam/int\n</script>\n<ch|"
  assert list.contains(labels(text), "chart.view")
  assert string.starts_with(
    select(text, "chart.view", True),
    "<script>\nimport ui/chart\nimport gleam/int\n</script>\n<chart.view",
  )
}
