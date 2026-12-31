//// Changes the code actions of `gleam lsp` so that they edit the component
//// file, for example "Import `gleam/int`" or "Add missing patterns".
////
//// An action is a list of edits in the generated module. The editor gets an
//// action only if each of its edits has a place in a component file. A part of
//// an action is worse than no action. Three kinds of edits have no place in
//// the generated module that comes from the component file, so they get one:
////
//// - A new import goes to the start of the script.
//// - A new function, type, or constant goes to the end of the script.
//// - A new pattern of a `case` becomes an `{:is}` in the `{#case}` block.

import gleam/bool
import gleam/list
import gleam/order.{Lt}
import gleam/result
import gleam/string
import gleamfc/language_server/json_value.{
  type JsonValue, Array, Null, Object, String,
}
import gleamfc/language_server/names
import gleamfc/language_server/positions.{
  type Position, type Positions, type Range, Position, Range,
}
import gleamfc/language_server/search.{type Module, Broken, Component, Ordinary}
import gleamfc/language_server/tokens.{type Token, Token}
import gleamfc/sfc
import gleamfc/sourcemap

pub type Edit {
  Edit(range: Range, text: String)
}

/// An edit with its place in the component file, or a text for the script.
type Moved {
  Placed(Edit)
  Import(String)
  Definition(String)
}

