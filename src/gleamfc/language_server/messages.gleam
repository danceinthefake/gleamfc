//// Adds the messages that the markup uses and the script does not have yet,
//// for example for `on:input={DraftChanged}` before `Msg` has `DraftChanged`.
////
//// Gleam knows the fields of a missing message only if the view has the type
//// `Element(Msg)`, and a generated view has no return type. Thus, Gleam gets a
//// trial module with these types.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/codegen.{type View}
import gleamfc/cursor
import gleamfc/language_server/actions.{Edit}
import gleamfc/language_server/imports
import gleamfc/language_server/json_value.{type JsonValue, Array, Object}
import gleamfc/language_server/new_value.{Branch}
import gleamfc/language_server/positions.{
  type Position, type Range, Position, Range,
}
import gleamfc/sfc
import gleamfc/text

/// A constructor that Gleam does not know, with its place in the generated
/// module.
pub type Missing {
  Missing(
    name: String,
    /// The module in `state.Saved`.
    module: Option(String),
    at: Range,
  )
}

/// Reads an error of Gleam about a constructor.
pub fn missing(message: String, at: Range) -> Result(Missing, Nil) {
  case imports.missing(message) {
    Ok(imports.Constructor(name)) -> Ok(Missing(name:, module: None, at:))
    Ok(imports.Type(_)) -> Error(Nil)
    Error(Nil) -> {
      // Gleam breaks a long sentence into lines.
      let message = string.replace(message, "\n", " ")
      use #(_, rest) <- result.try(string.split_once(message, "The module `"))
      use #(module, rest) <- result.try(string.split_once(
        rest,
        "` does not have a `",
      ))
      use #(name, _) <- result.try(string.split_once(rest, "`"))
      case text.is_name(name) {
        True -> Error(Nil)
        False -> Ok(Missing(name:, module: Some(module), at:))
      }
    }
  }
}

/// The place of the type `Msg`.
pub type Owner {
  Script
  /// The script gets the type.
  NewType
  /// The script imports a Gleam module with the type.
  Module(name: String, alias: String, source: String)
}

/// Finds the type for the messages of a component file. `read` gives the text
/// of an ordinary Gleam module of the project. The result is an error if it is
/// not clear which type is correct.
pub fn owner(
  source: String,
  read: fn(String) -> Result(String, Nil),
) -> Result(Owner, Nil) {
  let code = script(source).text
  use <- bool.guard(string.contains(code, type_head), Ok(Script))
  let modules =
    list.unique(codegen.imports(code))
    |> list.filter_map(fn(import_) {
      let #(name, alias) = import_
      use source <- result.try(read(name))
      let source = string.replace(source, "\r\n", "\n")
      case string.contains(source, "pub " <> type_head) {
        True -> Ok(Module(name:, alias:, source:))
        False -> Error(Nil)
      }
    })
  case modules {
    [Module(alias: "_" <> _, ..)] -> Error(Nil)
    [module] -> Ok(module)
    [] ->
      case string.contains(code, "type Msg") {
        True -> Error(Nil)
        False -> Ok(NewType)
      }
    _ -> Error(Nil)
  }
}

const type_head = "type Msg {"

// THE QUESTION FOR GLEAM ------------------------------------------------------

/// The trial module, and the places of the missing constructors in it.
pub type Trial {
  Trial(module: String, missing: List(Missing))
}

/// Makes the trial module from the generated module.
pub fn trial(
  owner: Owner,
  module: String,
  views: List(View),
  missing: List(Missing),
) -> Trial {
  let #(new_type, message_type) = case owner {
    Script -> #("", "Msg")
    NewType -> #("\npub type Msg {\n  GleamfcMessage\n}\n", "Msg")
    Module(alias:, ..) -> #("", alias <> ".Msg")
  }
  // At the end, the new code does not move the lines of the other code.
  let module =
    module <> "\nimport lustre/element as gleamfc_trial\n" <> new_type
  let names =
    list.filter(views, fn(view) {
      // The caller of such a view selects the type of the messages.
      !list.contains(codegen.names_in(view.args), "msg")
    })
    |> list.flat_map(fn(view) {
      [view.name, codegen.function_name(view.name, [view.name])]
    })
  use trial, name <- list.fold(names, Trial(module:, missing:))
  with_type(trial, name, message_type)
}

