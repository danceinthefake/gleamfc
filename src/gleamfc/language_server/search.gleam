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
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/language_server/json_value.{
  type JsonValue, Array, Int, Null, Object, String,
}
import gleamfc/language_server/names.{type Names, Default, Name}
import gleamfc/language_server/positions.{
  type Position, type Positions, type Range, Position, Range,
}
import gleamfc/language_server/tokens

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
    /// The places of the answers in the modules that Gleam knows. A place that
    /// is only in generated code is here too.
    places: List(Found),
    /// The places that Gleam omitted, if the search has looked for them. A
    /// place is a part of the result after Gleam gives its definition.
    checks: Option(List(Check)),
    /// The place of the cursor, if it is in a guard and Gleam gave no answer
    /// there. The next answer has the definition of the name.
    start: Option(Check),
    /// The number of questions.
    count: Int,
    /// The modules of the previous answers.
    modules: Dict(String, Module),
    old_name: String,
    /// The module with the import, if the name is the name of a module.
    is_module: Bool,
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

/// A place in a guard that can be a use of the name.
type Check {
  Check(module: String, use_: tokens.Use)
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
/// `request` is the message of the editor, and `positions` belongs to the
/// component file.
pub fn start(
  request: JsonValue,
  module: String,
  positions: Positions,
  at: Position,
) -> Step {
  let old_name =
    positions.generated_word(positions, at)
    |> result.map(positions.generated_name_at(positions, _))
    |> result.unwrap("")
  use <- bool.lazy_guard(has_no_name(positions, at), fn() {
    let id = json_value.get(request, ["id"]) |> result.unwrap(Null)
    Finish(
      Object([#("jsonrpc", String("2.0")), #("id", id), #("result", Null)]),
    )
  })
  let #(at, is_module) = module_place(positions, at, old_name)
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
    places: [],
    checks: None,
    start: None,
    count: 0,
    modules: dict.new(),
    old_name:,
    is_module:,
  )
  |> next
}

/// For the name of a module, this gives its place in the import. For a module
/// name before a type alias, Gleam finds the module of the original type, but
/// at the import it finds the correct one.
fn module_place(
  positions: Positions,
  at: Position,
  name: String,
) -> #(Position, Bool) {
  let code = positions.generated_code(positions)
  let place = tokens.import_name(code, name)
  let is_before_type =
    tokens.before_types(code, name)
    |> list.any(fn(range) { tokens.touches(range, Range(at, at)) })
  let is_import = case place {
    Ok(start) ->
      start.line == at.line
      && tokens.touches(name_range(start, name), Range(at, at))
    Error(Nil) -> False
  }
  case place {
    Ok(start) if is_before_type || is_import -> #(start, True)
    _ -> #(at, False)
  }
}

/// Takes the answer to the last question. `module_of` finds what the module
/// at an address is.
pub fn answered(
  search: Search,
  message: JsonValue,
  module_of: fn(String) -> Module,
) -> Step {
  case search.start, search.asks, search.checks {
    Some(check), _, _ ->
      Search(..search, start: None) |> started(check, message, module_of)
    _, [ask, ..asks], _ -> asked(search, ask, asks, message, module_of)
    _, [], Some([check, ..checks]) ->
      Search(..search, checks: Some(checks))
      |> checked(check, message)
      |> next
    _, [], _ -> next(search)
  }
}

fn asked(
  search: Search,
  ask: Ask,
  asks: List(Ask),
  message: JsonValue,
  module_of: fn(String) -> Module,
) -> Step {
  let is_first = search.asked == []
  let search =
    Search(..search, asks:, asked: [#(ask.module, ask.at), ..search.asked])
  case json_value.get(message, ["error"]), json_value.get(message, ["result"]) {
    // The function of a default is only an addition.
    Ok(_), _ if ask.is_default -> next(search)
    Ok(error), _ -> Finish(reply(search, "error", error))
    _, Ok(Null) | _, Error(Nil) if is_first ->
      case use_in_guard(module_of(ask.module), search.old_name, ask.at) {
        Ok(use_) -> {
          let check = Check(ask.module, use_)
          send(
            Search(..search, start: Some(check)),
            check_question(search, check),
          )
        }
        Error(Nil) -> Finish(reply(search, "result", Null))
      }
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

pub fn is_rename(search: Search) -> Bool {
  search.kind == Rename
}

fn reply(search: Search, field: String, value: JsonValue) -> JsonValue {
  let id = json_value.get(search.request, ["id"]) |> result.unwrap(Null)
  Object([#("jsonrpc", String("2.0")), #("id", id), #(field, value)])
}

fn next(search: Search) -> Step {
  case search.asks, search.checks {
    [ask, ..asks], _ ->
      case list.contains(search.asked, #(ask.module, ask.at)) {
        True -> next(Search(..search, asks:))
        False -> send(search, question(search, ask))
      }
    [], None -> {
      let is_module = search.is_module || has_import(search)
      let search =
        with_types(Search(..search, is_module:)) |> with_imported_types
      next(Search(..search, checks: Some(omitted(search))))
    }
    [], Some([check, ..]) -> send(search, check_question(search, check))
    [], Some([]) -> Finish(reply(search, "result", result(search)))
  }
}

fn send(search: Search, message: JsonValue) -> Step {
  Send(message:, search: Search(..search, count: search.count + 1))
}

// PLACES THAT GLEAM OMITS -----------------------------------------------------

/// True if a search can start at a place in a guard. Gleam says that a rename
/// is not possible there.
pub fn is_in_guard(positions: Positions, at: Position) -> Bool {
  let name =
    positions.generated_word(positions, at)
    |> result.map(positions.generated_name_at(positions, _))
    |> result.unwrap("")
  let code = positions.generated_code(positions)
  use_in_guard(Ordinary(code), name, at) != Error(Nil)
}

/// True for a keyword and for a directory in an import. For both, Gleam gives
/// the name of the imported module.
fn has_no_name(positions: Positions, at: Position) -> Bool {
  let code = positions.generated_code(positions)
  let is_keyword =
    positions.generated_word(positions, at)
    |> result.map(positions.generated_name_at(positions, _))
    |> result.map(tokens.is_keyword)
    |> result.unwrap(False)
  is_keyword || tokens.is_directory(code, at)
}

fn use_in_guard(
  module: Module,
  name: String,
  at: Position,
) -> Result(tokens.Use, Nil) {
  use use_ <- list.find(tokens.in_guards(code(module), name))
  tokens.touches(name_range(use_.at, name), Range(at, at))
}

/// Starts the search again at the definition of the name in the guard.
fn started(
  search: Search,
  check: Check,
  message: JsonValue,
  module_of: fn(String) -> Module,
) -> Step {
  let place = {
    use definition <- result.try(definitions(message) |> list.first)
    use at <- result.map(case check.use_ {
      tokens.Variable(..) -> Ok(definition.range.start)
      tokens.Field(..) ->
        module_of(definition.file)
        |> code
        |> tokens.field_of_type(definition.range.start.line, search.old_name)
    })
    #(definition.file, at)
  }
  let new_name =
    json_value.get_string(search.request, ["params", "newName"])
    |> result.unwrap("")
  case place {
    Ok(#(module, at)) ->
      next(
        Search(..search, asks: [Ask(module:, at:, new_name:, is_default: False)]),
      )
    Error(Nil) -> Finish(reply(search, "result", Null))
  }
}

/// The places of an answer with one definition or with a list of them.
fn definitions(message: JsonValue) -> List(Found) {
  json_value.get(message, ["result"])
  |> result.map(fn(result) {
    case result {
      Array(_) -> result
      _ -> Array([result])
    }
  })
  |> result.try(places)
  |> result.unwrap([])
}

/// True if one of the places is the name of a module in an import. The search
/// then started at a use of the module, for example at `route.parse`.
fn has_import(search: Search) -> Bool {
  use #(uri, module) <- list.any(dict.to_list(search.modules))
  case tokens.import_name(code(module), search.old_name) {
    Error(Nil) -> False
    Ok(start) -> {
      let name = name_range(start, search.old_name)
      use place <- list.any(search.places)
      place.file == uri && tokens.touches(place.range, name)
    }
  }
}

fn name_range(start: Position, name: String) -> Range {
  let character = start.character + string.length(name)
  Range(start, Position(..start, character:))
}

/// Adds each place where the renamed module is before a type. Gleam omits it
/// if the type is an alias.
fn with_types(search: Search) -> Search {
  use <- bool.guard(!search.is_module, search)
  use search, #(uri, module) <- list.fold(dict.to_list(search.modules), search)
  use search, range <- list.fold(
    tokens.before_types(code(module), search.old_name),
    search,
  )
  with_place(search, uri, module, range)
}

/// Adds the uses of a type that a module imports by its name. Gleam omits them
/// if the type is an alias. `Attribute` of Lustre is one.
fn with_imported_types(search: Search) -> Search {
  use <- bool.guard(search.is_module || search.old_name == "", search)
  use search, #(uri, module) <- list.fold(dict.to_list(search.modules), search)
  case tokens.imported_type(code(module), search.old_name) {
    [import_, ..uses] -> {
      let is_same =
        list.any(search.places, fn(place) {
          place.file == uri && tokens.touches(place.range, import_)
        })
      use <- bool.guard(!is_same, search)
      list.fold(uses, search, fn(search, range) {
        with_place(search, uri, module, range)
      })
    }
    [] -> search
  }
}

/// The uses in guards that Gleam omitted.
fn omitted(search: Search) -> List(Check) {
  use <- bool.guard(search.is_module || search.old_name == "", [])
  // The definition of a field is in a type, and that of a variable is not. In
  // `Running(end:)`, one place has the name of the field and of the variable.
  let is_field =
    list.any(search.places, fn(place) {
      dict.get(search.modules, place.file)
      |> result.map(fn(module) {
        tokens.is_in_type(code(module), place.range.start)
      })
      |> result.unwrap(False)
    })
  use #(uri, module) <- list.flat_map(dict.to_list(search.modules))
  tokens.in_guards(code(module), search.old_name)
  |> list.filter(fn(use_) {
    let is_possible = case use_ {
      tokens.Field(..) -> is_field
      tokens.Variable(..) -> !is_field
    }
    let is_known =
      list.any(search.places, fn(place) {
        place.file == uri && place.range.start == use_.at
      })
    is_possible && !is_known
  })
  |> list.map(Check(uri, _))
}

fn check_question(search: Search, check: Check) -> JsonValue {
  let #(method, at) = case check.use_ {
    tokens.Variable(at:) -> #("textDocument/definition", at)
    tokens.Field(record:, ..) -> #("textDocument/typeDefinition", record)
  }
  Object([
    #("jsonrpc", String("2.0")),
    #("id", question_id(search)),
    #("method", String(method)),
    #(
      "params",
      Object([
        #("textDocument", Object([#("uri", String(check.module))])),
        #("position", positions.to_json(at)),
      ]),
    ),
  ])
}

/// Adds the place of a check if Gleam says that it is the same name: the
/// variable has its definition at a place of the search, or the type of the
/// record has the field.
fn checked(search: Search, check: Check, message: JsonValue) -> Search {
  let is_same = {
    use definition <- list.any(definitions(message))
    use place <- list.any(search.places)
    use <- bool.guard(place.file != definition.file, False)
    case check.use_ {
      tokens.Variable(..) -> tokens.touches(definition.range, place.range)
      tokens.Field(..) ->
        dict.get(search.modules, place.file)
        |> result.map(fn(module) {
          tokens.is_in_definition(
            code(module),
            definition.range.start.line,
            place.range.start,
          )
        })
        |> result.unwrap(False)
    }
  }
  case is_same, dict.get(search.modules, check.module) {
    True, Ok(module) ->
      name_range(check.use_.at, search.old_name)
      |> with_place(search, check.module, module, _)
    _, _ -> search
  }
}

fn with_place(
  search: Search,
  uri: String,
  module: Module,
  range: Range,
) -> Search {
  let new_text = case search.kind {
    Rename ->
      json_value.get_string(search.request, ["params", "newName"])
      |> result.unwrap("")
    References -> ""
  }
  let place = Found(file: uri, range:, new_text:)
  let found = case module {
    Ordinary(_) -> Ok(place)
    Component(file:, positions:, ..) ->
      positions.exact_range(positions, range)
      |> result.map(fn(range) { Found(..place, file:, range:) })
    Broken(_) -> Error(Nil)
  }
  case found {
    Ok(found) -> Search(..search, found: [found, ..search.found])
    Error(Nil) -> search
  }
}

fn code(module: Module) -> String {
  case module {
    Ordinary(source:) -> source
    Component(positions:, ..) -> positions.generated_code(positions)
    Broken(_) -> ""
  }
}

// QUESTIONS AND ANSWERS -------------------------------------------------------

fn question_id(search: Search) -> JsonValue {
  let id = json_value.get(search.request, ["id"]) |> result.unwrap(Null)
  String(
    "gleamfc-" <> json_value.to_string(id) <> "-" <> int.to_string(search.count),
  )
}

/// The request of the editor, with a different place and a different name.
fn question(search: Search, ask: Ask) -> JsonValue {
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
  |> json_value.set("id", question_id(search))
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
  let old = text_at(module, found.range)
  let found = without_module(found, old)
  let is_other_module = search.is_module && old != "" && old != search.old_name
  // For a module, Gleam also gives the name before an alias of its types.
  use <- bool.guard(is_other_module, Ok(search))
  let search = case ask.is_default {
    True -> search
    False -> Search(..search, places: [found, ..search.places])
  }
  let keep = fn(search: Search, place) {
    Search(..search, found: [place, ..search.found])
  }
  let is_package = string.contains(found.file, "/build/packages/")
  case module {
    Ordinary(_) if is_package && search.kind == Rename ->
      Error("gleamfc cannot rename this name, because it is in a package.")
    Ordinary(_) -> Ok(keep(search, found))
    Broken(_) if search.kind == References || ask.is_default -> Ok(search)
    Broken(file) ->
      Error("Correct the error in " <> short(file) <> " before you rename.")
    Component(file:, positions:, names:) -> {
      let search = case ask.is_default {
        True -> search
        False -> add_linked(search, ask, found, names)
      }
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

/// The text of a range in the module that Gleam knows.
fn text_at(module: Module, range: Range) -> String {
  case module {
    Ordinary(source:) ->
      string.split(source, "\n")
      |> list.drop(range.start.line)
      |> list.first
      |> result.unwrap("")
      |> positions.part(range)
    Component(positions:, ..) -> positions.generated_name_at(positions, range)
    Broken(_) -> ""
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
  let is_possible = case positions.generated_name(positions, at) {
    Ok(at) ->
      !has_no_name(positions, at)
      && { result != Null || is_in_guard(positions, at) }
    Error(Nil) -> result != Null
  }
  use <- bool.guard(!is_possible, Null)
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