/// Changes the answer of Gleam. `module_of` finds what the module at an
/// address is. `is_correct` compiles the new text of a component file.
pub fn changed(
  result: JsonValue,
  module_of: fn(String) -> Module,
  is_correct: fn(String, String) -> Bool,
) -> JsonValue {
  case result {
    Array(actions) -> {
      // Most actions change the same file, so prepare each module one time.
      let modules =
        list.flat_map(actions, files)
        |> list.map(fn(file) { file.0 })
        |> list.unique
        |> list.map(fn(uri) { #(uri, prepare(module_of(uri))) })
      list.filter_map(actions, action(_, modules, is_correct)) |> Array
    }
    _ -> Null
  }
}

/// A module with the texts that each action needs.
type Prepared {
  Prepared(module: Module, source: String, generated: String)
}

fn prepare(module: Module) -> Prepared {
  case module {
    Component(positions:, ..) ->
      Prepared(
        module:,
        source: positions.source_text(positions),
        generated: positions.generated_code(positions),
      )
    _ -> Prepared(module:, source: "", generated: "")
  }
}

/// The files that an action changes, with the edits.
fn files(action: JsonValue) -> List(#(String, JsonValue)) {
  case json_value.get(action, ["edit", "changes"]) {
    Ok(Object(files)) -> files
    _ -> []
  }
}

fn action(
  action: JsonValue,
  modules: List(#(String, Prepared)),
  is_correct: fn(String, String) -> Bool,
) -> Result(JsonValue, Nil) {
  let has_command = json_value.get(action, ["command"]) != Error(Nil)
  use <- bool.guard(has_command, Error(Nil))
  use edit <- result.try(json_value.get(action, ["edit"]))
  use edit <- result.map(
    case
      json_value.get(edit, ["changes"]),
      json_value.get(edit, ["documentChanges"])
    {
      Ok(Object(files)), Error(Nil) -> {
        use files <- result.map(
          list.try_map(files, file(_, modules, is_correct)),
        )
        Object([#("changes", Object(files))])
      }
      // An action that makes a new module has no other edits.
      _, Ok(Array(changes)) -> {
        let creates = fn(change) {
          json_value.get_string(change, ["kind"]) == Ok("create")
        }
        case list.all(changes, creates) {
          True -> Ok(edit)
          False -> Error(Nil)
        }
      }
      _, _ -> Error(Nil)
    },
  )
  json_value.set(action, "edit", edit) |> json_value.delete("diagnostics")
}

fn file(
  file: #(String, JsonValue),
  modules: List(#(String, Prepared)),
  is_correct: fn(String, String) -> Bool,
) -> Result(#(String, JsonValue), Nil) {
  use prepared <- result.try(list.key_find(modules, file.0))
  case prepared.module {
    Ordinary(_) -> Ok(file)
    Broken(_) -> Error(Nil)
    Component(file: path, positions:, names:) -> {
      use edits <- result.try(case file.1 {
        Array(edits) -> list.try_map(edits, from_json)
        _ -> Error(Nil)
      })
      // A new name for a parameter also changes the argument of each call.
      let is_argument = fn(edit: Edit) {
        names.linked(names, edit.range.start) != []
      }
      use <- bool.guard(list.any(edits, is_argument), Error(Nil))
      use moved <- result.try(
        list.try_map(edits, moved(positions, prepared, _)),
      )
      let source = prepared.source
      let edits = placed(script_place(source), moved)
      let new = apply(source, edits)
      // An edit of the script cannot make an error that gleamfc reports.
      let is_in_script =
        list.all(edits, fn(edit) {
          positions.is_script_line(positions, edit.range.start.line)
        })
      case new != source && { is_in_script || is_correct(path, new) } {
        True -> Ok(#(path, Array(list.map(edits, to_json))))
        False -> Error(Nil)
      }
    }
  }
}

/// The text of a file after some edits.
pub fn applied(source: String, edits: List(JsonValue)) -> String {
  apply(source, list.filter_map(edits, from_json))
}

fn from_json(edit: JsonValue) -> Result(Edit, Nil) {
  use range <- result.try(json_value.get(edit, ["range"]))
  use range <- result.try(positions.range_from_json(range))
  use text <- result.map(json_value.get_string(edit, ["newText"]))
  Edit(range:, text:)
}

pub fn to_json(edit: Edit) -> JsonValue {
  Object([
    #("range", positions.range_to_json(edit.range)),
    #("newText", String(edit.text)),
  ])
}

/// The edits that add an import to the script of a component file. The markup
/// can have an error.
pub fn import_edits(source: String, module: String) -> List(JsonValue) {
  importer(source)(module)
}

/// The edits that add a function or a type at the end of the script.
pub fn definition_edits(source: String, code: String) -> List(JsonValue) {
  placed(script_place(source), [Definition(code)]) |> list.map(to_json)
}

/// The same as `import_edits`, for many modules. It reads the source one time.
pub fn importer(source: String) -> fn(String) -> List(JsonValue) {
  let place = script_place(source)
  fn(module) {
    placed(place, [Import("import " <> module)]) |> list.map(to_json)
  }
}

// PLACES ----------------------------------------------------------------------

fn moved(
  positions: Positions,
  prepared: Prepared,
  edit: Edit,
) -> Result(Moved, Nil) {
  let Edit(range:, text:) = edit
  // These names are only in generated code.
  use <- bool.guard(string.contains(text, "gleamfc_"), Error(Nil))
  let is_new = range.start == range.end
  let trimmed = string.trim(text)
  use <- bool.guard(is_new && is_import(trimmed), Ok(Import(trimmed)))
  use <- result.lazy_or(
    positions.verbatim_range(
      positions,
      range,
      prepared.source,
      prepared.generated,
    )
    |> result.map(fn(range) { Placed(Edit(range:, text:)) }),
  )
  use <- bool.guard(!is_new, Error(Nil))
  case is_definition(trimmed) {
    True -> Ok(Definition(trimmed))
    False -> branches(positions, prepared, range.start, trimmed)
  }
}

fn is_import(text: String) -> Bool {
  string.starts_with(text, "import ") && !string.contains(text, "\n")
}

fn is_definition(text: String) -> Bool {
  ["fn ", "pub ", "const ", "type "]
  |> list.any(string.starts_with(text, _))
}

/// The places in a component file for new code.
type ScriptPlace {
  NoScript
  EmptyScript(start: Position, end: Position)
  /// The start and the end of the code, without the white space around it.
  Script(body: String, first: Position, last: Position)
}

fn script_place(source: String) -> ScriptPlace {
  case sfc.only_block(source, "script") {
    Error(Nil) -> NoScript
    Ok(block) -> {
      let line = string.split(source, "\n") |> list.drop(block.line - 1)
      let line = list.first(line) |> result.unwrap("")
      let start = positions.from_column(line, block.line, block.column)
      let body = string.trim_start(block.content)
      let lead = positions.white_space(block.content)
      let first = after(start, lead)
      case body {
        "" -> EmptyScript(start, after(start, block.content))
        _ -> Script(body, first, after(first, string.trim_end(body)))
      }
    }
  }
}

/// Gives the new texts for the script a place, and joins them with the other
/// edits.
fn placed(place: ScriptPlace, moved: List(Moved)) -> List(Edit) {
  let edits =
    list.filter_map(moved, fn(item) {
      case item {
        Placed(edit) -> Ok(edit)
        _ -> Error(Nil)
      }
    })
  let imports =
    list.filter_map(moved, fn(item) {
      case item {
        Import(text) -> Ok(text)
        _ -> Error(Nil)
      }
    })
    |> string.join("\n")
  let definitions =
    list.filter_map(moved, fn(item) {
      case item {
        Definition(text) -> Ok(text)
        _ -> Error(Nil)
      }
    })
    |> string.join("\n\n")
  use <- bool.guard(imports == "" && definitions == "", edits)
  let both =
    list.filter([imports, definitions], fn(text) { text != "" })
    |> string.join("\n\n")
  let new = fn(start, end, text) { Edit(Range(start, end), text) }
  let start = Position(0, 0)
  let script = case place {
    NoScript -> [new(start, start, "<script>\n" <> both <> "\n</script>\n\n")]
    EmptyScript(start:, end:) -> [new(start, end, "\n" <> both <> "\n")]
    Script(body:, first:, last:) -> [
      new(first, first, case imports {
        "" -> ""
        _ -> imports <> "\n" <> separator(body)
      }),
      new(last, last, case definitions {
        "" -> ""
        _ -> "\n\n" <> definitions
      }),
    ]
  }
  list.append(edits, list.filter(script, fn(edit) { edit.text != "" }))
}

/// An empty line between a new import and a script that starts with other code.
fn separator(body: String) -> String {
  case string.starts_with(body, "import ") {
    True -> ""
    False -> "\n"
  }
}

/// The position after a text that starts at a position.
fn after(start: Position, text: String) -> Position {
  let lines = string.split(text, "\n")
  let last = list.last(lines) |> result.unwrap("") |> positions.utf16_length
  case list.length(lines) {
    1 -> Position(..start, character: start.character + last)
    count -> Position(start.line + count - 1, last)
  }
}

/// The text of a file after the edits.
pub fn apply(source: String, edits: List(Edit)) -> String {
  let edits =
    list.sort(edits, fn(a, b) {
      positions.compare_positions(a.range.start, b.range.start)
    })
  use text, edit <- list.fold_right(edits, source)
  let #(before, _) = positions.split_at(text, edit.range.start)
  let #(_, rest) = positions.split_at(text, edit.range.end)
  before <> edit.text <> rest
}

// PATTERNS --------------------------------------------------------------------

/// Changes new patterns, for example `Closed -> todo`, to `{:is Closed}`
/// before the end of the block.
fn branches(
  positions: Positions,
  prepared: Prepared,
  at: Position,
  text: String,
) -> Result(Moved, Nil) {
  use patterns <- result.try(
    string.split(text, "\n")
    |> list.try_map(fn(line) {
      let line = string.trim(line)
      case string.ends_with(line, " -> todo") {
        True -> Ok("{:is " <> string.drop_end(line, 8) <> "}")
        False -> Error(Nil)
      }
    }),
  )
  use header <- result.try(
    tokens.tokens(prepared.generated)
    |> list.take_while(fn(token) {
      positions.compare_positions(token.at, at) == Lt
    })
    |> list.reverse
    |> before_block(0),
  )
  use header <- result.try(positions.source(positions, header))
  let source = sourcemap.blank_blocks(prepared.source)
  let #(_, rest) = positions.split_at(source, header)
  use length <- result.map(end_of_case(string.split(rest, "{"), 0, 0))
  let end = after(header, string.slice(rest, 0, length))
  let line =
    string.split(source, "\n")
    |> list.drop(end.line)
    |> list.first
    |> result.unwrap("")
  let is_first = string.starts_with(string.trim_start(line), "{/case}")
  let edit = case is_first && !string.contains(line, "{#case") {
    False -> Edit(Range(end, end), string.concat(patterns))
    True -> {
      let start = Position(end.line, 0)
      let indent = indent_of_branches(source, header.line, end.line)
      let lines = list.map(patterns, fn(text) { indent <> text <> "\n" })
      Edit(Range(start, start), string.concat(lines))
    }
  }
  Placed(edit)
}

/// The place of the last token before the block that has the end of the
/// tokens in it. The tokens are in reverse order.
fn before_block(tokens: List(Token), depth: Int) -> Result(Position, Nil) {
  case tokens {
    [Token("{", _), Token(_, at), ..] if depth == 0 -> Ok(at)
    [Token("{", _), ..rest] -> before_block(rest, depth - 1)
    [Token("}", _), ..rest] -> before_block(rest, depth + 1)
    [_, ..rest] -> before_block(rest, depth)
    [] -> Error(Nil)
  }
}

/// The number of characters before the `{/case}` of a block. `parts` is the
/// text after the start of the block, split at each `{`.
fn end_of_case(
  parts: List(String),
  depth: Int,
  length: Int,
) -> Result(Int, Nil) {
  case parts {
    [first, "/case}" <> _, ..] if depth == 0 -> Ok(length + string.length(first))
    [first, next, ..rest] -> {
      let depth = case next {
        "#case" <> _ -> depth + 1
        "/case}" <> _ -> depth - 1
        _ -> depth
      }
      end_of_case([next, ..rest], depth, length + string.length(first) + 1)
    }
    _ -> Error(Nil)
  }
}

/// The white space before the first `{:is` that starts a line of the block.
fn indent_of_branches(source: String, from: Int, to: Int) -> String {
  let lines = string.split(source, "\n") |> list.drop(from)
  let indent = fn(line) {
    string.drop_end(line, string.length(string.trim_start(line)))
  }
  list.take(lines, to - from)
  |> list.find(fn(line) { string.starts_with(string.trim_start(line), "{:is") })
  |> result.lazy_or(fn() { list.drop(lines, to - from) |> list.first })
  |> result.map(indent)
  |> result.unwrap("")
}