/// Gives the type `Element(Msg)` to a view.
fn with_type(trial: Trial, name: String, message_type: String) -> Trial {
  let head = "fn " <> name <> "("
  let parts = {
    use #(before, after) <- result.try(string.split_once(trial.module, head))
    use #(arguments, body) <- result.map(string.split_once(after, ") {"))
    #(before <> head <> arguments <> ")", " {" <> body)
  }
  case parts {
    Error(Nil) -> trial
    Ok(#(before, after)) -> {
      let new = " -> gleamfc_trial.Element(" <> message_type <> ")"
      let place = positions.after(Position(0, 0), before)
      let moved = fn(at: Position) {
        case at.line == place.line && at.character >= place.character {
          True -> Position(..at, character: at.character + string.length(new))
          False -> at
        }
      }
      let missing = {
        use missing <- list.map(trial.missing)
        let Range(start:, end:) = missing.at
        Missing(..missing, at: Range(moved(start), moved(end)))
      }
      Trial(module: before <> new <> after, missing:)
    }
  }
}

/// True for the action of Gleam that adds a message to the type only.
pub fn is_generated_variant(action: JsonValue) -> Bool {
  let title =
    json_value.get_string(action, ["title"])
    |> result.unwrap("")
    |> string.split("`")
  case title {
    ["Generate ", name, " variant"] ->
      name == "Msg" || string.ends_with(name, ".Msg")
    _ -> False
  }
}

/// Reads the code of a new message, for example `DraftChanged(String)`, in the
/// actions that Gleam gives for the trial module. `source` is the text of the
/// component file.
pub fn variant(
  owner: Owner,
  source: String,
  name: String,
  actions: JsonValue,
) -> Result(String, Nil) {
  use action <- result.try(case actions {
    Array(actions) -> list.find(actions, is_generated_variant)
    _ -> Error(Nil)
  })
  let files = case json_value.get(action, ["edit", "changes"]) {
    Ok(Object(files)) -> files
    _ -> []
  }
  // Gleam can also add an import, and that edit has another form.
  use text <- result.try(
    list.flat_map(files, fn(file) {
      case file.1 {
        Array(edits) -> edits
        _ -> []
      }
    })
    |> list.filter_map(json_value.get_string(_, ["newText"]))
    |> list.find(string.starts_with(_, "  " <> name)),
  )
  let text = string.trim(text)
  let is_known = !string.contains(text, "gleamfc_") && !has_type_variable(text)
  use <- bool.guard(!is_known, Error(Nil))
  case owner {
    Script | NewType -> Ok(text)
    Module(name: module, source: module_source, ..) -> {
      let from = script(source).text
      let find = fn(alias, name) {
        type_in_module(alias, name, from, module, module_source)
      }
      codegen.names_in(text)
      |> list.drop(1)
      |> types_in_module(find)
      |> result.map(fn(types) { name <> string.concat(types) })
    }
  }
}

/// Changes the types in some code for a different module. Gleam wrote them for
/// the component file, which can have other imports.
fn types_in_module(
  parts: List(String),
  find: fn(Option(String), String) -> Result(String, Nil),
) -> Result(List(String), Nil) {
  let #(type_, rest) = case parts {
    [alias, ".", name, ..rest] -> #(find(Some(alias), name), rest)
    [part, ..rest] ->
      // A label and a sign stay as they are.
      case string.lowercase(part) == part {
        True -> #(Ok(part), rest)
        False -> #(find(None, part), rest)
      }
    [] -> #(Error(Nil), [])
  }
  use <- bool.guard(parts == [], Ok([]))
  use type_ <- result.try(type_)
  use rest <- result.map(types_in_module(rest, find))
  [type_, ..rest]
}

/// The code for a type of the script `from` in the module `to`. The result is
/// an error if that module does not import the type.
fn type_in_module(
  alias: Option(String),
  name: String,
  from: String,
  to: String,
  to_source: String,
) -> Result(String, Nil) {
  let origin = case alias {
    Some(alias) ->
      codegen.imports(from)
      |> list.find(fn(import_) { import_.1 == alias })
      |> result.map(fn(import_) { import_.0 })
    None -> module_of_type(from, name)
  }
  case origin {
    Error(Nil) ->
      case alias == None && list.contains(prelude_types, name) {
        True -> Ok(name)
        False -> Error(Nil)
      }
    Ok(origin) if origin == to -> Ok(name)
    Ok(origin) -> {
      use <- bool.guard(module_of_type(to_source, name) == Ok(origin), Ok(name))
      use #(_, alias) <- result.map(
        list.find(codegen.imports(to_source), fn(import_) {
          import_.0 == origin
        }),
      )
      alias <> "." <> name
    }
  }
}

