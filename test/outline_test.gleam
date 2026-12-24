//// Tests for the outline of a component file.

import gleam/int
import gleam/list
import gleam/string
import gleamfc/language_server/outline.{type Symbol}
import gleamfc/language_server/positions.{type Position}

/// Each item on one line, with its place and its children below it.
fn outline(source: String) -> List(String) {
  outline.symbols(source) |> list.flat_map(lines(_, ""))
}

fn lines(symbol: Symbol, indent: String) -> List(String) {
  let place = at(symbol.range.start) <> "-" <> at(symbol.range.end)
  let text = string.trim_end(symbol.name <> " " <> symbol.detail)
  [
    indent <> place <> " " <> text,
    ..list.flat_map(symbol.children, lines(_, indent <> "  "))
  ]
}

fn at(at: Position) -> String {
  int.to_string(at.line) <> ":" <> int.to_string(at.character)
}

pub fn the_items_have_the_order_of_the_file_test() {
  let source =
    "<!-- <b> {#view no()} -->
{#view pill(text: String)}<b>{text}</b>{/view}
<script args=\"
  a: Int,
  b: Int,
\">
const c = 1
</script>
<p>
  {a}
</p>
<style>
p { top: 0; }
</style>"
  assert outline(source)
    == [
      "1:0-1:46 pill (text: String)",
      "6:0-6:11 c",
      "8:0-10:4 view (a: Int, b: Int)",
      "11:0-13:8 style",
      "  12:0-12:13 p",
    ]
}

pub fn a_script_shows_its_types_and_functions_test() {
  let source =
    "<script>
import a.{type B, C}

/// type No
pub type Msg {
  Sent(name: String, to: List(Int))
  @deprecated(\"a\")
  Closed(Int)
}

type Id = fn(Int) -> Int

@external(javascript, \"./a.mjs\", \"b\")
pub fn b(
  a: Int,
) -> fn(Int) -> Int

fn c() { fn(type_) { \"é } fn d() {\" } }
</script>"
  assert outline(source)
    == [
      "4:0-8:1 Msg", "  5:2-5:35 Sent", "    5:7-5:11 name", "    5:21-5:23 to",
      "  7:2-7:13 Closed", "10:0-10:24 Id",
      "13:0-15:19 b fn(a: Int) -> fn(Int) -> Int", "17:0-17:39 c fn()",
    ]
}

pub fn a_file_with_an_error_keeps_its_items_test() {
  // The brackets, the tag, and the small view have no end.
  let source =
    "<script>\nfn a(b {\ntype C { D(\nfn e() { }\n</script>\n<p><b {\n{#view f(g: Int)}<i>"
  assert outline(source)
    == [
      "1:0-1:8 a fn(b", "2:0-2:11 C", "  2:9-2:11 D", "3:0-3:10 e fn()",
      "5:0-5:7 view ()", "6:0-6:20 f (g: Int)",
    ]
  assert outline("") == []
  assert outline("<script>\nfn a") == ["0:0-1:4 view ()"]
}

pub fn a_style_shows_its_rules_test() {
  let source =
    "<style>
@import url(\"a{b\");
/* .no { } */
.é😀 { &:hover { top: 0; } } i {}
@media print {
  a,
  b { top: 0; }
}
</style>"
  assert outline(source)
    == [
      "0:0-8:8 style", "  3:0-3:28 .é😀", "    3:7-3:26 &:hover", "  3:29-3:33 i",
      "  4:0-7:1 @media print", "    5:2-6:15 a, b",
    ]
}

pub fn an_element_of_the_page_is_not_a_block_test() {
  let source =
    "<script src=\"a.mjs\"></script>\n<head>\n  <style>p { }</style>\n  <script>\nconst a = 1\n</script>\n</head>"
  assert outline(source) == ["0:0-6:7 view ()"]
}
