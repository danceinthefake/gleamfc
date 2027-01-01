import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleamfc/language_server/json_value.{type JsonValue}
import gleamfc/language_server/patterns.{type Question, Question, Trial}
import gleamfc/language_server/positions.{Position, Range}

/// The question for the place of `|` in a text with one line. `^` is a `|` of
/// the pattern.
fn question(text: String) -> Result(Question, Nil) {
  let assert Ok(#(before, after)) = string.split_once(text, "|")
  let before = string.replace(before, "^", "|")
  patterns.question(before <> after, Position(0, string.length(before)))
}

/// The text from the start of the expression.
fn expression(text: String) -> String {
  let assert Ok(Question(trial: Some(Trial(source:, ..)), ..)) = question(text)
  let assert Ok(#(_, expression)) =
    string.split_once(source, "gleamfc_value = ")
    |> result.lazy_or(fn() { string.split_once(source, "data-gleamfc={") })
    |> result.lazy_or(fn() { string.split_once(source, "{case") })
  string.trim_end(expression)
}

pub fn the_block_becomes_a_case_without_the_pattern_test() {
  use #(text, expected) <- list.each([
    #("{#case a}{:is |}b{/case}", "case a { }}"),
    #("{#case a}{:is |", "case a { }}"),
    #("{#case a}{:is x.|To(1)}b{/case}", "case a { }}"),
    #("{#if a is |}b{/if}", "case a { }}"),
    #("{#if b}c{:else if a is |}b{/if}", "case a { }} {/if}"),
    // The patterns of the other branches are not missing.
    #(
      "{#case a}{:is A}<b>{c}</b>{:is |}{:is C(_)}d{/case}",
      "case { let _ = case a { } a } { A -> \"\" C(_) -> \"\" }}",
    ),
    #(
      "{#case a, b}{:is A, B}c{:is |",
      "case { let _ = case a, b { } a }, b { A, B -> \"\" }}",
    ),
    #(
      "{#case a}{:is A ^ B ^ |}c{/case}",
      "case { let _ = case a { } a } { B -> \"\" A -> \"\" }}",
    ),
    // A branch for all values and a branch with a guard do not count.
    #("{#case a}{:is |}b{:is _}c{:is x}d{:is A if e}f{/case}", "case a { }}"),
    // The branches of another block do not count.
    #("{#case a}{:is |}{#case b}{:is B}c{/case}{/case}", "case a { }}"),
    #("{#case a}{:is |}b{/case}{#case c}{:is C}d{/case}", "case a { }}"),
    // The value has its own braces.
    #("{#case f(fn(a) { a })}{:is |}b{/case}", "case f(fn(a) { a }) { }}"),
    #("{#if f(fn(a) { a }) is |}b{/if}", "case f(fn(a) { a }) { }}"),
    // In `<p>`, the expression is the value of an attribute.
    #("<p {#if a is |}id=\"b\"{/if}>c</p>", "case a { }}></p>"),
  ])
  assert expression(text) == expected
}

pub fn a_part_of_a_pattern_gets_its_own_case_test() {
  let part = "gleamfc_part"
  let asks = " -> case gleamfc_part { } _ -> \"\" }}"
  use #(pattern, expected) <- list.each([
    #("Ok(|)", "Ok(" <> part <> ", ..)"),
    #("Ok(|", "Ok(" <> part <> ", ..)"),
    #("Ok(A(b: x.|", "Ok(A(b: " <> part <> ", ..), ..)"),
    #("[a, |]", "[a, " <> part <> ", ..]"),
    // Only the text after the cursor tells the size of a tuple.
    #("#(|, _, _)", "#(" <> part <> ", _, _)"),
    #("#(\")\", |)", "#(\")\", " <> part <> ")"),
    #("Ok(#(|, a(b, c)))", "Ok(#(" <> part <> ", _), ..)"),
  ])
  assert expression("{#case a}{:is " <> pattern <> "}b{/case}")
    == "case a { " <> expected <> asks
}

pub fn a_pattern_for_more_values_keeps_their_number_test() {
  assert expression("{#case a, b, c}{:is A, |}d{/case}")
    == "case a, b, c { A, gleamfc_part, _ -> case gleamfc_part { } _, _, _ -> \"\" }}"
  // The pattern of the second value is already there.
  assert string.contains(
    expression("{#case a, b}{:is |, B}d{/case}"),
    "gleamfc_part, _ -> case gleamfc_part { }",
  )
}