/// The module in `import module.{type Name}`.
fn module_of_type(code: String, name: String) -> Result(String, Nil) {
  string.split("\n" <> code, "\nimport ")
  |> list.drop(1)
  |> list.find_map(fn(rest) {
    use #(module, rest) <- result.try(string.split_once(rest, ".{"))
    use #(items, _) <- result.try(string.split_once(rest, "}"))
    let has_type =
      string.split(items, ",")
      |> list.any(fn(item) { string.trim(item) == "type " <> name })
    case has_type && !string.contains(module, "\n") {
      True -> Ok(module)
      False -> Error(Nil)
    }
  })
}

const prelude_types = [
  "BitArray", "Bool", "Float", "Int", "List", "Nil", "Result", "String",
  "UtfCodepoint",
]

/// True if Gleam does not know one of the types, as in `Sent(a)`.
fn has_type_variable(variant: String) -> Bool {
  let parts = list.append(codegen.names_in(variant), [""])
  use #(name, next) <- list.any(list.window_by_2(parts))
  let is_module_or_label =
    string.starts_with(next, ".") || string.starts_with(next, ":")
  text.is_name(name) && name != "fn" && !is_module_or_label
}

// THE CHANGE ------------------------------------------------------------------

/// The edits of the component file, and the edits of the module with `Msg`.
pub type Change {
  Change(component: List(JsonValue), module: List(JsonValue))
}

/// Adds the messages to `Msg` and to `update`. `imported` has the names that a
/// component file must import from the module.
pub fn change(
  owner: Owner,
  source: String,
  variants: List(String),
  imported: List(String),
) -> Result(Change, Nil) {
  let source = string.replace(source, "\r\n", "\n")
  let lines = list.map(variants, fn(variant) { "  " <> variant <> "\n" })
  case owner {
    NewType -> {
      let code =
        "pub "
        <> type_head
        <> "\n"
        <> string.concat(lines)
        <> "}"
        <> new_update(script(source).text, variants)
      Ok(Change(actions.definition_edits(source, code), []))
    }
    Script -> {
      use edits <- result.map(type_and_update(script(source), variants, lines))
      Change(edits, [])
    }
    Module(name:, source: module, ..) -> {
      let code = Code(module, Position(0, 0))
      use edits <- result.try(type_and_update(code, variants, lines))
      use imports <- result.map(case imported {
        [] -> Ok([])
        _ -> imports.constructor_edits(source, name, imported)
      })
      Change(imports, edits)
    }
  }
}

/// The function `update`, if the script has a `Model` and no such function.
fn new_update(code: String, variants: List(String)) -> String {
  let has_model = string.contains(code, "type Model {")
  use <- bool.guard(!has_model || string.contains(code, "fn update("), "")
  let signature = "model: Model, msg: Msg) -> Model"
  let branches =
    list.map(variants, fn(variant) {
      let #(name, types) = name_and_types(variant)
      branch(code, signature, name, types, "    ")
    })
  "\n\npub fn update("
  <> signature
  <> " {\n  case msg {\n"
  <> string.concat(branches)
  <> "  }\n}"
}

fn type_and_update(
  code: Code,
  variants: List(String),
  lines: List(String),
) -> Result(List(JsonValue), Nil) {
  use #(before, _) <- result.try(string.split_once(code.text, type_head))
  use block <- result.map(block(code.text, before <> type_head))
  let edit = insert(code, block, lines)
  case branches(code, variants) {
    Ok(branches) -> [edit, branches]
    Error(Nil) -> [edit]
  }
}

/// The edit that adds a branch to `update` for each message.
fn branches(code: Code, variants: List(String)) -> Result(JsonValue, Nil) {
  let head = "fn update("
  use #(before, after) <- result.try(string.split_once(code.text, head))
  use #(signature, _) <- result.try(string.split_once(after, "{"))
  let before = before <> head <> signature <> "{"
  use #(arguments, _) <- result.try(string.split_once(signature, ": Msg"))
  use name <- result.try(list.last(codegen.names_in(arguments)))
  let case_ = "case " <> name <> " {"
  use function <- result.try(block(code.text, before))
  use #(start, _) <- result.try(string.split_once(function.body, case_))
  use block <- result.try(block(code.text, before <> start <> case_))
  let indent = block.indent <> "  "
  let patterns =
    string.split(block.body, "\n")
    |> list.filter(string.starts_with(_, indent))
    |> list.map(text.drop_start(_, string.length(indent)))
  let has_branch = fn(name) {
    use pattern <- list.any(patterns)
    string.starts_with(pattern, name <> " ")
    || string.starts_with(pattern, name <> "(")
  }
  // After `_ ->`, Gleam never uses a new branch.
  use <- bool.guard(
    !block.has_own_line || list.any(patterns, is_catch_all),
    Error(Nil),
  )
  let lines =
    list.filter_map(variants, fn(variant) {
      let #(name, types) = name_and_types(variant)
      use <- bool.guard(has_branch(name), Error(Nil))
      Ok(branch(code.text, signature, name, types, indent))
    })
  case lines {
    [] -> Error(Nil)
    _ -> Ok(insert(code, block, lines))
  }
}

