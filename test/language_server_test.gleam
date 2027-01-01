//// Tests of the language server core. A test plays the editor and
//// `gleam lsp`.

import gleam/int
import gleam/list
import gleam/result
import gleam/string
import gleamfc/compiler
import gleamfc/language_server.{type Action, ToEditor, ToGleam, WriteModule}
import gleamfc/language_server/actions
import gleamfc/language_server/case_to_if
import gleamfc/language_server/json_value.{type JsonValue}
import gleamfc/language_server/new_view
import gleamfc/language_server/positions.{Position, Range}

const file = "file:///p/src/ui/a.gleamfc"

const module = "file:///p/src/ui/a.gleam"

fn json(text: String) -> JsonValue {
  let assert Ok(value) = json_value.parse(text)
  value
}

fn server() -> language_server.State {
  let read = fn(path) {
    case path {
      "/p/src/ui/a.gleam" -> Ok("")
      "/p/src/ui/b.gleamfc" -> Ok("<p>{b}</p>")
      "/p/src/ui/b.gleam" -> {
        let assert Ok(output) = compiler.compile("<p>{b}</p>", "b", "b")
        Ok(output.module)
      }
      _ -> Error(Nil)
    }
  }
  // The formatter of the test only changes `import  a` to `import a`.
  let format = fn(code) {
    case string.contains(code, "error") {
      True -> Error("error")
      False -> Ok(string.trim(string.replace(code, "  ", " ")) <> "\n")
    }
  }
  language_server.new(read:, files: fn(_) { [] }, format:)
}

fn open(text: String) -> #(language_server.State, List(Action)) {
  open_file(file, text)
}

