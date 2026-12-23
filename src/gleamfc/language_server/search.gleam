//// Finds each place of a name, for a rename or for a list of references.
////
//// One name of a component file can be more than one name for Gleam. Thus, a
//// search can need more than one question to `gleam lsp`. It starts with the
//// name at the cursor. If an answer has a name that belongs to others, it asks
//// for these too, and it joins all answers.
////
//// If generated code needs the name, or if a file has an error, a rename stops
//// with an error message. A part of a rename is worse than no rename.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import gleamfc/language_server/json_value.{
  type JsonValue, Array, Int, Null, Object, String,
}
import gleamfc/language_server/names.{type Names, Default, Name}
import gleamfc/language_server/positions.{
  type Position, type Positions, type Range, Position, Range,
}

/// A module that has a place of the name.
pub type Module {
  /// A module that a person wrote.
  Ordinary(source: String)
  Component(file: String, positions: Positions, names: Names)
  /// The component file has an error, so it has no positions.
  Broken(file: String)
}

pub opaque type Search {
  Search(
    /// The request of the editor.
    request: JsonValue,
    kind: Kind,
    asks: List(Ask),
    asked: List(#(String, Position)),
    found: List(Found),
    /// The modules of the previous answers.
    modules: Dict(String, Module),
  )
}

type Kind {
  Rename
  References
}

/// A question to `gleam lsp`.
type Ask {
  Ask(module: String, at: Position, new_name: String, is_default: Bool)
}

type Found {
  Found(file: String, range: Range, new_text: String)
}

pub type Step {
  /// The next question. The search continues with the answer.
  Send(message: JsonValue, search: Search)
  /// The answer for the editor.
  Finish(message: JsonValue)
}

/// Starts a search for the name at a position of a generated module.
/// `request` is the message of the editor.
pub fn start(request: JsonValue, module: String, at: Position) -> Step {
  let kind = case json_value.get_string(request, ["method"]) {
    Ok("textDocument/rename") -> Rename
    _ -> References
  }
  let new_name =
    json_value.get_string(request, ["params", "newName"]) |> result.unwrap("")
  Search(
    request:,
    kind:,
    asks: [Ask(module:, at:, new_name:, is_default: False)],
    asked: [],
    found: [],
    modules: dict.new(),
  )
  |> next
}

/// Takes the answer to the last question. `module_of` finds what the module
/// at an address is.
pub fn answered(
  search: Search,
  message: JsonValue,
  module_of: fn(String) -> Module,
) -> Step {
  let assert [ask, ..asks] = search.asks
  let is_first = search.asked == []
  let search =
    Search(..search, asks:, asked: [#(ask.module, ask.at), ..search.asked])
  case json_value.get(message, ["error"]), json_value.get(message, ["result"]) {
    // The function of a default is only an addition.
    Ok(_), _ if ask.is_default -> next(search)
    Ok(error), _ -> Finish(reply(search, "error", error))
    _, Ok(Null) | _, Error(Nil) if is_first ->
      Finish(reply(search, "result", Null))
    _, Ok(result) ->
      case
        places(result)
        |> result.replace_error("Gleam gave an answer that gleamfc cannot use.")
        |> result.try(
          list.try_fold(_, search, fn(search, found) {
            add(search, ask, found, module_of)
          }),
        )
      {
        Ok(search) -> next(search)
        Error(reason) -> Finish(refuse(search.request, reason))
      }
    _, Error(Nil) -> next(search)
  }
}

/// An error message for the editor, as the answer to `request`.
pub fn refuse(request: JsonValue, reason: String) -> JsonValue {
  let id = json_value.get(request, ["id"]) |> result.unwrap(Null)
  let error = Object([#("code", Int(-32_803)), #("message", String(reason))])
  Object([#("jsonrpc", String("2.0")), #("id", id), #("error", error)])
}

/// The request of the editor that started the search.
pub fn request(search: Search) -> JsonValue {
  search.request
}

fn reply(search: Search, field: String, value: JsonValue) -> JsonValue {
  let id = json_value.get(search.request, ["id"]) |> result.unwrap(Null)
  Object([#("jsonrpc", String("2.0")), #("id", id), #(field, value)])
}

fn next(search: Search) -> Step {
  case search.asks {
    [] -> Finish(reply(search, "result", result(search)))
    [ask, ..asks] ->
      case list.contains(search.asked, #(ask.module, ask.at)) {
        True -> next(Search(..search, asks:))
        False -> Send(message: question(search, ask), search:)
      }
  }
}

/// The request of the editor, with a different place and a different name.
fn question(search: Search, ask: Ask) -> JsonValue {
  let id = json_value.get(search.request, ["id"]) |> result.unwrap(Null)
  let id =
    "gleamfc-"
    <> json_value.to_string(id)
    <> "-"
    <> int.to_string(list.length(search.asked))
  let params =
    json_value.get(search.request, ["params"])
    |> result.unwrap(Object([]))
    |> json_value.set("textDocument", Object([#("uri", String(ask.module))]))
    |> json_value.set("position", positions.to_json(ask.at))
  let params = case search.kind {
    Rename -> json_value.set(params, "newName", String(ask.new_name))
    References -> params
  }
  search.request
  |> json_value.set("id", String(id))
  |> json_value.set("params", params)
}

/// Reads the locations or the edits of an answer. An edit that is not in a
/// file, for example a new name for the file, is an error.
fn places(result: JsonValue) -> Result(List(Found), Nil) {
  let read = fn(file, value) {
    use range <- result.try(json_value.get(value, ["range"]))
    use range <- result.map(positions.range_from_json(range))
    let new_text =
      json_value.get_string(value, ["newText"]) |> result.unwrap("")
    Found(file:, range:, new_text:)
  }
  let read_all = fn(file, edits) {
    case edits {
      Array(edits) -> list.try_map(edits, read(file, _))
      _ -> Error(Nil)
    }
  }
  let all = fn(files) { result.map(files, list.flatten) }
  case
    result,
    json_value.get(result, ["documentChanges"]),
    json_value.get(result, ["changes"])
  {
    Null, _, _ -> Ok([])
    Array(items), _, _ ->
      list.try_map(items, fn(item) {
        use file <- result.try(json_value.get_string(item, ["uri"]))
        read(file, item)
      })
    _, Ok(Array(changes)), _ ->
      all(
        list.try_map(changes, fn(change) {
          use file <- result.try(
            json_value.get_string(change, ["textDocument", "uri"]),
          )
          use edits <- result.try(json_value.get(change, ["edits"]))
          read_all(file, edits)
        }),
      )
    _, _, Ok(Object(files)) ->
      all(list.try_map(files, fn(file) { read_all(file.0, file.1) }))
    _, _, _ -> Error(Nil)
  }
}

/// Adds one place of an answer, and the questions that it causes.
fn add(
  search: Search,
  ask: Ask,
  found: Found,
  module_of: fn(String) -> Module,
) -> Result(Search, String) {
  let module =
    dict.get(search.modules, found.file)
    |> result.lazy_unwrap(fn() { module_of(found.file) })
  let modules = dict.insert(search.modules, found.file, module)
  let search = Search(..search, modules:)
  let keep = fn(search: Search, place) {
    Search(..search, found: [place, ..search.found])
  }
  let is_package = string.contains(found.file, "/build/packages/")
  case module {
    Ordinary(_) if is_package && search.kind == Rename ->
      Error("gleamfc cannot rename this name, because it is in a package.")
    Ordinary(source:) -> {
      let line =
        string.split(source, "\n")
        |> list.drop(found.range.start.line)
        |> list.first
        |> result.unwrap("")
      Ok(keep(search, without_module(found, positions.part(line, found.range))))
    }
    Broken(_) if search.kind == References || ask.is_default -> Ok(search)
    Broken(file) ->
      Error("Correct the error in " <> short(file) <> " before you rename.")
    Component(file:, positions:, names:) -> {
      let search = case ask.is_default {
        True -> search
        False -> add_linked(search, ask, found, names)
      }
      let old = positions.generated_name_at(positions, found.range)
      let found = without_module(found, old)
      case positions.exact_range(positions, found.range) {
        Ok(range) -> Ok(keep(search, Found(..found, file:, range:)))
        Error(Nil) -> {
          let can_drop =
            search.kind == References
            || ask.is_default
            || names.is_copy(names, positions, found.range)
          use <- bool.guard(can_drop, Ok(search))
          Error(
            "gleamfc cannot rename this name. It comes from Gleam, or the code that gleamfc generates for "
            <> short(file)
            <> " needs it.",
          )
        }
      }
    }
  }
}

/// For `route.Issues` in a constant, Gleam replaces also the module name. This
/// takes the module name out of the range. `old` is the text of the range.
fn without_module(found: Found, old: String) -> Found {
  case string.split(old, ".") {
    [module, _] if module != "" -> {
      let Range(start:, end:) = found.range
      let character = start.character + string.length(module) + 1
      Found(..found, range: Range(Position(..start, character:), end))
    }
    _ -> found
  }
}

fn add_linked(search: Search, ask: Ask, found: Found, names: Names) -> Search {
  let asks =
    names.linked(names, found.range.start)
    |> list.filter_map(fn(place) {
      let new = Ask(..ask, module: found.file, at: place.at)
      case place, search.kind {
        Name(_), _ -> Ok(new)
        Default(rename:, ..), Rename ->
          Ok(Ask(..new, new_name: rename(ask.new_name), is_default: True))
        Default(..), References -> Error(Nil)
      }
    })
  // This answer already has each place of the definition at the range.
  let asked = case asks {
    [] -> search.asked
    _ -> [#(found.file, found.range.start), ..search.asked]
  }
  Search(..search, asked:, asks: list.append(search.asks, asks))
}

/// The path of a file from its `src` or `test` directory.
fn short(file: String) -> String {
  case list.reverse(string.split(file, "/src/")) {
    [path, _, ..] -> "src/" <> path
    _ -> string.split(file, "/") |> list.last |> result.unwrap(file)
  }
}

fn result(search: Search) -> JsonValue {
  let found = list.reverse(search.found) |> list.unique
  case search.kind {
    References ->
      Array(
        list.map(found, fn(found) {
          Object([
            #("uri", String(found.file)),
            #("range", positions.range_to_json(found.range)),
          ])
        }),
      )
    Rename -> {
      let found = list.append(found, closing_tags(search, found)) |> list.unique
      let files = list.map(found, fn(found) { found.file }) |> list.unique
      let changes =
        list.map(files, fn(file) {
          let edits =
            list.filter(found, fn(found) { found.file == file })
            |> list.map(fn(found) {
              Object([
                #("range", positions.range_to_json(found.range)),
                #("newText", String(found.new_text)),
              ])
            })
          #(file, Array(edits))
        })
      Object([#("changes", Object(changes))])
    }
  }
}

/// The closing tags have no generated code, so `gleam lsp` does not know them.
fn closing_tags(search: Search, found: List(Found)) -> List(Found) {
  use module <- list.flat_map(dict.values(search.modules))
  case module {
    Component(file:, positions:, ..) ->
      list.filter(found, fn(found) { found.file == file })
      |> list.flat_map(fn(found) {
        positions.in_closing_tags(positions, found.range)
        |> list.map(fn(range) { Found(..found, range:) })
      })
    _ -> []
  }
}

/// The answer to a request that asks if a rename is possible: the range of the
/// name at the cursor in the component file.
pub fn prepared(
  positions: Positions,
  at: Position,
  result: JsonValue,
) -> JsonValue {
  let range = {
    let range = json_value.get(result, ["range"]) |> result.unwrap(result)
    use range <- result.try(positions.range_from_json(range))
    use range <- result.try(positions.exact_range(positions, range))
    // For a closing tag, Gleam knows only the opening tag.
    case range.start.line == at.line && range.start.character <= at.character {
      True if range.end.character >= at.character -> Ok(range)
      _ -> Error(Nil)
    }
  }
  case range |> result.lazy_or(fn() { positions.word(positions, at) }) {
    Ok(range) -> positions.range_to_json(range)
    Error(Nil) -> Null
  }
}
