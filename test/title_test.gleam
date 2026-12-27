//// Tests for the warning about a `<title>` that has no effect.

import gleam/list
import gleam/string
import gleamfc/compiler

/// The places of the warnings about a title.
fn places(source: String) -> List(#(Int, Int)) {
  let assert Ok(output) =
    compiler.compile(source:, path: "src/a.gleamfc", module_name: "a")
  use warning <- list.filter_map(output.warnings)
  case string.starts_with(warning.message, "This <title>") {
    True -> Ok(#(warning.line, warning.column))
    False -> Error(Nil)
  }
}

pub fn a_title_in_the_visible_page_has_a_warning_test() {
  assert places("<title>About</title>\n<h1>About</h1>") == [#(1, 1)]
  assert places("<main>\n  <title>About</title>\n</main>") == [#(2, 3)]
  assert places("<div><a><title>About</title></a></div>") == [#(1, 9)]
  assert places("{#if True}<title>A</title>{/if}<p>a</p>") == [#(1, 11)]
  assert places(
      "<html><head><title>A</title></head><body><title>B</title></body></html>",
    )
    == [#(1, 42)]
}

pub fn a_correct_title_has_no_warning_test() {
  use source <- list.each([
    "<html><head><title>A</title></head><body><h1>A</h1></body></html>",
    "<head><meta charset=\"utf-8\" /><title>A</title></head>",
    // The parts of a head and of a drawing can be components.
    "<title>A</title>",
    "<meta charset=\"utf-8\" />\n<title>A</title>",
    "<g><title>A</title><path /></g>",
    "<div><svg><title>A</title><circle /></svg></div>",
    "<shell.head><title>A</title></shell.head><p>a</p>",
  ])
  let script = case string.contains(source, "shell.") {
    True -> "<script>\nimport shell\n</script>\n"
    False -> ""
  }
  assert places(script <> source) == []
}

pub fn only_the_wrong_title_has_a_warning_test() {
  let drawing = "<svg><title>Tooltip</title></svg>"
  assert places(
      "<!-- <title> -->\n<div>" <> drawing <> "<title>A</title></div>",
    )
    == [#(2, 39)]
  assert places("<div>\n" <> drawing <> "\n<title\n  id=\"a\">A</title></div>")
    == [#(3, 1)]
}

pub fn a_string_with_a_title_has_one_warning_test() {
  assert places("<p>{\"<title>\"}</p><title>A</title>") |> list.length == 1
}