fn open_file(
  file: String,
  text: String,
) -> #(language_server.State, List(Action)) {
  let document =
    json_value.Object([
      #("uri", json_value.String(file)),
      #("text", json_value.String(text)),
    ])
  language_server.from_editor(
    server(),
    json("{\"method\":\"textDocument/didOpen\"}")
      |> with_params([#("textDocument", document)]),
  )
}

fn with_params(
  message: JsonValue,
  params: List(#(String, JsonValue)),
) -> JsonValue {
  let assert json_value.Object(fields) = message
  json_value.Object([#("params", json_value.Object(params)), ..fields])
}

fn position(line: Int, character: Int) -> String {
  "{\"line\":"
  <> int.to_string(line)
  <> ",\"character\":"
  <> int.to_string(character)
  <> "}"
}

/// A diagnostic of `gleam lsp` for the first place of `text` in the module.
fn gleam_reports(
  state: language_server.State,
  uri: String,
  in module: String,
  at text: String,
) -> List(Action) {
  let assert Ok(#(before, _)) = string.split_once(module, text)
  let lines = string.split(before, "\n")
  let assert Ok(last) = list.last(lines)
  let line = list.length(lines) - 1
  let from = string.length(last)
  language_server.from_gleam(
    state,
    json(
      "{\"method\":\"textDocument/publishDiagnostics\",\"params\":{\"uri\":\""
      <> uri
      <> "\",\"diagnostics\":[{\"message\":\"no\",\"range\":{\"start\":"
      <> position(line, from)
      <> ",\"end\":"
      <> position(line, from + string.length(text))
      <> "}}]}}",
    ),
  ).1
}

/// The range of the first diagnostic in the actions, as text.
fn first_range(actions: List(Action)) -> String {
  let assert [ToEditor(message)] = actions
  let assert Ok(json_value.Array([item, ..])) =
    json_value.get(message, ["params", "diagnostics"])
  let number = fn(path) {
    let assert Ok(number) = json_value.get_int(item, ["range", ..path])
    int.to_string(number)
  }
  number(["start", "line"])
  <> ":"
  <> number(["start", "character"])
  <> "-"
  <> number(["end", "line"])
  <> ":"
  <> number(["end", "character"])
}

pub fn json_value_keeps_each_type_test() {
  let text = "{\"a\":[1,1.5,\"b\",true,null,{}]}"
  assert json_value.to_string(json(text)) == text
  assert json_value.parse("{") == Error(Nil)
}

pub fn an_open_component_gives_its_module_to_gleam_test() {
  let assert #(state, [ToGleam(message)]) = open("<p>{name}</p>")
  assert json_value.get_string(message, ["params", "textDocument", "uri"])
    == Ok(module)
  let assert Ok(text) =
    json_value.get_string(message, ["params", "textDocument", "text"])
  assert string.contains(text, "gleamfc_element.text(name)")
  assert first_range(gleam_reports(state, module, in: text, at: "name"))
    == "0:4-0:8"
  // The error of Gleam starts in generated code.
  assert first_range(gleam_reports(
      state,
      module,
      in: text,
      at: "gleamfc_element.text(name)",
    ))
    == "0:4-0:8"
}

pub fn a_new_component_writes_its_module_test() {
  let assert #(_, [WriteModule(path:, ..), ToGleam(_)]) =
    open_file("file:///p/src/my%20ui/new.gleamfc", "<p />")
  assert path == "/p/src/my ui/new.gleam"
}

pub fn a_gleamfc_error_keeps_the_module_test() {
  let #(state, actions) = open("<p>{name}\n  <b></p>")
  assert first_range(actions) == "1:5-1:6"
  // A request in Gleam code has the answer null. A tag still has its text.
  assert hover(state, 0, 5) == Ok(json_value.Null)
  let assert Ok(json_value.Object(_)) = hover(state, 0, 1)
}

pub fn all_gleamfc_errors_have_diagnostics_test() {
  let #(_, actions) = open("<p className=\"a\">\n  <b>{}</b></p>")
  let assert [ToEditor(message)] = actions
  let assert Ok(json_value.Array([_, second])) =
    json_value.get(message, ["params", "diagnostics"])
  assert json_value.get_int(second, ["range", "start", "line"]) == Ok(1)
}

/// The answer of gleamfc, without a question to Gleam.
fn hover(state, line: Int, character: Int) {
  let request =
    "{\"id\":7,\"method\":\"textDocument/hover\",\"params\":{\"textDocument\":{\"uri\":\""
    <> file
    <> "\"},\"position\":"
    <> position(line, character)
    <> "}}"
  let assert #(_, [ToEditor(answer)]) =
    language_server.from_editor(state, json(request))
  json_value.get(answer, ["result"])
}

pub fn a_component_that_is_not_open_has_diagnostics_test() {
  let assert Ok(output) = compiler.compile("<p>{b}</p>", "b", "b")
  let actions =
    gleam_reports(
      server(),
      "file:///p/src/ui/b.gleam",
      in: output.module,
      at: "b)",
    )
  assert first_range(actions) == "0:4-0:5"
  // A module that gleamfc did not generate is not for this server.
  assert gleam_reports(server(), "file:///p/src/main.gleam", in: "a", at: "a")
    == []
}

fn positions_of(source: String) -> positions.Positions {
  let assert Ok(output) = compiler.compile(source, "a", "a")
  positions.new(source:, generated: output.module, output:)
}

pub fn positions_go_in_both_directions_test() {
  let positions =
    positions_of(
      "<script>\nimport gleam/int\n\nfn a() { 1 }\n</script>\n<p title=\"é😀{b}\">{ c }</p>",
    )
  let same = fn(line, character) {
    let assert Ok(generated) =
      positions.generated(positions, Position(line, character))
    assert positions.source(positions, generated)
      == Ok(Position(line, character))
  }
  same(1, 7)
  // An empty line of the script, for a new line of code.
  same(2, 0)
  same(3, 12)
  // `é` is one unit of UTF-16 and the emoji is two.
  same(5, 14)
  same(5, 15)
  same(5, 20)
  assert positions.generated(positions, Position(5, 4)) == Error(Nil)
  assert positions.script_start(positions) == Ok(Position(1, 0))
}

pub fn a_range_of_generated_code_has_no_source_test() {
  let positions = positions_of("<p>a</p>")
  let range = Range(Position(0, 0), Position(0, 4))
  assert positions.source_range(positions, range) == Error(Nil)
}

fn change(
  state: language_server.State,
  method: String,
  file: String,
  text: String,
) -> #(language_server.State, List(Action)) {
  let document =
    json_value.Object([
      #("uri", json_value.String(file)),
      #("text", json_value.String(text)),
    ])
  let changes =
    json_value.Array([json_value.Object([#("text", json_value.String(text))])])
  language_server.from_editor(
    state,
    json("{\"method\":\"textDocument/" <> method <> "\"}")
      |> with_params([#("textDocument", document), #("contentChanges", changes)]),
  )
}

/// If the arguments of an open component change, the files that call it get
/// new modules too.
/// The last text of the module that each action list sends for a caller.
fn caller_text(actions: List(Action)) -> Result(String, Nil) {
  list.filter_map(actions, fn(action) {
    case action {
      ToGleam(message) -> {
        let text = json_value.to_string(message)
        case string.contains(text, ".view(") {
          True -> Ok(text)
          False -> Error(Nil)
        }
      }
      _ -> Error(Nil)
    }
  })
  |> list.last
}

pub fn a_caller_is_correct_after_an_error_in_its_component_test() {
  let box = "file:///p/src/ui/box.gleamfc"
  let args = "<script args='size: Int = 1'>\n</script>\n"
  let call = "<script>\nimport ui/box as crate\n</script>\n<crate.view />"
  let #(state, _) = open_file(box, args <> "{size}")
  let #(state, actions) = change(state, "didOpen", file, call)
  let assert Ok(text) = caller_text(actions)
  assert string.contains(text, "size: crate.default_size()")
  // The person writes the arguments again, and changes the caller too.
  let #(state, _) = change(state, "didChange", box, "<script args='size:")
  let #(state, actions) = change(state, "didChange", file, call <> " ")
  let assert Ok(text) = caller_text(actions)
  assert !string.contains(text, "size: crate.default_size()")
  let #(state, actions) = change(state, "didChange", box, args <> "{size}")
  let assert Ok(text) = caller_text(actions)
  assert string.contains(text, "size: crate.default_size()")
  // The next error does not change the module of the caller.
  let #(state, _) = change(state, "didChange", box, args <> "{size")
  let #(_, actions) = change(state, "didChange", box, args <> "{size}")
  assert caller_text(actions) == Error(Nil)
}

pub fn a_caller_is_correct_after_its_component_closes_test() {
  // The file on the disk has no arguments.
  let component = "file:///p/src/ui/b.gleamfc"
  let args = "<script args='size: Int = 1'>\n</script>\n"
  let call = "<script>\nimport ui/b\n</script>\n<b.view />"
  let #(state, _) = open_file(component, args <> "{size}")
  let #(state, actions) = change(state, "didOpen", file, call)
  let assert Ok(text) = caller_text(actions)
  assert string.contains(text, "default_size()")
  let #(_, actions) = change(state, "didClose", component, "")
  let assert Ok(text) = caller_text(actions)
  assert !string.contains(text, "default_size()")
}

pub fn an_error_at_the_end_of_a_line_has_its_place_in_the_line_test() {
  assert first_range(open("<p>é</p>\n<b>\n").1) == "2:0-2:0"
  assert first_range(open("<script component=\"a-b\"></script>").1)
    == "0:24-0:25"
}

pub fn a_change_of_the_arguments_compiles_the_callers_test() {
  let box = "file:///p/src/ui/box.gleamfc"
  let sent = fn(actions) {
    use action <- list.filter_map(actions)
    case action {
      ToGleam(message) -> {
        let text = json_value.to_string(message)
        case string.contains(text, "box.view(") {
          True -> Ok(string.contains(text, "size: box.default_size()"))
          False -> Error(Nil)
        }
      }
      _ -> Error(Nil)
    }
  }
  let state = server()
  let #(state, _) =
    change(state, "didOpen", box, "<script args=\"size: Int\"></script>")
  let #(state, actions) =
    change(state, "didOpen", file, "<script>import ui/box</script><box.view />")
  assert sent(actions) == [False]
  let #(state, actions) =
    change(state, "didChange", box, "<script args=\"size: Int = 1\"></script>")
  assert sent(actions) == [True]
  // The arguments did not change.
  let #(_, actions) =
    change(state, "didChange", box, "<script args=\"size: Int = 1\"></script>a")
  assert sent(actions) == []
}

// FORMATTING ------------------------------------------------------------------

/// The edits for a file, as JSON.
fn format(text: String) -> String {
  let #(state, _) = open(text)
  let document = json_value.Object([#("uri", json_value.String(file))])
  let request =
    json("{\"id\":7,\"method\":\"textDocument/formatting\"}")
    |> with_params([#("textDocument", document)])
  let assert #(_, [ToEditor(answer)]) =
    language_server.from_editor(state, request)
  let assert Ok(result) = json_value.get(answer, ["result"])
  json_value.to_string(result)
}

fn edit(start: String, end: String, text: String) -> String {
  "[{\"range\":{\"start\":"
  <> start
  <> ",\"end\":"
  <> end
  <> "},\"newText\":\""
  <> text
  <> "\"}]"
}

pub fn formatting_changes_only_the_lines_that_are_different_test() {
  assert format(
      "<b />\n<script>\nimport a\nimport  b\nimport c\n</script>\n<i />",
    )
    == edit(position(3, 0), position(4, 0), "import b\\n")
}

pub fn formatting_works_on_one_line_test() {
  assert format("<b>😀</b><script>import  a</script>")
    == edit(
      position(0, 0),
      position(0, 35),
      "<b>😀</b><script>\\nimport a\\n</script>",
    )
}

pub fn formatting_of_a_correct_file_changes_nothing_test() {
  assert format("<script>\nimport a\n</script>\n<b />") == "[]"
  assert format("<b />") == "[]"
}

pub fn formatting_of_a_file_with_an_error_gives_null_test() {
  assert format("<script>\nerror\n</script>\n<b />") == "null"
  assert format("<script>\nimport  a\n</script>\n<b>") == "null"
}

// RENAME ----------------------------------------------------------------------

/// The range of the text between two `|` in `marked`, a part of `text`.
fn range(text: String, marked: String) -> #(String, String) {
  let assert [first, name, last] = string.split(marked, "|")
  let assert Ok(#(before, _)) = string.split_once(text, first <> name <> last)
  let lines = string.split(before <> first, "\n")
  let assert Ok(start) = list.last(lines)
  let line = list.length(lines) - 1
  let from = string.length(start)
  #(position(line, from), position(line, from + string.length(name)))
}

/// Asks for a new name at the start of a marked name.
fn rename(
  state: language_server.State,
  source: String,
  marked: String,
) -> #(language_server.State, List(Action)) {
  language_server.from_editor(
    state,
    json("{\"id\":7,\"method\":\"textDocument/rename\"}")
      |> with_params([
        #("textDocument", json("{\"uri\":\"" <> file <> "\"}")),
        #("position", json(range(source, marked).0)),
        #("newName", json_value.String("fresh")),
      ]),
  )
}

/// The position and the new name of a question to Gleam.
fn question(message: JsonValue) -> #(positions.Position, String) {
  let assert Ok(at) = json_value.get(message, ["params", "position"])
  let assert Ok(at) = positions.from_json(at)
  let assert Ok(name) = json_value.get_string(message, ["params", "newName"])
  #(at, name)
}

fn start_of(text: String, marked: String) -> positions.Position {
  let assert Ok(at) = positions.from_json(json(range(text, marked).0))
  at
}

/// Gives the answer of Gleam to a question: new names for marked names.
fn gleam_renames(
  state: language_server.State,
  question: JsonValue,
  module_text: String,
  marked: List(String),
) -> #(language_server.State, List(Action)) {
  let assert Ok(id) = json_value.get(question, ["id"])
  let edits =
    list.map(marked, fn(marked) { edit_of(module_text, marked) })
    |> string.join(",")
  let result = "{\"changes\":{\"" <> module <> "\":[" <> edits <> "]}}"
  language_server.from_gleam(
    state,
    json_value.Object([#("id", id), #("result", json(result))]),
  )
}

fn edit_of(text: String, marked: String) -> String {
  let #(start, end) = range(text, marked)
  "{\"range\":{\"start\":"
  <> start
  <> ",\"end\":"
  <> end
  <> "},\"newText\":\"fresh\"}"
}

fn module_text(actions: List(Action)) -> String {
  let assert [ToGleam(message), ..] = actions
  let assert Ok(text) =
    json_value.get_string(message, ["params", "textDocument", "text"])
  text
}

/// The answer that changes marked names of the component file.
fn renamed(source: String, marked: List(String)) -> List(Action) {
  let edits = list.map(marked, edit_of(source, _)) |> string.join(",")
  [
    ToEditor(json(
      "{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"changes\":{\""
      <> file
      <> "\":["
      <> edits
      <> "]}}}",
    )),
  ]
  |> same
}

/// The actions with the fields of each message in the order of their names.
fn same(actions: List(Action)) -> List(Action) {
  use action <- list.map(actions)
  case action {
    ToEditor(message) -> ToEditor(sorted(message))
    _ -> action
  }
}

fn sorted(value: JsonValue) -> JsonValue {
  case value {
    json_value.Object(fields) ->
      list.map(fields, fn(field) { #(field.0, sorted(field.1)) })
      |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
      |> json_value.Object
    json_value.Array(items) -> json_value.Array(list.map(items, sorted))
    _ -> value
  }
}

fn error_of(actions: List(Action)) -> String {
  let assert [ToEditor(message)] = actions
  let assert Ok(text) = json_value.get_string(message, ["error", "message"])
  text
}

pub fn a_rename_of_an_argument_has_its_label_and_its_default_test() {
  let source = "<script args='title: String = \"a\"'></script><p>{title}</p>"
  let #(state, actions) = open(source)
  let text = module_text(actions)
  let #(state, actions) = rename(state, source, "<p>{|title|}")
  let assert [ToGleam(first)] = actions
  assert question(first).1 == "fresh"

  let #(state, actions) =
    gleam_renames(state, first, text, ["title |title|:", "text(|title|)"])
  let assert [ToGleam(second)] = actions
  assert question(second)
    == #(start_of(text, "fn |default_title|("), "default_fresh")

  let #(state, actions) =
    gleam_renames(state, second, text, ["fn |default_title|("])
  let assert [ToGleam(third)] = actions
  assert question(third) == #(start_of(text, "view(|title| "), "fresh")

  let #(state, actions) = gleam_renames(state, third, text, ["view(|title| "])
  assert same(actions) == renamed(source, ["'|title|:", "<p>{|title|}"])
  // The search is complete.
  assert same(rename(state, "<p>x</p>", "<|p|>").1)
    == same([ToEditor(json("{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":null}"))])
}

pub fn a_rename_of_a_view_changes_its_closing_tags_test() {
  let source =
    "<.pill><!-- </.pill> -->a</.pill>{#view pill(children: List(Element(Int)))}<b>{@render children}</b>{/view}"
  let #(state, actions) = open(source)
  let text = module_text(actions)
  let #(state, actions) = rename(state, source, "a</.|pill|>")
  let assert [ToGleam(message)] = actions
  let #(_, actions) =
    gleam_renames(state, message, text, ["fn |pill|(", "|pill|(children: ["])
  assert same(actions)
    == renamed(source, ["view |pill|(", "<.|pill|><!", "a</.|pill|>"])
}

pub fn a_name_that_generated_code_needs_has_no_rename_test() {
  let source = "<p>{a}</p>"
  let #(state, actions) = open(source)
  let text = module_text(actions)
  let #(state, actions) = rename(state, source, "{|a|}")
  let assert [ToGleam(message)] = actions
  let #(_, actions) = gleam_renames(state, message, text, ["fn |view|("])
  assert string.contains(error_of(actions), "for src/ui/a.gleamfc needs it")
}

pub fn a_file_with_an_error_has_no_rename_test() {
  let source = "<p>{a}</div>"
  let #(state, _) = open(source)
  assert error_of(rename(state, source, "{|a|}").1)
    == "Correct the error in this file first."
}

pub fn a_syntax_error_stops_a_rename_test() {
  let source = "<p>{a}</p>"
  let #(state, _) = open(source)
  let publish = fn(state, items) {
    language_server.from_gleam(
      state,
      json(
        "{\"method\":\"textDocument/publishDiagnostics\",\"params\":{\"uri\":\"file:///p/src/ui/c.gleam\",\"diagnostics\":["
        <> items
        <> "]}}",
      ),
    ).0
  }
  let error =
    "{\"message\":\"Syntax error\\n\\nno\",\"range\":{\"start\":"
    <> position(0, 0)
    <> ",\"end\":"
    <> position(0, 1)
    <> "}}"
  let state = publish(state, error)
  let #(state, actions) = rename(state, source, "{|a|}")
  let assert [ToGleam(message)] = actions
  let #(state, actions) = gleam_renames(state, message, "a", [])
  assert error_of(actions)
    == "Correct the syntax error in c.gleam before you rename."
  // The error is gone.
  let state = publish(state, "")
  let #(state, actions) = rename(state, source, "{|a|}")
  let assert [ToGleam(message)] = actions
  let #(_, actions) = gleam_renames(state, message, "a", [])
  let assert [ToEditor(answer)] = actions
  assert json_value.get(answer, ["error"]) == Error(Nil)
}

pub fn a_change_stops_a_rename_test() {
  let source = "<p>{a}</p>"
  let #(state, actions) = open(source)
  let text = module_text(actions)
  let #(state, actions) = rename(state, source, "{|a|}")
  let assert [ToGleam(message)] = actions
  let #(state, actions) = change(state, "didChange", file, "<p>{b}</p>")
  let assert [stopped, ..] = actions
  assert string.contains(error_of([stopped]), "A file changed.")
  assert gleam_renames(state, message, text, ["(|a|)"]).1 == []
}

/// Gives a definition as the answer of Gleam.
fn gleam_finds(
  state: language_server.State,
  question: JsonValue,
  text: String,
  marked: String,
) -> #(language_server.State, List(Action)) {
  let assert Ok(id) = json_value.get(question, ["id"])
  let #(start, end) = range(text, marked)
  let result =
    "{\"uri\":\""
    <> module
    <> "\",\"range\":{\"start\":"
    <> start
    <> ",\"end\":"
    <> end
    <> "}}"
  language_server.from_gleam(
    state,
    json_value.Object([#("id", id), #("result", json(result))]),
  )
}

fn method_of(message: JsonValue) -> String {
  let assert Ok(method) = json_value.get_string(message, ["method"])
  method
}

const guards =
  "<script>
type Clock {
  Clock(end: Int)
}

fn a(clock: Clock) {
  let end = 1
  case 1 {
    _ if clock.end == 2 -> clock.end
    _ if end == 3 -> end
    _ -> 0
  }
}
</script><p>{a}</p>"

pub fn a_rename_finds_a_variable_in_a_guard_test() {
  let #(state, actions) = open(guards)
  let text = module_text(actions)
  let #(state, actions) = rename(state, guards, "let |end| = 1")
  let assert [ToGleam(first)] = actions
  let #(state, actions) =
    gleam_renames(state, first, text, ["let |end| = 1", "3 -> |end|"])
  let assert [ToGleam(second)] = actions
  assert method_of(second) == "textDocument/definition"
  let #(_, actions) = gleam_finds(state, second, text, "let |end| = 1")
  assert same(actions)
    == renamed(guards, ["let |end| = 1", "3 -> |end|", "if |end| == 3"])
}

pub fn a_rename_finds_a_field_in_a_guard_test() {
  let #(state, actions) = open(guards)
  let text = module_text(actions)
  let #(state, actions) = rename(state, guards, "Clock(|end|: Int)")
  let assert [ToGleam(first)] = actions
  let #(state, actions) =
    gleam_renames(state, first, text, ["Clock(|end|: Int)", "2 -> clock.|end|"])
  let assert [ToGleam(second)] = actions
  assert method_of(second) == "textDocument/typeDefinition"
  let #(_, actions) = gleam_finds(state, second, text, "|type Clock| {")
  assert same(actions)
    == renamed(guards, [
      "Clock(|end|: Int)",
      "2 -> clock.|end|",
      "if clock.|end| == 2",
    ])
}

pub fn a_rename_can_start_at_a_field_in_a_guard_test() {
  let #(state, actions) = open(guards)
  let text = module_text(actions)
  let #(state, actions) = rename(state, guards, "if clock.|end| == 2")
  let assert [ToGleam(first)] = actions
  let #(state, actions) =
    language_server.from_gleam(
      state,
      json("{\"result\":null}")
        |> json_value.set(
          "id",
          json_value.get(first, ["id"]) |> result.unwrap(json_value.Null),
        ),
    )
  let assert [ToGleam(second)] = actions
  assert method_of(second) == "textDocument/typeDefinition"
  let #(_, actions) = gleam_finds(state, second, text, "|type Clock| {")
  let assert [ToGleam(third)] = actions
  assert question(third) == #(start_of(text, "Clock(|end|: Int)"), "fresh")
}

pub fn a_rename_of_a_module_changes_the_name_before_a_type_test() {
  let source =
    "<script>\nimport app/shape\n\nfn a(b: shape.Box) { shape.new(b) }\n</script><p>{a}</p>"
  let #(state, actions) = open(source)
  let text = module_text(actions)
  let #(state, actions) = rename(state, source, "b: |shape|.Box")
  let assert [ToGleam(first)] = actions
  // Gleam knows the correct module only at the import.
  assert question(first).0 == start_of(text, "app/|shape|")
  let #(_, actions) = gleam_renames(state, first, text, ["|shape|.new"])
  assert same(actions) == renamed(source, ["|shape|.new", "b: |shape|.Box"])

  let #(state, actions) = rename(state, source, "|shape|.new")
  let assert [ToGleam(first)] = actions
  let #(_, actions) =
    gleam_renames(state, first, text, ["app/|shape|", "|shape|.new"])
  assert same(actions)
    == renamed(source, ["app/|shape|", "|shape|.new", "b: |shape|.Box"])
}

pub fn a_rename_of_an_imported_alias_changes_its_uses_test() {
  let source =
    "<script>\nimport app/shape.{type Box, round}\n\nfn a(b: Box(Int)) -> List(Box(Int)) { [b, other.Box] }\n</script><p>{a}</p>"
  let #(state, actions) = open(source)
  let text = module_text(actions)
  let #(state, actions) = rename(state, source, "type |Box|, round")
  let assert [ToGleam(first)] = actions
  // Gleam gives only the import.
  let #(_, actions) = gleam_renames(state, first, text, ["type |Box|, round"])
  assert same(actions)
    == renamed(source, ["type |Box|, round", "b: |Box|(Int)", "List(|Box|(Int"])

  // `Box` can be the type or the constructor here, so nothing is certain.
  let source = string.replace(source, "round}", "Box}")
  let #(state, actions) = open(source)
  let text = module_text(actions)
  let #(state, actions) = rename(state, source, "type |Box|, Box")
  let assert [ToGleam(first)] = actions
  let #(_, actions) = gleam_renames(state, first, text, ["type |Box|, Box"])
  assert same(actions) == renamed(source, ["type |Box|, Box"])
}

pub fn a_keyword_and_a_directory_have_no_rename_test() {
  let source = "<script>\nimport app/shape\n</script><p>{shape.a}</p>"
  let #(state, _) = open(source)
  let none =
    same([ToEditor(json("{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":null}"))])
  assert same(rename(state, source, "|import| app").1) == none
  assert same(rename(state, source, "import |app|/").1) == none
}

// CODE ACTIONS ----------------------------------------------------------------

/// Asks for the actions at the start of a marked text. Gleam answers with one
/// action. The result has the new text of the file, or an error if the editor
/// gets no action.
fn after_action(
  source: String,
  marked: String,
  edit: fn(String) -> #(String, String),
) -> Result(String, Nil) {
  let #(state, actions) = open(source)
  let text = module_text(actions)
  let #(at, _) = range(source, marked)
  let #(state, actions) =
    language_server.from_editor(
      state,
      json(
        "{\"id\":8,\"method\":\"textDocument/codeAction\",\"params\":{\"textDocument\":{\"uri\":\""
        <> file
        <> "\"},\"range\":{\"start\":"
        <> at
        <> ",\"end\":"
        <> at
        <> "},\"context\":{\"diagnostics\":[]}}}",
      ),
    )
  let assert [ToGleam(message)] = actions
  assert json_value.get_string(message, ["params", "textDocument", "uri"])
    == Ok(module)
  let #(place, new_text) = edit(text)
  let #(start, end) = range(text, place)
  let new_text = json_value.to_string(json_value.String(new_text))
  let answer =
    "{\"id\":8,\"result\":[{\"title\":\"a\",\"edit\":{\"changes\":{\""
    <> module
    <> "\":[{\"range\":{\"start\":"
    <> start
    <> ",\"end\":"
    <> end
    <> "},\"newText\":"
    <> new_text
    <> "}]}}}]}"
  let #(_, actions) = language_server.from_gleam(state, json(answer))
  let assert [ToEditor(message)] = actions
  let assert Ok(json_value.Array(actions)) = json_value.get(message, ["result"])
  use action <- result.map(list.first(actions))
  let assert Ok(json_value.Array(edits)) =
    json_value.get(action, ["edit", "changes", file])
  use source, edit <- list.fold_right(edits, source)
  let assert Ok(range) = json_value.get(edit, ["range"])
  let assert Ok(range) = positions.range_from_json(range)
  let assert Ok(new_text) = json_value.get_string(edit, ["newText"])
  let #(before, _) = positions.split_at(source, range.start)
  let #(_, after) = positions.split_at(source, range.end)
  before <> new_text <> after
}

pub fn an_action_can_add_text_before_a_space_test() {
  let next = fn(_) { #("size(xs)|| -", " |> next") }
  assert after_action("{@let a = size(xs) - 1}<p>{a}</p>", "= |size|", next)
    == Ok("{@let a = size(xs) |> next - 1}<p>{a}</p>")
  assert after_action("<p title={size(xs) <> b}>a</p>", "{|size|", fn(_) {
      #("size(xs)|| <>", " |> next")
    })
    == Ok("<p title={size(xs) |> next <> b}>a</p>")
  // This space is only in generated code.
  let place = fn(_) { #("pub fn|| view", " |> next") }
  assert after_action("<p>{size(xs)}</p>", "{|size|", place) == Error(Nil)
}

/// Asks for the actions of `<p>{|a|}</p>`. Gleam answers with one action.
fn action_titles(
  state: language_server.State,
  source: String,
) -> #(language_server.State, List(String)) {
  let #(start, end) = range(source, "{|a|}")
  let range = "{\"start\":" <> start <> ",\"end\":" <> end <> "}"
  let request =
    json("{\"id\":8,\"method\":\"textDocument/codeAction\"}")
    |> with_params([
      #("textDocument", json("{\"uri\":\"" <> file <> "\"}")),
      #("range", json(range)),
      #("context", json("{\"diagnostics\":[],\"only\":[\"quickfix\"]}")),
    ])
  let #(state, _) = language_server.from_editor(state, request)
  let assert Ok(output) = compiler.compile(source, "a", "a")
  let result =
    "[{\"title\":\"b\",\"edit\":{\"changes\":{\""
    <> module
    <> "\":["
    <> edit_of(output.module, "(|a|)")
    <> "]}}}]"
  let #(state, actions) =
    language_server.from_gleam(
      state,
      json("{\"id\":8,\"result\":" <> result <> "}"),
    )
  let assert [ToEditor(message)] = actions
  let assert Ok(json_value.Array(items)) = json_value.get(message, ["result"])
  #(state, list.filter_map(items, json_value.get_string(_, ["title"])))
}

pub fn an_action_for_an_earlier_text_is_not_offered_test() {
  let source = "<p>{a}</p>"
  let publish = fn(state, module, title) {
    let items = case title {
      "" -> "[]"
      _ ->
        "[{\"message\":\""
        <> title
        <> "\",\"range\":{\"start\":"
        <> position(0, 0)
        <> ",\"end\":"
        <> position(0, 1)
        <> "}}]"
    }
    language_server.from_gleam(
      state,
      json("{\"method\":\"textDocument/publishDiagnostics\"}")
        |> with_params([
          #("uri", json_value.String(module)),
          #("diagnostics", json(items)),
        ]),
    ).0
  }
  let #(state, _) = open(source)
  let #(state, titles) = action_titles(state, source)
  assert titles == ["b"]
  use #(place, title) <- list.each([
    #("file:///p/src/ui/c.gleam", "Syntax error"),
    #(module, "Imported module with errors"),
  ])
  // Gleam compiled this text before the error.
  let state = publish(state, place, title)
  let #(state, titles) = action_titles(state, source)
  assert titles == ["b"]
  // It did not compile this one.
  let changed = "<b>1</b>" <> source
  let #(state, _) = change(state, "didChange", file, changed)
  let #(state, titles) = action_titles(state, changed)
  assert titles == []
  let state = publish(state, place, "")
  assert action_titles(state, changed).1 == ["b"]
}

pub fn an_import_with_an_error_stops_a_rename_test() {
  let #(state, _) = open("<p>{a}</p>")
  let #(state, _) =
    language_server.from_gleam(
      state,
      json("{\"method\":\"textDocument/publishDiagnostics\"}")
        |> with_params([
          #("uri", json_value.String(module)),
          #(
            "diagnostics",
            json("[{\"message\":\"Imported module with errors\"}]"),
          ),
        ]),
    )
  let #(state, actions) = rename(state, "<p>{a}</p>", "{|a|}")
  let assert [ToGleam(message)] = actions
  let #(_, actions) = gleam_renames(state, message, "a", [])
  assert string.starts_with(
    error_of(actions),
    "Gleam cannot read the new text of a.gleamfc.",
  )
}

/// Before a change of a second file, a question shows that Gleam compiled the
/// first one.
pub fn a_change_of_a_second_file_asks_about_the_first_one_test() {
  let other = "file:///p/src/ui/d.gleamfc"
  let #(state, _) = open("<p>a</p>")
  let #(state, _) = change(state, "didOpen", other, "<p>d</p>")
  let questions = fn(actions) {
    use action <- list.filter_map(actions)
    case action {
      ToGleam(message) ->
        case json_value.get_string(message, ["method"]) {
          Ok("textDocument/hover") -> Ok(message)
          _ -> Error(Nil)
        }
      _ -> Error(Nil)
    }
  }
  let #(state, actions) = change(state, "didChange", file, "<p>b</p>")
  assert questions(actions) == []
  let #(state, actions) = change(state, "didChange", file, "<p>c</p>")
  assert questions(actions) == []
  let #(state, actions) = change(state, "didChange", other, "<p>e</p>")
  let assert [question] = questions(actions)
  let assert Ok(id) = json_value.get(question, ["id"])
  // The editor does not see the answer.
  let answer = json_value.set(json("{\"result\":null}"), "id", id)
  let #(state, actions) = language_server.from_gleam(state, answer)
  assert actions == []
  let #(_, actions) = change(state, "didChange", other, "<p>f</p>")
  assert questions(actions) == []
}

pub fn a_new_import_goes_to_the_script_test() {
  let import_int = fn(_) { #("||import lustre", "import gleam/int\n") }
  let markup = "<p>{int.to_string(1)}</p>"
  assert after_action(markup, "{|int|.", import_int)
    == Ok("<script>\nimport gleam/int\n</script>\n\n" <> markup)
  assert after_action(
      "<script args=\"a: Int\"></script>" <> markup,
      "{|int|.",
      import_int,
    )
    == Ok("<script args=\"a: Int\">\nimport gleam/int\n</script>" <> markup)
  assert after_action(
      "<script>\nimport gleam/list\n</script>" <> markup,
      "{|int|.",
      import_int,
    )
    == Ok("<script>\nimport gleam/int\nimport gleam/list\n</script>" <> markup)
}

pub fn a_new_function_goes_to_the_end_of_the_script_test() {
  let source = "<script>\nconst a = 1\n</script><p>{help(a)}</p>"
  let function = "\n\nfn help(a: Int) -> String {\n  todo\n}"
  assert after_action(source, "{|help|(", fn(_) { #("||pub fn view", function) })
    == Ok("<script>\nconst a = 1" <> function <> "\n</script><p>{help(a)}</p>")
}

pub fn a_new_pattern_goes_to_the_correct_block_test() {
  let source =
    "<script args=\"a: Int, b: Int\"></script>
{#case a}
  {:is 1}
    <p>{#case b}{:is 2}two{/case}</p>
{/case}
"
  // The generated code of the inner block ends before that of the outer one.
  let end_of = fn(text, count) {
    let assert Ok(#(_, rest)) = string.split_once(text, "\"two\"")
    let closing =
      string.split(rest, "}") |> list.take(count) |> string.join("}")
    #("\"two\"" <> closing <> "||}", "\n    _ -> todo")
  }
  assert after_action(source, "{#case |b|}", end_of(_, 1))
    == Ok(string.replace(source, "two{/case}", "two{:is _}{/case}"))
  assert after_action(source, "{#case |a|}", end_of(_, 2))
    == Ok(string.replace(source, "\n{/case}", "\n  {:is _}\n{/case}"))
}

pub fn an_action_that_is_not_for_the_component_file_is_dropped_test() {
  let source =
    "<script args=\"size: Int\">\nconst a = \"b\"\n</script><p>{a}</p>"
  // The names of generated code are not for the component file.
  assert after_action(source, "{|a|}", fn(_) {
      #("(|a|)", "gleamfc_element.text(a)")
    })
    == Error(Nil)
  // A new name for the parameter changes the argument of each call.
  assert after_action(source, "{|a|}", fn(_) { #("|size|: Int", "_size") })
    == Error(Nil)
  // The new text has an error that gleamfc reports.
  assert after_action(source, "{|a|}", fn(_) { #("(|a|)", "}<p>") })
    == Error(Nil)
  assert after_action(source, "{|a|}", fn(_) { #("(|a|)", "a <> a") })
    == Ok(string.replace(source, "{a}", "{a <> a}"))
}

// IMPORTS OF ONE NAME ---------------------------------------------------------

/// The actions for an error of Gleam at `marked`, with the new text of the
/// file after each one.
fn import_actions(
  source: String,
  marked: String,
  error: String,
) -> List(#(String, String)) {
  error_actions(source, marked, error, "[]")
}

/// `trial_answer` has the actions of Gleam for the trial module of a missing
/// message.
fn error_actions(
  source: String,
  marked: String,
  error: String,
  trial_answer: String,
) -> List(#(String, String)) {
  let #(state, actions) = asked(source, marked, error)
  let actions = case actions {
    [ToGleam(_), ToGleam(question), ToGleam(_)] -> {
      let assert Ok(id) = json_value.get(question, ["id"])
      let answer =
        json_value.Object([#("id", id), #("result", json(trial_answer))])
      language_server.from_gleam(state, answer).1
    }
    _ -> actions
  }
  let assert [ToEditor(message)] = actions
  let assert Ok(json_value.Array(actions)) = json_value.get(message, ["result"])
  use action <- list.map(actions)
  let assert Ok(title) = json_value.get_string(action, ["title"])
  let assert Ok(json_value.Array([edit])) =
    json_value.get(action, ["edit", "changes", file])
  let assert Ok(range) = json_value.get(edit, ["range"])
  let assert Ok(Range(start, _)) = positions.range_from_json(range)
  let assert Ok(text) = json_value.get_string(edit, ["newText"])
  let #(before, after) = positions.split_at(source, start)
  #(title, before <> text <> after)
}

/// Asks for the actions for an error of Gleam at `marked`. Gleam has none.
fn asked(
  source: String,
  marked: String,
  error: String,
) -> #(language_server.State, List(Action)) {
  let modules = [
    #("/p/src/app/state.gleam", "pub type Model {\n  Model(n: Int)\n}\n"),
    #("/p/src/app/page.gleam", "import ui/a\n\npub type Page {\n  Page\n}\n"),
    #(
      "/p/src/app/root.gleam",
      "import app/page\n\npub type Page {\n  Page\n}\n",
    ),
    #("/p/src/app/secret.gleam", "type Model {\n  Page\n}\n"),
    #("/p/src/ui/a.gleam", "pub type Page {\n  Page\n}\n"),
    #(
      "/p/build/packages/gleam_stdlib/src/gleam/option.gleam",
      "pub type Option(a) {\n  Some(a)\n  None\n}\n",
    ),
    #(
      "/p/build/packages/box/src/box.gleam",
      "pub opaque type Box {\n  Box(some: Option(Int))\n}\n\n@internal\npub type Hidden {\n  Hidden\n}\n",
    ),
    #(
      "/p/build/packages/box/src/box/deep/b.gleam",
      "pub type Box {\n  Some\n}\n",
    ),
  ]
  let configuration = [
    #(
      "/p/gleam.toml",
      "name = \"p\"\n[dependencies]\nbox = \">= 1.0.0\"\ngleam_stdlib = \">= 0.1.0\"\n",
    ),
    #(
      "/p/build/packages/box/gleam.toml",
      "name = \"box\"\ninternal_modules = [\"box/deep/*\"]\n",
    ),
  ]
  let server =
    language_server.new(
      read: list.key_find(list.append(modules, configuration), _),
      files: fn(directory) {
        list.map(modules, fn(module) { module.0 })
        |> list.filter(string.starts_with(_, directory))
      },
      format: Ok,
    )
  let #(state, actions) = change(server, "didOpen", file, source)
  let marked = "|" <> marked <> "|"
  let #(start, end) = range(module_text(actions), marked)
  let place = "{\"start\":" <> start <> ",\"end\":" <> end <> "}"
  let error = json_value.to_string(json_value.String(error))
  let #(state, _) =
    language_server.from_gleam(
      state,
      json(
        "{\"method\":\"textDocument/publishDiagnostics\",\"params\":{\"uri\":\""
        <> module
        <> "\",\"diagnostics\":[{\"severity\":1,\"range\":"
        <> place
        <> ",\"message\":"
        <> error
        <> "}]}}",
      ),
    )
  let #(at, _) = range(source, marked)
  let #(state, _) =
    language_server.from_editor(
      state,
      json(
        "{\"id\":8,\"method\":\"textDocument/codeAction\",\"params\":{\"textDocument\":{\"uri\":\""
        <> file
        <> "\"},\"range\":{\"start\":"
        <> at
        <> ",\"end\":"
        <> at
        <> "},\"context\":{\"diagnostics\":[]}}}",
      ),
    )
  language_server.from_gleam(state, json("{\"id\":8,\"result\":[]}"))
}

fn unknown_type(name: String) -> String {
  "Unknown type\n\nThe type `"
  <> name
  <> "` is not defined or imported in this module."
}

fn unknown_constructor(name: String) -> String {
  "Unknown variable\n\nThe custom type variant constructor `"
  <> name
  <> "` is not in scope\nhere."
}

pub fn import_a_type_test() {
  let source = "<script>\nconst a: Model = b\n</script>\n<p></p>"
  assert import_actions(source, "Model", unknown_type("Model"))
    == [
      #(
        "Import type `Model` from `app/state`",
        "<script>\nimport app/state.{type Model}\n\nconst a: Model = b\n</script>\n<p></p>",
      ),
    ]
}

pub fn add_a_missing_message_test() {
  let source = "<p>\n  <b on:click={Saved}>a</b>\n</p>"
  let answer =
    "[{\"title\":\"Generate `Msg` variant\",\"edit\":{\"changes\":{\"m\":[{\"newText\":\"  Saved\\n\"}]}}}]"
  assert error_actions(source, "Saved", unknown_constructor("Saved"), answer)
    == [
      #(
        "Add the type `Msg` with `Saved`",
        "<script>\npub type Msg {\n  Saved\n}\n</script>\n\n" <> source,
      ),
    ]
}

pub fn a_missing_constructor_in_the_script_is_no_message_test() {
  let source = "<script>\nconst a = Saved\n</script>\n<p>a</p>"
  let #(_, actions) = asked(source, "Saved", unknown_constructor("Saved"))
  let assert [ToEditor(_)] = actions
}

pub fn a_change_stops_the_questions_about_messages_test() {
  let source = "<b on:click={Saved}>a</b>"
  let #(state, actions) = asked(source, "Saved", unknown_constructor("Saved"))
  // Gleam gets the correct module again directly after the question.
  let assert [ToGleam(trial), ToGleam(question), ToGleam(again)] = actions
  assert string.contains(json_value.to_string(trial), "gleamfc_trial")
  assert !string.contains(json_value.to_string(again), "gleamfc_trial")
  let assert Ok(id) = json_value.get(question, ["id"])
  let #(state, actions) = change(state, "didChange", file, "<p>new</p>")
  let assert [ToEditor(answer), ToGleam(_)] = actions
  assert json_value.get(answer, ["id"]) == Ok(json_value.Int(8))
  assert json_value.get(answer, ["result"]) == Ok(json_value.Null)
  let late = json_value.Object([#("id", id), #("result", json("[]"))])
  assert language_server.from_gleam(state, late).1 == []
}

pub fn import_a_constructor_with_no_script_test() {
  // `Some` of `box/deep/b` is internal.
  assert import_actions("<p>{a(Some)}</p>", "Some", unknown_constructor("Some"))
    == [
      #(
        "Import `Some` from `gleam/option`",
        "<script>\nimport gleam/option.{Some}\n</script>\n\n<p>{a(Some)}</p>",
      ),
    ]
}

pub fn add_a_name_to_an_import_test() {
  let new = fn(import_) {
    let source = "<script>\n" <> import_ <> "\n</script>\n<p>{a(None)}</p>"
    let error = unknown_constructor("None")
    use #(_, text) <- list.map(import_actions(source, "None", error))
    string.replace(text, "<script>\n", "")
    |> string.replace("\n</script>\n<p>{a(None)}</p>", "")
  }
  assert new("import gleam/option") == ["import gleam/option.{None}"]
  assert new("import gleam/option as o") == ["import gleam/option.{None} as o"]
  assert new("import gleam/option.{}") == ["import gleam/option.{None}"]
  assert new("import gleam/option.{Some, type Option}")
    == ["import gleam/option.{Some, type Option, None}"]
  assert new("import gleam/option.{\n  Some,\n}")
    == ["import gleam/option.{\n  Some, None,\n}"]
  // The error is from before the import.
  assert new("import gleam/option.{None}") == []
  // Another module with the same start.
  assert new("import gleam/option/more")
    == ["import gleam/option.{None}\nimport gleam/option/more"]
}

pub fn import_a_constructor_with_the_name_of_an_imported_type_test() {
  let source =
    "<script>\nimport gleam/option.{type None}\n</script>\n<p>{a(None)}</p>"
  let error =
    "Unknown variable\n\nDid you mean `some`?\n\n`None` is a type, it cannot be used as\na value."
  let assert [#(title, text)] = import_actions(source, "a(None", error)
  assert title == "Import `None` from `gleam/option`"
  assert string.contains(text, "import gleam/option.{type None, None}")
}

pub fn a_completion_after_a_space_keeps_the_word_before_it_test() {
  let source = "<p>{f(last  || b)}</p>"
  let #(state, actions) = open(source)
  let text = module_text(actions)
  let complete = fn(marked) {
    let #(at, _) = range(source, marked)
    let #(state, actions) =
      language_server.from_editor(
        state,
        json(
          "{\"id\":8,\"method\":\"textDocument/completion\",\"params\":{\"textDocument\":{\"uri\":\""
          <> file
          <> "\"},\"position\":"
          <> at
          <> "}}",
        ),
      )
    let assert [ToGleam(question)] = actions
    let assert Ok(id) = json_value.get(question, ["id"])
    // Gleam completes the word `last`.
    let #(start, end) = range(text, "|last|")
    let answer =
      json(
        "{\"result\":[{\"label\":\"model\",\"textEdit\":{\"newText\":\"model\",\"range\":{\"start\":"
        <> start
        <> ",\"end\":"
        <> end
        <> "}}}]}",
      )
      |> json_value.set("id", id)
    let assert #(_, [ToEditor(answer)]) =
      language_server.from_gleam(state, answer)
    let assert Ok(json_value.Array([item])) = json_value.get(answer, ["result"])
    let assert Ok(range) = json_value.get(item, ["textEdit", "range"])
    let assert Ok(Range(start, end)) = positions.range_from_json(range)
    #(start.character, end.character)
  }
  assert complete("last ||") == #(11, 11)
  assert complete("last||") == #(6, 10)
}

/// The answers of the server after a request at `|` in `text`.
fn typed(
  state: language_server.State,
  method: String,
  text: String,
) -> #(language_server.State, List(Action)) {
  typed_as(state, 8, method, text)
}

/// The same, with an ID for the request.
fn typed_as(
  state: language_server.State,
  id: Int,
  method: String,
  text: String,
) -> #(language_server.State, List(Action)) {
  let assert Ok(#(before, after)) = string.split_once(text, "|")
  let document = json_value.Object([#("uri", json_value.String(file))])
  let #(state, _) = change(state, "didChange", file, before <> after)
  language_server.from_editor(
    state,
    json("{\"method\":\"textDocument/" <> method <> "\"}")
      |> json_value.set("id", json_value.Int(id))
      |> with_params([
        #("textDocument", document),
        #("position", json(position(0, string.length(before)))),
      ]),
  )
}

fn sent_text(action: Action) -> String {
  let assert ToGleam(message) = action
  let assert Ok(json_value.Array([change])) =
    json_value.get(message, ["params", "contentChanges"])
  let assert Ok(text) = json_value.get_string(change, ["text"])
  text
}

fn found_error(text: String) -> JsonValue {
  json(
    "{\"method\":\"textDocument/publishDiagnostics\",\"params\":{\"uri\":\""
    <> module
    <> "\",\"diagnostics\":[{\"message\":\""
    <> text
    <> "\",\"severity\":1,\"range\":{\"start\":"
    <> position(0, 0)
    <> ",\"end\":"
    <> position(0, 1)
    <> "}}]}}",
  )
}

pub fn a_completion_in_text_that_is_not_complete_test() {
  let #(state, actions) = open("<p>{a.b}</p>")
  let correct = module_text(actions)
  let #(state, actions) = typed(state, "completion", "<p>{f(a.|")
  let assert [trial, ToGleam(question)] = actions
  assert string.contains(sent_text(trial), "f(a.)")
  let assert Ok(id) = json_value.get(question, ["id"])
  assert id == json_value.Int(8)

  // The errors of the trial do not go to the editor.
  let #(state, actions) =
    language_server.from_gleam(state, found_error("of the trial"))
  assert actions == []
  let answer = json("{\"id\":8,\"result\":[{\"label\":\"b\"}]}")
  let assert #(state, [ToEditor(answer), last, ToGleam(last_question)]) =
    language_server.from_gleam(state, answer)
  assert json_value.get(answer, ["result"]) == Ok(json("[{\"label\":\"b\"}]"))
  assert sent_text(last) == correct
  let #(state, actions) =
    language_server.from_gleam(state, found_error("of the module"))
  assert actions == []
  let assert Ok(id) = json_value.get(last_question, ["id"])
  let answer = json("{\"result\":null}") |> json_value.set("id", id)
  let assert #(_, [ToEditor(_)]) = language_server.from_gleam(state, answer)
}

pub fn a_name_of_a_module_and_of_a_value_gets_both_lists_test() {
  use #(imported, markup, is_trial) <- list.each([
    #("ui/b", "{#each c as b}{b.|view(1)}{/each}", True),
    #("ui/b", "{#each c as b}{b.vi|ew(1)}{/each}", True),
    // Only a module, or only a value.
    #("ui/b", "{#each c as d}{b.|view(1)}{/each}", False),
    #("ui/e", "{#each c as b}{b.|view(1)}{/each}", False),
    // The dot belongs to a different name.
    #("ui/b", "{#each c as b}{d.b.|view(1)}{/each}", False),
    #("ui/b", "{#each c as b}{b|.view(1)}{/each}", False),
  ])
  let #(state, _) = open("<p>f</p>")
  let text = "<script>import " <> imported <> "</script>" <> markup
  let #(_, actions) = typed(state, "completion", text)
  case actions {
    [trial, ToGleam(_)] if is_trial -> {
      // The module does not have this name.
      assert string.contains(sent_text(trial), "b.view_")
    }
    _ -> {
      let assert #(_, _, [ToGleam(_)]) = #(imported, markup, actions)
      Nil
    }
  }
}

pub fn a_pattern_gets_its_list_from_an_action_of_gleam_test() {
  let #(state, actions) = open("<p>{a}</p>")
  let correct = module_text(actions)
  let text = "<p>{#case a}{:is |}b{/case}</p>"
  let assert #(state, [trial, ToGleam(asked)]) =
    typed_as(state, 1, "completion", text)
  assert json_value.get_string(asked, ["method"])
    == Ok("textDocument/codeAction")
  let assert Ok(#(before, _)) = string.split_once(sent_text(trial), "case a {")
  let line = list.length(string.split(before, "\n")) - 1
  let assert Ok(at) = json_value.get(asked, ["params", "range", "start"])
  assert json_value.get(at, ["line"]) == Ok(json_value.Int(line))
  let edit = fn(text) {
    "{\"newText\":\""
    <> text
    <> "\",\"range\":{\"start\":"
    <> json_value.to_string(at)
    <> ",\"end\":"
    <> json_value.to_string(at)
    <> "}}"
  }
  let reply =
    json(
      "{\"id\":1,\"result\":[{\"title\":\"Add missing patterns\",\"edit\":{\"changes\":{\"a\":["
      <> edit("A -> todo")
      <> ","
      <> edit("B -> todo")
      <> "]}}}]}",
    )
  // After the answer, `gleam lsp` gets the correct module again.
  let assert #(_, [ToEditor(answer), last, ToGleam(_)]) =
    language_server.from_gleam(state, reply)
  let assert Ok(json_value.Array(items)) = json_value.get(answer, ["result"])
  assert list.map(items, json_value.get_string(_, ["label"]))
    == [Ok("A"), Ok("B")]
  assert sent_text(last) == correct
}

pub fn a_string_in_a_pattern_gets_an_empty_list_test() {
  let #(state, _) = open("<p>{a}</p>")
  let assert #(_, [ToEditor(answer)]) =
    typed(state, "completion", "{#case a}{:is \"|\"}b{/case}")
  assert json_value.get(answer, ["result"]) == Ok(json_value.Array([]))
}

pub fn only_the_newest_question_waits_for_a_trial_test() {
  let #(state, actions) = open("<p>{a.b}</p>")
  let correct = module_text(actions)
  let #(state, actions) = typed_as(state, 1, "completion", "<p>{c.|")
  let assert [_, ToGleam(_)] = actions
  let assert #(state, []) = typed_as(state, 2, "completion", "<p>{d.|")
  let assert #(state, []) = typed_as(state, 3, "signatureHelp", "<p>{f(|")
  // The editor no longer needs the second answer.
  let assert #(state, [ToEditor(second)]) =
    typed_as(state, 4, "completion", "<p>{e.|")
  assert json_value.get(second, ["id"]) == Ok(json_value.Int(2))
  assert json_value.get(second, ["result"]) == Ok(json_value.Null)
  // A question that still waits keeps its text. The correct module comes only
  // after the last trial.
  let #(state, _) = change(state, "didChange", file, "<p>{g")
  let assert #(state, [ToEditor(_), third, ToGleam(_)]) =
    language_server.from_gleam(state, empty_answer(1))
  assert string.contains(sent_text(third), "f( todo)")
  let assert #(state, [ToEditor(_), fourth, ToGleam(_)]) =
    language_server.from_gleam(state, empty_answer(3))
  assert string.contains(sent_text(fourth), "e.")
  let assert #(state, [ToEditor(_), last, ToGleam(_)]) =
    language_server.from_gleam(state, empty_answer(4))
  assert sent_text(last) == correct
  let assert #(_, [_, ToGleam(_)]) = typed_as(state, 5, "completion", "<p>{h.|")
}

pub fn another_question_gets_the_correct_module_during_a_trial_test() {
  let #(state, _) = open("<p>{a.b}</p>")
  let assert #(state, [_, ToGleam(_)]) =
    typed_as(state, 1, "completion", "<p>{c.|")
  // The text is correct again before the answer.
  let #(state, actions) = typed_as(state, 2, "hover", "<p>{d|}</p>")
  let assert [correct, ToGleam(_), ToGleam(hover)] = actions
  assert string.contains(sent_text(correct), "text(d)")
  assert json_value.get(hover, ["id"]) == Ok(json_value.Int(2))
  let assert #(_, [ToEditor(_)]) =
    language_server.from_gleam(state, empty_answer(1))
}

pub fn the_editor_can_cancel_a_question_that_waits_test() {
  let #(state, _) = open("<p>{a.b}</p>")
  let #(state, _) = typed_as(state, 1, "completion", "<p>{c.|")
  let #(state, _) = typed_as(state, 2, "completion", "<p>{d.|")
  let cancel = fn(id) {
    json("{\"method\":\"$/cancelRequest\"}")
    |> with_params([#("id", json_value.Int(id))])
  }
  let assert #(state, []) = language_server.from_editor(state, cancel(1))
  let assert #(state, [ToEditor(answer)]) =
    language_server.from_editor(state, cancel(2))
  assert json_value.get(answer, ["id"]) == Ok(json_value.Int(2))
  let assert #(_, [ToEditor(_), _, ToGleam(_)]) =
    language_server.from_gleam(state, empty_answer(1))
}

pub fn the_editor_can_close_a_file_during_a_trial_test() {
  let #(state, _) = open("<p>{a.b}</p>")
  let #(state, _) = typed_as(state, 1, "completion", "<p>{c.|")
  let #(state, _) = typed_as(state, 2, "completion", "<p>{d.|")
  let #(state, _) = change(state, "didClose", file, "")
  let #(_, actions) = language_server.from_gleam(state, empty_answer(1))
  let assert [ToEditor(_), ToEditor(second), ToGleam(last)] = actions
  assert json_value.get(second, ["id"]) == Ok(json_value.Int(2))
  assert json_value.get(last, ["method"])
    == Ok(json_value.String("textDocument/hover"))
}

pub fn a_busy_server_skips_an_outdated_text_test() {
  let new_text = fn(file, text) {
    let document = json_value.Object([#("uri", json_value.String(file))])
    let change = json_value.Object([#("text", json_value.String(text))])
    json("{\"method\":\"textDocument/didChange\"}")
    |> with_params([
      #("textDocument", document),
      #("contentChanges", json_value.Array([change])),
    ])
  }
  let question = fn(id) {
    let document = json_value.Object([#("uri", json_value.String(file))])
    json("{\"method\":\"textDocument/completion\"}")
    |> json_value.set("id", json_value.Int(id))
    |> with_params([
      #("textDocument", document),
      #("position", json(position(0, 6))),
    ])
  }
  let handle = fn(state, message, later) {
    use test_ <- language_server.from_busy_editor(state, message)
    list.any(later, fn(message) { test_(json_value.to_string(message)) })
  }
  let first = new_text(file, "<p>{a.}</p>")
  let second = new_text(file, "<p>{b.}</p>")
  let other = new_text("file:///p/src/ui/c.gleamfc", "textDocument/didChange")
  let #(state, _) = open("<p>{x}</p>")
  // A newer text of this file waits, and a newer question too.
  let later = [question(1), second, question(2)]
  let assert #(state, []) = handle(state, first, later)
  let assert #(state, [ToEditor(answer)]) =
    handle(state, question(1), [second, question(2)])
  assert json_value.get(answer, ["result"]) == Ok(json_value.Null)
  // The diagnostics of the old module wait for the newer text.
  let assert #(state, []) =
    language_server.from_gleam(state, found_error("of the old module"))
  let assert #(state, [module, ToEditor(_)]) =
    handle(state, second, [question(2), other])
  assert string.contains(sent_text(module), "text(b.)")
  let assert #(_, [ToGleam(_)]) = handle(state, question(2), [other])
}

pub fn a_completion_does_not_replace_the_text_of_the_trial_test() {
  let #(state, _) = open("<p>{a}</p>")
  let #(state, actions) = typed(state, "completion", "<p>{|}</p>")
  let assert [trial, ToGleam(_)] = actions
  let #(start, end) = range(sent_text(trial), "|todo|")
  let answer =
    json(
      "{\"id\":8,\"result\":[{\"label\":\"a\",\"textEdit\":{\"newText\":\"a\",\"range\":{\"start\":"
      <> start
      <> ",\"end\":"
      <> end
      <> "}}}]}",
    )
  let assert #(_, [ToEditor(answer), _, _]) =
    language_server.from_gleam(state, answer)
  let assert Ok(json_value.Array([item])) = json_value.get(answer, ["result"])
  let assert Ok(range) = json_value.get(item, ["textEdit", "range"])
  assert positions.range_from_json(range)
    == Ok(Range(Position(0, 4), Position(0, 4)))
}

/// The answers after a request in a file that has an error from the start.
fn typed_at_start(disk: Result(String, Nil)) -> List(Action) {
  let read = fn(path) {
    case path {
      "/p/src/ui/a.gleam" -> disk
      _ -> Error(Nil)
    }
  }
  let state =
    language_server.new(read:, files: fn(_) { [] }, format: fn(code) {
      Ok(code)
    })
  let text = "<script args='a: B'></script><p>{a.|"
  let #(state, _) =
    change(state, "didOpen", file, string.replace(text, "|", ""))
  let #(state, actions) = typed(state, "completion", text)
  list.append(actions, language_server.from_gleam(state, empty_answer(8)).1)
}

fn empty_answer(id: Int) -> JsonValue {
  json("{\"id\":" <> int.to_string(id) <> ",\"result\":null}")
}

fn opened_text(action: Action) -> Result(String, Nil) {
  let assert ToGleam(message) = action
  json_value.get_string(message, ["params", "textDocument", "text"])
}

pub fn a_completion_in_a_file_with_an_error_from_the_start_test() {
  // The base is the generated module on the disk.
  let assert Ok(output) =
    compiler.compile("<p>b</p>", "src/ui/a.gleamfc", "ui/a")
  let assert [trial, ToGleam(_), ToEditor(_), last, ToGleam(_)] =
    typed_at_start(Ok(output.module))
  let assert Ok(text) = opened_text(trial)
  assert string.contains(text, "a.")
  assert sent_text(last) == output.module

  // Without a module, the script makes one.
  let assert [WriteModule(path:, text:), trial, ToGleam(_), ToEditor(_), ..rest] =
    typed_at_start(Error(Nil))
  let assert [last, ToGleam(_)] = rest
  assert path == "/p/src/ui/a.gleam"
  assert string.contains(text, "pub fn view(a a: B)")
  assert sent_text(last) == text
  assert opened_text(trial) != Ok(text)

  // A module that a person wrote does not change.
  let assert [ToEditor(answer), ToEditor(_)] =
    typed_at_start(Ok("pub fn view() { 1 }"))
  assert json_value.get(answer, ["result"]) == Ok(json_value.Null)
}

pub fn a_call_with_an_omitted_argument_gets_a_trial_test() {
  let component = "file:///p/src/ui/b.gleamfc"
  let args = "<script args='c: Int, d: Int'></script>"
  let text = fn(call) { "<script>import ui/b</script>" <> call }
  let #(state, _) = open_file(component, args)
  let #(state, _) = change(state, "didOpen", file, text("<p>a</p>"))
  // Without a call, or with all arguments, the module is already complete.
  let assert #(state, [ToGleam(_)]) =
    typed(state, "completion", text("<p>{a.|}</p>"))
  let assert #(state, [ToGleam(_)]) =
    typed(state, "completion", text("<b.view c={a.|} d={1} />"))
  let assert #(state, [trial, ToGleam(_)]) =
    typed(state, "completion", text("<b.view c={a.|} />"))
  assert string.contains(sent_text(trial), "b.view(c: a., d: b.default_d())")
  let assert #(_, [ToEditor(_), last, ToGleam(_)]) =
    language_server.from_gleam(state, empty_answer(8))
  assert string.contains(sent_text(last), "b.view(c: a.)")
}

pub fn no_import_of_a_hidden_name_or_of_a_cycle_test() {
  let titles = fn(name, error) {
    import_actions("<p>{a(" <> name <> ")}</p>", name, error)
    |> list.map(fn(action) { action.0 })
  }
  // Each module with a public `Page` imports this component.
  assert titles("Page", unknown_constructor("Page")) == []
  assert titles("Page", unknown_type("Page")) == []
  assert titles("Hidden", unknown_constructor("Hidden")) == []
  assert titles("Box", unknown_constructor("Box")) == []
  assert titles("Box", unknown_type("Box")) == ["Import type `Box` from `box`"]
  assert titles("Box", "Another error") == []
}

pub fn correct_a_misspelled_class_test() {
  let source =
    "<p title=\"é😀\" class=\"a crad\">{x}</p>\n<style>.card { x: y; }</style>"
  let #(state, _) = open(source)
  // The answer of Gleam for a cursor that also has a place in the module, or
  // the answer of gleamfc alone.
  let actions = fn(marked) {
    let #(at, _) = range(source, marked)
    let #(state, actions) =
      language_server.from_editor(
        state,
        json(
          "{\"id\":8,\"method\":\"textDocument/codeAction\",\"params\":{\"textDocument\":{\"uri\":\""
          <> file
          <> "\"},\"range\":{\"start\":"
          <> at
          <> ",\"end\":"
          <> at
          <> "},\"context\":{\"diagnostics\":[]}}}",
        ),
      )
    let answer = case actions {
      [ToGleam(_)] ->
        language_server.from_gleam(state, json("{\"id\":8,\"result\":null}")).1
      _ -> actions
    }
    let assert [ToEditor(message)] = answer
    let assert Ok(result) = json_value.get(message, ["result"])
    json_value.to_string(result)
  }
  let answer = actions("cr||ad")
  assert string.contains(answer, "Change `crad` to `card`")
  // No element has the class `card`, so the rule can also be wrong.
  assert string.contains(answer, "Change the rule `.card` to `.crad`")
  assert string.contains(
    answer,
    "\"range\":{\"start\":{\"line\":1,\"character\":8},\"end\":{\"line\":1,\"character\":12}}",
  )
  assert string.contains(answer, "\"newText\":\"card\"")
  assert string.contains(
    answer,
    "\"range\":{\"start\":{\"line\":0,\"character\":24},\"end\":{\"line\":0,\"character\":28}}",
  )
  assert !string.contains(actions("ti||tle"), "Change")
  assert !string.contains(actions("{|x|}"), "Change")
}

pub fn a_rename_after_text_that_is_not_ascii_test() {
  let source =
    "<script args='title: String = \"——\", size: Int'></script><p>— ⚠ {title}</p>"
  let #(state, actions) = open(source)
  let text = module_text(actions)
  let #(state, actions) = rename(state, source, "⚠ {|title|}")
  let assert [ToGleam(first)] = actions
  let #(state, actions) =
    gleam_renames(state, first, text, ["title |title|:", "{ |title| }"])
  let assert [ToGleam(second)] = actions
  let #(state, actions) =
    gleam_renames(state, second, text, ["fn |default_title|("])
  let assert [ToGleam(third)] = actions
  let #(_, actions) = gleam_renames(state, third, text, ["view(|title| "])
  assert same(actions) == renamed(source, ["'|title|:", "⚠ {|title|}"])
}

/// The conditions and the new texts for all blocks in a source.
fn to_if(source: String) -> List(#(String, String)) {
  let end = Position(list.length(string.split(source, "\n")), 0)
  case_to_if.changes(source, Range(Position(0, 0), end))
  |> list.map(fn(change) { #(change.condition, change.text) })
}

pub fn a_case_with_an_empty_branch_becomes_an_if_test() {
  assert to_if(
      "<div>
  {#case user}
    {:is Some(name)}
      <p title=\"a
      b\">{f(
        name,
      )}</p>
    {:is None}
  {/case}
</div>",
    )
    == [
      #(
        "user is Some(name)",
        "{#if user is Some(name)}
    <p title=\"a
      b\">{f(
      name,
    )}</p>
  {/if}",
      ),
    ]
  // The empty branch can be the first one if no value matches both patterns.
  assert to_if("{#case a}{:is None}{:is Some(b) if b}<p>x</p>{/case}")
    == [#("a is Some(b) if b", "{#if a is Some(b) if b}<p>x</p>{/if}")]
  assert to_if("{#case a}{:is []}{:is [b, ..]}{b}{/case}")
    == [#("a is [b, ..]", "{#if a is [b, ..]}{b}{/if}")]
  assert to_if("{#case a}{:is True}<b>x</b>{:is False}{/case}")
    == [#("a", "{#if a}<b>x</b>{/if}")]
  assert to_if("{#case a}{:is m.B(c)}{\"{/case}\"}{:is _}{/case}")
    == [#("a is m.B(c)", "{#if a is m.B(c)}{\"{/case}\"}{/if}")]
}

pub fn a_case_that_must_stay_a_case_test() {
  // Both branches have markup, or a third value has a branch.
  assert to_if("{#case a}{:is Some(b)}{b}{:is None}no{/case}") == []
  assert to_if("{#case a}{:is A}x{:is B}{:is C}{/case}") == []
  // The kept branch depends on the pattern before it.
  assert to_if("{#case a}{:is \"\"}{:is b}{b}{/case}") == []
  assert to_if("{#case a}{:is Some(\"\")}{:is Some(b)}{b}{/case}") == []
  assert to_if("{#case a}{:is []}{:is [..b]}{f(b)}{/case}") == []
  assert to_if("{#case a}{:is A | B}{:is C(b)}{b}{/case}") == []
  // An `{#if}` has only one value and no comment before `is`.
  assert to_if("{#case a, b}{:is Some(c), _}{c}{:is _, _}{/case}") == []
  assert to_if("{#case a // b\n}{:is Some(c)}{c}{:is _}{/case}") == []
  // A comment in the empty branch must not disappear, and a space is a text.
  assert to_if("{#case a}{:is Some(b)}{b}{:is _}<!-- no -->{/case}") == []
  assert to_if("{#case a}{:is Some(b)}{b}{:is _} {/case}") == []
  assert to_if("<pre>{#case a}{:is Some(b)}{b}{:is _}\n{/case}</pre>") == []
  assert to_if("<!-- {#case a}{:is Some(b)}{b}{:is _}{/case} -->") == []
}

pub fn only_the_block_at_the_cursor_changes_test() {
  let source =
    "é😀{#case a}{:is Some(b)}{#case b}{:is Ok(c)}{c}{:is _}{/case}{:is _}{/case}"
  let conditions = fn(character) {
    let at = Position(0, character)
    case_to_if.changes(source, Range(at, at))
    |> list.map(fn(change) { #(change.condition, change.block) })
  }
  let outer = Range(Position(0, 3), Position(0, string.length(source) + 1))
  assert conditions(4) == [#("a is Some(b)", outer)]
  assert conditions(30)
    == [#("b is Ok(c)", Range(Position(0, 25), Position(0, 62)))]
  // The content of a branch is not a part of the tags.
  assert conditions(46) == []
}

// NEW VIEW --------------------------------------------------------------------

/// The selection between two `|` in a text, and the text without them.
fn select(marked: String) -> Result(new_view.Selection, Nil) {
  let assert [before, markup, after] = string.split(marked, "|")
  let start = positions.after(Position(0, 0), before)
  let end = positions.after(start, markup)
  new_view.selection(before <> markup <> after, Range(start, end))
}

/// The text of the file after the action. Gleam gives `arguments`.
fn moved(marked: String, arguments: String) -> Result(String, Nil) {
  let assert Ok(selection) = select(marked)
  let source = string.replace(marked, "|", "")
  let find_module = fn(module, name) {
    case module, name {
      "option", "Option" -> Ok("gleam/option")
      _, _ -> Error(Nil)
    }
  }
  new_view.edits(selection, new_view.free_name(source), arguments, find_module)
  |> result.map(actions.applied(source, _))
}

pub fn a_selection_becomes_a_view_test() {
  assert moved(
      "<main>
    |<b title=\"a
    b\">{f(
      x,
    )}</b>
    <i>{y}</i>
|  </main>

<!-- The other view. -->
{#view other()}<hr>{/view}

<style>
b { color: red; }
</style>
",
      "x: Int, y: String",
    )
    == Ok(
      "<main>
    <.part x={x} y={y} />
  </main>

{#view part(x: Int, y: String)}
  <b title=\"a
    b\">{f(
    x,
  )}</b>
  <i>{y}</i>
{/view}

<!-- The other view. -->
{#view other()}<hr>{/view}

<style>
b { color: red; }
</style>
",
    )
}

pub fn a_new_view_in_another_view_test() {
  assert moved("{#view part()}<p>a |<b>b</b>| c</p>{/view}\n<p>x</p>\n", "")
    == Ok(
      "{#view part()}<p>a <.part_2 /> c</p>{/view}

{#view part_2()}
  <b>b</b>
{/view}
<p>x</p>\n",
    )
}

pub fn the_types_of_a_new_view_test() {
  // A type from a module with no import gets an import.
  let assert Ok(text) =
    moved(
      "<script>\nimport gleam/int\n</script>\n|<b>{f(x)}</b>|",
      "x: option.Option(Int), y: List(gleamfc_element.Element(msg))",
    )
  assert string.contains(text, "import gleam/option\n")
  assert string.contains(text, "x: option.Option(Int), y: List(Element(msg)))}")
  assert moved("|<b>{x}</b>|", "x: other.Type") == Error(Nil)
  // A view is public, so its types must be public. An alias has no such rule.
  let script = fn(line) { "<script>\n" <> line <> "\n</script>\n|<b>{x}</b>|" }
  assert moved(script("type Tab {\n  Tab\n}"), "x: Tab") == Error(Nil)
  assert result.is_ok(moved(script("pub type Tab {\n  Tab\n}"), "x: Tab"))
  assert result.is_ok(moved(script("type Tab =\n  Int"), "x: Int"))
}

pub fn a_long_call_of_a_new_view_test() {
  let names = ["first", "second", "third", "fourth", "fifth", "sixth"]
  let arguments =
    list.map(names, string.append(_, "_value: Int")) |> string.join(", ")
  let assert Ok(text) = moved("<p>\n  |<b>{x}</b>|\n</p>", arguments)
  assert string.contains(
    text,
    "<p>\n  <.part\n    first_value={first_value}\n    second_value",
  )
  assert string.contains(text, "sixth_value={sixth_value}\n  />\n</p>")
  assert string.contains(text, "{#view part(\n  first_value: Int,\n")
}

pub fn a_selection_that_cannot_be_a_view_test() {
  let refused = fn(marked) { select(marked) == Error(Nil) }
  assert refused("<p>|text|</p>")
  assert refused("|<p>a|</p>")
  assert refused("<p |class=\"{a}\"|>a</p>")
  assert refused("<p>{|\"{\"|}</p>")
  // Here, the trial module has an error.
  let has_no_trial = fn(marked) {
    let assert Ok(selection) = select(marked)
    result.is_error(compiler.compile(new_view.trial(selection), "x", "x"))
  }
  assert has_no_trial("{#if a}|<b>x</b>{:else}<i>y</i>|{/if}")
  assert has_no_trial("<p>|a</p><p>b{x}|</p>")
  assert refused("<!-- |<b>x</b>| -->")
  assert refused("<pre>|<b>x</b>|</pre>")
  assert refused("<style>|a { b: c }|</style>")
  assert refused("|<p>a</p><style>a { b: c }</style>|")
  assert refused("|{#view a()}<p>a</p>{/view}|")
  // The text after the selection uses the name.
  assert refused("<p>|{@let a = f()}<b>{a}</b>|{a}</p>")
  assert result.is_ok(select("<p>|{@let a = f()}<b>{a}</b>|{b}</p>"))
  assert result.is_ok(select("<p>|<b>{@let a = f()}{a}</b>|{a}</p>"))
}

pub fn gleam_gives_the_arguments_of_a_new_view_test() {
  let source = "<script args=\"name: String\"></script>\n<p><b>{name}</b></p>\n"
  let #(state, first) = open(source)
  let module = module_text(first)
  let #(from, _) = range(source, "||<b>")
  let #(to, _) = range(source, "</b>||")
  let ask = fn(kind) {
    language_server.from_editor(
      state,
      json(
        "{\"id\":8,\"method\":\"textDocument/codeAction\",\"params\":{\"textDocument\":{\"uri\":\""
        <> file
        <> "\"},\"range\":{\"start\":"
        <> from
        <> ",\"end\":"
        <> to
        <> "},\"context\":{\"only\":[\""
        <> kind
        <> "\"],\"diagnostics\":[]}}}",
      ),
    )
  }
  // Gleam gets the correct module again directly after the question.
  let assert #(state, [ToGleam(trial), ToGleam(question), ToGleam(again)]) =
    ask("refactor")
  assert string.contains(json_value.to_string(trial), "gleamfc_selection")
  assert string.contains(
    json_value.to_string(again),
    json_value.to_string(json_value.String(module)),
  )
  let assert Ok(id) = json_value.get(question, ["id"])
  let reply =
    json(
      "{\"id\":"
      <> json_value.to_string(id)
      <> ",\"result\":[{\"title\":\"Extract function\",\"edit\":{\"changes\":{\"m\":[{\"newText\":\"function(name)\"},{\"newText\":\"\\n\\nfn function(name: String) -> Element(msg) {\\n}\"}]}}}]}",
    )
  // Then Gleam gets the question of the editor.
  let #(state, actions) = language_server.from_gleam(state, reply)
  let answer = case actions {
    [ToGleam(_)] ->
      language_server.from_gleam(state, json("{\"id\":8,\"result\":null}")).1
    _ -> actions
  }
  let assert [ToEditor(answer)] = answer
  let answer = json_value.to_string(answer)
  assert string.contains(answer, "Move to a new view `part`")
  assert string.contains(answer, "<.part name={name} />")

  // An editor that asks for another kind of action gets no trial.
  assert list.length(ask("source.organizeImports").1) == 1
}

pub fn a_change_stops_the_question_about_a_new_view_test() {
  let source = "<p><b>x</b></p>"
  let #(state, _) = open(source)
  let #(from, _) = range(source, "||<b>")
  let #(to, _) = range(source, "</b>||")
  let #(state, _) =
    language_server.from_editor(
      state,
      json(
        "{\"id\":8,\"method\":\"textDocument/codeAction\",\"params\":{\"textDocument\":{\"uri\":\""
        <> file
        <> "\"},\"range\":{\"start\":"
        <> from
        <> ",\"end\":"
        <> to
        <> "},\"context\":{\"diagnostics\":[]}}}",
      ),
    )
  let #(state, actions) = change(state, "didChange", file, "<p>new</p>")
  let assert [ToEditor(answer), ToGleam(_)] = actions
  assert json_value.get(answer, ["id"]) == Ok(json_value.Int(8))
  assert json_value.get(answer, ["result"]) == Ok(json_value.Null)
  let late = json("{\"id\":\"gleamfc-view-8\",\"result\":[]}")
  assert language_server.from_gleam(state, late).1 == []
}

// MODULES TO CALL -------------------------------------------------------------

/// The components and the functions in the list after `<` in `ui/a`.
fn calls(files: List(#(String, String))) -> List(String) {
  let state =
    language_server.new(
      read: list.key_find(files, _),
      files: fn(directory) {
        list.map(files, fn(file) { file.0 })
        |> list.filter(string.starts_with(_, directory))
      },
      format: Ok,
    )
  let document =
    json_value.Object([
      #("uri", json_value.String(file)),
      #("text", json_value.String("<b")),
    ])
  let #(state, _) =
    language_server.from_editor(
      state,
      json("{\"method\":\"textDocument/didOpen\"}")
        |> with_params([#("textDocument", document)]),
    )
  let #(_, actions) =
    language_server.from_editor(
      state,
      json("{\"id\":8,\"method\":\"textDocument/completion\"}")
        |> with_params([
          #("textDocument", document),
          #("position", json(position(0, 2))),
        ]),
    )
  let assert [ToEditor(answer)] = actions
  let assert Ok(json_value.Array(items)) =
    json_value.get(answer, ["result", "items"])
  use item <- list.filter_map(items)
  use label <- result.try(json_value.get_string(item, ["label"]))
  case string.contains(label, ".") {
    True -> Ok(label)
    False -> Error(Nil)
  }
}

const function = "pub fn view(size size: Int) -> Element(msg) {\n  todo\n}\n"

pub fn the_list_has_the_functions_of_gleam_modules_test() {
  let calls =
    calls([
      #("/p/gleam.toml", "name = \"p\"\n[dependencies]\nicons = \"1.0.0\"\n"),
      #("/p/src/ui/b.gleamfc", "<p>b</p>"),
      // This is the generated module of the component.
      #("/p/src/ui/b.gleam", function),
      #("/p/src/chart.gleam", function),
      #("/p/build/packages/icons/gleam.toml", "name = \"icons\"\n"),
      #("/p/build/packages/icons/src/icons/star.gleam", function),
      #("/p/build/packages/icons/src/icons/internal/raw.gleam", function),
      #("/p/build/packages/other/src/other.gleam", function),
    ])
  assert calls == ["b.view", "chart.view", "star.view"]
}

pub fn the_list_has_no_module_that_imports_the_file_test() {
  let calls =
    calls([
      #("/p/src/ui/b.gleamfc", "<script>\nimport ui/a\n</script>\n<p>b</p>"),
      #("/p/src/page.gleam", "import ui/b.{type B}\n\n" <> function),
      #("/p/src/app.gleam", "import page as main\n\n" <> function),
      // This name only starts with the name of the file.
      #("/p/src/chart.gleam", "import ui/a_b\n\n" <> function),
    ])
  assert calls == ["chart.view"]
}

pub fn the_list_reads_files_with_windows_line_ends_test() {
  let windows = string.replace(_, "\n", "\r\n")
  let calls =
    calls([
      #("/p/src/app.gleam", windows("import ui/a\n\n" <> function)),
      #("/p/src/chart.gleam", windows(function)),
    ])
  assert calls == ["chart.view"]
}