fn is_catch_all(line: String) -> Bool {
  case string.split_once(line, " ->") {
    Ok(#(pattern, _)) ->
      text.is_name(pattern)
      || string.starts_with(pattern, "_")
      && !string.contains(pattern, " ")
    Error(Nil) -> False
  }
}

/// The lines of a branch. Its code is `todo` if the person must write it.
fn branch(
  source: String,
  signature: String,
  name: String,
  types: List(String),
  indent: String,
) -> String {
  let new_value = case types {
    [type_] -> new_value.branch(source, signature, name, type_)
    _ -> Error(Nil)
  }
  let #(fields, body) = case new_value {
    Ok(Branch(field:, code:)) -> #([field], code)
    Error(Nil) -> #(list.map(types, fn(_) { "_" }), "todo")
  }
  let pattern = case fields {
    [] -> name
    _ -> name <> "(" <> string.join(fields, ", ") <> ")"
  }
  let line = indent <> pattern <> " -> " <> body
  // `gleam format` breaks a longer line at the arrow.
  case string.length(line) > 80 {
    True -> indent <> pattern <> " ->\n" <> indent <> "  " <> body <> "\n"
    False -> line <> "\n"
  }
}

/// The name of a message, and the types of its values without the labels.
fn name_and_types(variant: String) -> #(String, List(String)) {
  case string.split_once(variant, "(") {
    Error(Nil) -> #(variant, [])
    Ok(#(name, fields)) -> {
      let types =
        text.split_top_level(string.drop_end(fields, 1), ",")
        |> list.map(fn(field) {
          let field = string.trim(field)
          case string.split_once(field, ": ") {
            Ok(#(_, type_)) -> type_
            Error(Nil) -> field
          }
        })
      #(name, types)
    }
  }
}

// GLEAM CODE ------------------------------------------------------------------

/// The code of a script or of a module, and its start in the file.
type Code {
  Code(text: String, start: Position)
}

fn script(source: String) -> Code {
  let source = string.replace(source, "\r\n", "\n")
  case sfc.only_block(source, "script") {
    Error(Nil) -> Code("", Position(0, 0))
    Ok(block) -> {
      let line = string.split(source, "\n") |> list.drop(block.line - 1)
      let line = list.first(line) |> result.unwrap("")
      let start = positions.from_column(line, block.line, block.column)
      Code(text: block.content, start:)
    }
  }
}

/// The code between two braces.
type Block {
  Block(
    /// The code of the file before the place for new lines.
    before: String,
    body: String,
    /// True if the closing brace is the first character of its line.
    has_own_line: Bool,
    /// The white space before the closing brace.
    indent: String,
  )
}

/// Reads the block that starts after `before`.
fn block(code: String, before: String) -> Result(Block, Nil) {
  let start = cursor.new(text.drop_start(code, string.length(before)), 1, 1)
  use #(_, end) <- result.map(cursor.take_expression(start))
  let body = cursor.text_between(start, end) |> string.drop_end(1)
  let last = string.split(body, "\n") |> list.last |> result.unwrap("")
  case string.trim(last) == "" && string.contains(body, "\n") {
    True -> {
      let body = string.drop_end(body, string.length(last))
      Block(before: before <> body, body:, has_own_line: True, indent: last)
    }
    False ->
      Block(before: before <> body, body:, has_own_line: False, indent: "")
  }
}

fn insert(code: Code, block: Block, lines: List(String)) -> JsonValue {
  let at = positions.after(code.start, block.before)
  let text = case block.has_own_line {
    True -> string.concat(lines)
    False -> "\n" <> string.concat(lines)
  }
  actions.to_json(Edit(Range(at, at), text))
}
