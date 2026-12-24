//// Tests for the rename of a class. The `|` in a text is the cursor.

import gleam/int
import gleam/list
import gleam/result
import gleam/string
import gleamfc/language_server/classes
import gleamfc/language_server/positions.{Position}
import gleamfc/text

/// The text of a file after the rename of the class at the cursor.
fn rename(text: String, new_name: String) -> Result(String, String) {
  let assert Ok(#(before, after)) = string.split_once(text, "|")
  let source = before <> after
  let at = positions.after(Position(0, 0), before)
  use #(class, _) <- result.try(
    classes.at(source, at) |> result.replace_error("no class"),
  )
  use ranges <- result.map(classes.rename(source, class, to: new_name))
  let ranges =
    list.sort(ranges, fn(a, b) { positions.compare_positions(b.start, a.start) })
  use source, range <- list.fold(ranges, source)
  let #(before, _) = positions.split_at(source, range.start)
  let #(_, after) = positions.split_at(source, range.end)
  before <> new_name <> after
}

const style =
  "\n<style>\n.card, .é .card:not(.card-title) { top: 0; .card & { left: .5em; } }\n/* .card */\n@media print { .card { top: 0; } }\n</style>"

const new_style =
  "\n<style>\n.box, .é .box:not(.card-title) { top: 0; .box & { left: .5em; } }\n/* .card */\n@media print { .box { top: 0; } }\n</style>"

pub fn a_new_name_changes_the_markup_and_the_style_test() {
  let markup =
    "<!-- class=\"card\" -->\n<p id=\"card\" class=\"é😀 card {a} card-title\" class:card={card}>card</p>\n<i class='card'>{\"card\"}</i>"
  let new_markup =
    "<!-- class=\"card\" -->\n<p id=\"card\" class=\"é😀 box {a} card-title\" class:box={card}>card</p>\n<i class='box'>{\"card\"}</i>"
  let expected = Ok(new_markup <> new_style)
  // The cursor can be at each place of the class.
  use from <- list.each([
    "card {a}", "card={", "card'>", "card, ", "card:not", "card &",
    "card { top: 0; } }\n<",
  ])
  let assert Ok(#(before, after)) = string.split_once(markup <> style, from)
  let place = string.slice(from, 0, 2) <> "|" <> text.drop_start(from, 2)
  assert #(from, rename(before <> place <> after, "box")) == #(from, expected)
}

pub fn a_rename_that_is_not_complete_changes_nothing_test() {
  use #(text, new_name, reason) <- list.each([
    #("<p class=\"ca|rd\">", "1a", "not a correct name"),
    #("<p class=\"ca|rd\">", "a b", "not a correct name"),
    #("<p class=\"ca|rd\">", "", "not a correct name"),
    #("<p class=\"ca|rd\">", "é", "already has the class \"é\""),
    #("<p class=\"ca|rd b\">", "b", "already has the class \"b\""),
    #("<p class=\"b|ox\">", "a", "no rule for \"box\""),
    #(
      "<p class={kind}>" <> string.replace(style, ", .é .c", ", .é .c|"),
      "a",
      "come from an expression",
    ),
    #(
      "<p class=\"ca|rd\"></p>\n<p class=\"{case a { True -> \"b card\" _ -> \"\" }}\">",
      "a",
      "expression on line 2",
    ),
    #("<p class=\"ca|rd\" id={\"x\"} class={\"card\"}>", "a", "line 1"),
  ])
  let assert Error(message) = case string.contains(text, "<style>") {
    True -> rename(text, new_name)
    False -> rename(text <> style, new_name)
  }
  assert #(text, message, string.contains(message, reason))
    == #(text, message, True)
}

pub fn a_global_class_keeps_its_name_test() {
  let markup = "<p class=\"a|\">"
  let assert Error(message) =
    rename(markup <> "\n<style global>\n.a { }\n</style>", "b")
  assert string.contains(message, "global class")
  let assert Error(message) =
    rename(markup <> "\n<style>\n.b :global(.a) { }\n</style>", "c")
  assert string.contains(message, "global class")
}

pub fn only_a_class_has_a_class_at_the_cursor_test() {
  use text <- list.each([
    "<p>ca|rd</p>", "<p id=\"ca|rd\">", "<ca|rd class=\"card\">",
    "<p class=\"{kind}ca|rd\">", "<p class=\"ca|rd{kind}\">",
    "<p class={ca|rd}>", "<p class=\"|\">", "{ca|rd}",
  ])
  assert #(text, rename(text <> style, "box")) == #(text, Error("no class"))
}

pub fn the_uses_of_a_class_have_their_places_test() {
  let places =
    classes.uses("<p class=\"a b\">\n<i class:a={b} class=\"b-a a\">", "a")
    |> list.map(fn(range) {
      int.to_string(range.start.line)
      <> ":"
      <> int.to_string(range.start.character)
    })
  assert places == ["0:10", "1:9", "1:26"]
}
