//// Tests for the text of a name in the markup. The `|` in a text is the cursor.

import gleam/list
import gleam/result
import gleam/string
import gleamfc/language_server/components
import gleamfc/language_server/definition
import gleamfc/language_server/hover
import gleamfc/language_server/json_value.{Null}
import gleamfc/language_server/positions.{Position}
import gleamfc/language_server/style
import gleamfc/text

const button =
  "<!-- A button.\n     It is red. -->
<script args='label: String, kind: String = \"a\", children: List(Element(msg))'></script>"

const clock =
  "<script component=\"a-clock\">
component.on_attribute_change(\"minutes\", a)
event.emit(\"finished\", b)
</script>"

const script =
  "<script>\nimport gleam/int\nimport ui/button\nimport ui/clock\nimport ui/chart\n</script>\n"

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

pub fn empty() -> element.Element(msg) {
  element.none()
}

fn private(size size: Int) -> Element(msg) {
  todo
}
"

/// The name that the text is for, and the text. The name is empty if the server
/// has no text for the place. The result is an error if Gleam gets the request.
fn hover(text: String) -> Result(#(String, String), Nil) {
  let text = script <> text
  let assert Ok(#(before, after)) = string.split_once(text, "|")
  let source = before <> after
  let lines = string.split(before, "\n")
  let last = list.last(lines) |> result.unwrap("")
  let at = Position(list.length(lines) - 1, positions.utf16_length(last))
  let source_of = fn(module) {
    case module {
      "ui/button" -> Ok(button)
      "ui/clock" -> Ok(clock)
      _ -> Error(Nil)
    }
  }
  let gleam_source_of = fn(module) {
    case module {
      "ui/chart" -> Ok(chart)
      _ -> Error(Nil)
    }
  }
  let project =
    components.Project(
      source_of:,
      gleam_source_of:,
      modules: fn() { [] },
      has_snippets: True,
    )
  use answer <- result.map(hover.hover(source, at, project))
  case answer {
    Null -> #("", "")
    _ -> {
      let assert Ok(text) = json_value.get_string(answer, ["contents", "value"])
      let assert Ok(range) = json_value.get(answer, ["range"])
      let assert Ok(range) = positions.range_from_json(range)
      let #(to_end, _) = positions.split_at(source, range.end)
      let #(to_start, _) = positions.split_at(source, range.start)
      #(text.drop_start(to_end, string.length(to_start)), text)
    }
  }
}

pub fn a_component_shows_its_arguments_and_its_comment_test() {
  let text =
    "```gleam
button.view(
  label: String,
  kind: String = \"a\",
  children: List(Element(msg)),
)
```

A button.
It is red.

From `ui/button.gleamfc`."
  assert hover("é😀<but|ton.view />") == Ok(#("button.view", text))
  assert hover("<button.view></button.vi|ew>") == Ok(#("button.view", text))
}

pub fn an_argument_shows_its_type_and_default_test() {
  let text =
    "```gleam\nkind: String = \"a\"\n```\n\nAn argument of `button.view`.\n\nYou can omit this argument."
  assert hover("<button.view ki|nd=\"b\" />") == Ok(#("kind", text))
  let assert Ok(#("label", _)) =
    hover("<button.view>{#slot la|bel}a{/slot}</button.view>")
  assert hover("<button.view wr|ong=\"b\" />") == Ok(#("", ""))
}

pub fn a_small_view_shows_the_comment_before_it_test() {
  let views =
    "{#view pill_box()}a{/view}\n<!-- A pill. -->\n{#view pill(a: Int)}b{/view}"
  assert hover("<.pi|ll a={1} />" <> views)
    == Ok(#(
      ".pill",
      "```gleam\n.pill(\n  a: Int,\n)\n```\n\nA pill.\n\nA small view of this file.",
    ))
  assert hover("<.pill_|box />" <> views)
    == Ok(#(
      ".pill_box",
      "```gleam\n.pill_box()\n```\n\nA small view of this file.",
    ))
}

pub fn a_component_with_local_state_shows_its_attributes_and_events_test() {
  let assert Ok(#("clock.element", text)) = hover("<clock.ele|ment />")
  assert string.contains(text, "Attributes: `minutes`")
  assert string.contains(text, "Events: `on:finished`")
  let assert Ok(#("minutes", _)) = hover("<clock.element min|utes=\"1\" />")
  let assert Ok(#("on:finished", text)) =
    hover("<clock.element on:fin|ished={A} />")
  assert string.contains(text, "An event of this component.")
}

pub fn each_name_in_a_tag_has_its_own_text_test() {
  use #(markup, name, part) <- list.each([
    #("<inp|ut>", "input", "Elements/input"),
    #("<p hid|den>", "hidden", "takes a `Bool`"),
    #("<p aria-bu|sy={a}>", "aria-busy", "takes a `Bool`"),
    #("<a hr|ef={a}>", "href", "takes a `String`"),
    #("<p style:wi|dth={a}>", "style:width", "CSS property `width`"),
    #("<input on:in|put.debounce(300)={A}>", "on:input", "with a `String`"),
    #("<input on:input.deb|ounce(300)={A}>", "debounce(300)", "300 mill"),
    #(
      "<p on:click.prevent_default.st|op_propagation>",
      "stop_propagation",
      "parent elements",
    ),
    #("<p on:drop.decode={a} on:dr|ag.decode={b}>", "on:drag", "`Decoder(msg)`"),
    #("<form on:sub|mit={A}>", "on:submit", "`on:submit={Sent(_)}`"),
    #("{#ea|ch a as b}{/each}", "{#each", "each item of a list"),
    #("{#if a}{:el|se}{/if}", "{:else", "no condition"),
    #("{#if a}{/i|f}", "{/if", "first branch"),
    #("<input default_va|lue={a} />", "default_value", "the browser owns"),
    #("<p {#i|f a}id=\"b\"{/if} />", "{#if", "around attributes"),
    // The text has an error.
    #("<p><b on:cl|ick=</p>", "on:click", "sends the message"),
  ])
  let assert Ok(#(found, text)) = hover(markup)
  assert #(markup, found) == #(markup, name)
  assert string.contains(text, part)
}

pub fn a_class_shows_its_rules_test() {
  let style = "<style>\n.a, .b {\n  color: red;\n}\n.b2 { top: 0; }\n</style>"
  let rule = "```css\n.a, .b {\n  color: red;\n}\n```"
  assert hover("<p class=\"x |b\">" <> style) == Ok(#("b", rule))
  assert hover("<p class=\"|x b\">" <> style) == Ok(#("", ""))
  let assert Ok(#("class:b", text)) = hover("<p class:|b={c}>" <> style)
  assert string.ends_with(text, rule)
}

pub fn gleam_answers_for_its_code_test() {
  assert hover("{int.to_str|ing(1)}") == Error(Nil)
  assert hover("<p id={a|b}>") == Error(Nil)
  // A function of a module that is not a component file.
  assert hover("<int.to_str|ing />") == Error(Nil)
  // Text and names that nobody knows have no text.
  assert hover("<p>te|xt</p>") == Ok(#("", ""))
  assert hover("<p data-a|b=\"c\">") == Ok(#("", ""))
}

pub fn the_places_of_a_class_are_in_the_selectors_test() {
  let source =
    "<p>é</p>\n<style>\n.ab, /* .a */ p.é:not(.a) .a {\n  &.a { top: .5em; }\n}\n@media print {\n  b,\n  .a { top: 0; }\n}\n</style>"
  let texts =
    list.map(style.places_of(source, "a"), fn(range) {
      let #(before, _) = positions.split_at(source, range.end)
      let #(_, text) = positions.split_at(before, range.start)
      #(text, range.start.line, range.start.character)
    })
  assert texts == [#("a", 2, 23), #("a", 3, 4), #("a", 7, 3)]
  assert style.places_of(source, "b") == []
}

pub fn the_definition_of_a_class_is_in_the_style_test() {
  let style = "</p>\n<style>.a { top: 0; }</style>"
  let find = fn(text) {
    let assert Ok(#(before, after)) = string.split_once(text <> style, "|")
    let at = Position(0, string.length(before))
    definition.definition(before <> after, at, "file:///a")
    |> result.map(fn(answer) {
      let assert json_value.Array(places) = answer
      list.length(places)
    })
  }
  assert find("<p class=\"b {c} |a\">") == Ok(1)
  assert find("<p class:a|={b}>") == Ok(1)
  assert find("<p class=\"b|\">") == Ok(0)
  // Gleam gets the request for all other places.
  assert find("<p class=\"{a|}\">") == Error(Nil)
  assert find("<p id=\"a|\">") == Error(Nil)
  assert find("<p>a|") == Error(Nil)
}

pub fn the_rules_of_a_class_are_also_in_other_rules_test() {
  let source =
    "<style>\n@media print { .a { top: 0; } }\n.b {\n  .a {\n    left: 0;\n  }\n}\n</style>"
  assert style.rules_of(source, "a")
    == [".a { top: 0; }", ".a {\n  left: 0;\n}"]
}

pub fn a_gleam_function_shows_its_arguments_and_its_comment_test() {
  let text =
    "```gleam
chart.view(
  points: List(#(Int, Int)),
  on_select: fn(Int) -> msg,
  title: String,
)
```

Draws a line.

It is red.

From `ui/chart.gleam`."
  assert hover("<ch|art.view />") == Ok(#("chart.view", text))
  let text =
    "```gleam\non_select: fn(Int) -> msg\n```\n\nAn argument of `chart.view`."
  assert hover("<chart.view on_sel|ect={a} />") == Ok(#("on_select", text))
  // Gleam knows more about this function.
  assert hover("<chart.ax|is size={1} />") == Error(Nil)
}
