//// Tests of the language server core. A test plays the editor and
//// `gleam lsp`.

import gleam/int
import gleam/list
import gleam/string
import gleamfc/compiler
import gleamfc/language_server.{type Action, ToEditor, ToGleam, WriteModule}
import gleamfc/language_server/json_value.{type JsonValue}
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
  language_server.new(read:, format:)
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
  let #(state, actions) = open("<p>\n  <b></p>")
  assert first_range(actions) == "1:5-1:6"
  // A request has the answer null.
  let request =
    "{\"id\":7,\"method\":\"textDocument/hover\",\"params\":{\"textDocument\":{\"uri\":\""
    <> file
    <> "\"},\"position\":"
    <> position(0, 1)
    <> "}}"
  let assert #(_, [ToEditor(answer)]) =
    language_server.from_editor(state, json(request))
  assert json_value.get(answer, ["result"]) == Ok(json_value.Null)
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