pub fn text_is_not_permitted_in_each_element_test() {
  let assert Ok(Question(trial: Some(trial), ..)) =
    question("<tr>{#case a}{:is |}b{/case}</tr>")
  assert string.trim_end(trial.source)
    == "<tr>{@let gleamfc_value = case a { }} </tr>"
  let assert Ok(Question(trial: Some(trial), ..)) =
    question("<b.view>{#case a}{:is |}b{/case}</b.view>")
  assert trial.source == "<b.view>{case a { }}</b.view>"
}

pub fn no_list_is_possible_in_some_places_test() {
  // The cursor is in a pattern, but no pattern can start there.
  list.each(["A |", "A as |", "\"a|\"", "[_, ..|]", "\"a\" <> |"], fn(pattern) {
    let assert Ok(Question(trial: None, ..)) =
      question("{#case a}{:is " <> pattern <> "}b{/case}")
  })
  // The cursor is not in a pattern.
  list.each(
    [
      "{#case |a}{:is A}b{/case}", "{#case a}{:is A}b|{/case}",
      "{#case a}{:is A}{b.|}{/case}", "{#case a}{:is A if |}b{/case}",
      "{#case a}{:is|}b{/case}", "{#if a|}b{/if}", "{#each a as |}b{/each}",
      "{:is |}", "<p>|</p>", "{#(1, |)}",
    ],
    fn(text) {
      assert question(text) == Error(Nil)
    },
  )
}

fn action(line: Int, patterns: List(String)) -> JsonValue {
  let at = "{\"line\":" <> string.inspect(line) <> ",\"character\":4}"
  let edits = {
    use pattern <- list.map(patterns)
    "{\"range\":{\"start\":"
    <> at
    <> ",\"end\":"
    <> at
    <> "},\"newText\":\"\\n  "
    <> pattern
    <> "\"}"
  }
  let assert Ok(action) =
    json_value.parse(
      "{\"title\":\"Add missing patterns\",\"edit\":{\"changes\":{\"file:///a.gleam\":["
      <> string.join(edits, ",")
      <> "]}}}",
    )
  action
}

fn items(
  text: String,
  actions: List(JsonValue),
  has_snippets: Bool,
) -> List(JsonValue) {
  let assert Ok(question) = question(text)
  let trial = Some(Trial("", Position(3, 0), Position(6, 0)))
  let assert json_value.Array(items) = {
    use module, name <- patterns.items(
      Question(..question, trial:),
      json_value.Array(actions),
      has_snippets,
    )
    [json_value.String(module <> "/" <> name)]
  }
  items
}

fn texts(items: List(JsonValue), path: List(String)) -> List(String) {
  list.filter_map(items, json_value.get_string(_, path))
}

pub fn the_innermost_case_gives_the_items_test() {
  let text = "{#case a}{:is |}b{/case}"
  let all = action(4, ["A -> todo", "B -> todo", ""])
  let missing = action(5, ["B -> todo"])
  let outer = action(9, ["X -> todo"])
  let labels = fn(actions) { items(text, actions, False) |> texts(["label"]) }
  assert labels([outer, missing, all]) == ["B"]
  // The other branches have all patterns.
  assert labels([outer, all]) == ["A", "B"]
  assert labels([outer]) == []
  // `String` has no list of patterns.
  assert labels([action(4, ["_ -> todo"])]) == []
  assert labels([]) == []
}

pub fn an_item_replaces_the_name_at_the_cursor_test() {
  let all = action(4, ["x.To_do(_, a:, b: _) -> todo", "None -> todo"])
  let found = items("{#case a}{:is x.T|o}b{/case}", [all], True)
  assert texts(found, ["textEdit", "newText"])
    == ["x.To_do(${1:_}, a:, b: ${2:_})", "None"]
  assert texts(found, ["filterText"]) == ["x.To_do(_, a:, b: _)", "x.None"]
  let assert [first, second] = found
  let assert Ok(range) = json_value.get(first, ["textEdit", "range"])
  assert positions.range_from_json(range)
    == Ok(Range(Position(0, 14), Position(0, 18)))
  let edits = fn(item) { json_value.get(item, ["additionalTextEdits"]) }
  assert edits(first) == Ok(json_value.Array([json_value.String("x/To_do")]))
  assert edits(second) == Ok(json_value.Array([]))
  // The arguments are already there, and a name can omit its module.
  let found = items("{#case a}{:is T|o(1)}b{/case}", [all], True)
  assert texts(found, ["textEdit", "newText"]) == ["x.To_do", "None"]
  assert texts(found, ["filterText"]) == ["To_do", "None"]
}
