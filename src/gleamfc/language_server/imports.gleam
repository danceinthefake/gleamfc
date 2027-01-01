//// Makes the action that imports one name, for example `Some` or `type Model`.
//// `gleam lsp` has an action only for a missing module.
////
//// The error of Gleam gives the missing name. The modules with a public
//// definition of the name come from the project and from its dependencies.

import gleam/bool
import gleam/list
import gleam/pair
import gleam/result
import gleam/set.{type Set}
import gleam/string
import gleamfc/language_server/actions
import gleamfc/language_server/json_value.{
  type JsonValue, Array, Bool, Object, String,
}
import gleamfc/language_server/outline
import gleamfc/language_server/positions.{type Position, Position, Range}
import gleamfc/language_server/tokens.{type Token, Token}
import gleamfc/sfc
import gleamfc/text

/// A name that Gleam does not know.
pub type Missing {
  Type(name: String)
  Constructor(name: String)
}

/// A module that a component file can import.
pub type Module {
  Module(
    name: String,
    source: String,
    /// False for a module of a dependency.
    is_own: Bool,
  )
}

/// Reads the missing name from an error message of Gleam.
pub fn missing(message: String) -> Result(Missing, Nil) {
  // Gleam breaks a long sentence into lines.
  let message = string.replace(message, "\n", " ")
  let between = fn(start, end) {
    use #(_, rest) <- result.try(string.split_once(message, start))
    use #(name, _) <- result.map(string.split_once(rest, end))
    name
  }
  use <- result.lazy_or(
    between("The type `", "` is not defined or imported in this module")
    |> result.map(Type),
  )
  use <- result.lazy_or(
    between("constructor `", "` is not in scope here")
    |> result.map(Constructor),
  )
  // Only the type is imported, and the constructor has the same name.
  use #(before, _) <- result.try(string.split_once(
    message,
    "` is a type, it cannot be used as a value",
  ))
  string.split(before, "`") |> list.last |> result.map(Constructor)
}

/// The actions that import a name to the component file `file`. `own` is the
/// name of its module.
pub fn actions(
  missing: Missing,
  file: String,
  source: String,
  own: String,
  modules: List(Module),
) -> List(JsonValue) {
  let source = string.replace(source, "\r\n", "\n")
  let found =
    list.filter(modules, defines(_, missing))
    |> without_cycles(modules, own)
    |> list.map(fn(module) { module.name })
    |> list.unique
  let item = case missing {
    Type(name) -> "type " <> name
    Constructor(name) -> name
  }
  let edits = {
    use module <- list.filter_map(found)
    edits(source, module, item) |> result.map(fn(edits) { #(module, edits) })
  }
  use #(module, edits) <- list.map(edits)
  let title = case missing {
    Type(name) -> "Import type `" <> name <> "` from `" <> module <> "`"
    Constructor(name) -> "Import `" <> name <> "` from `" <> module <> "`"
  }
  Object([
    #("title", String(title)),
    #("kind", String("quickfix")),
    #("isPreferred", Bool(list.length(found) == 1)),
    #("edit", Object([#("changes", Object([#(file, Array(edits))]))])),
  ])
}

/// The names of the modules with a public type. A component file can import them
/// all.
pub fn modules_of_type(
  name: String,
  own: String,
  modules: List(Module),
) -> List(String) {
  list.filter(modules, defines(_, Type(name)))
  |> without_cycles(modules, own)
  |> list.map(fn(module) { module.name })
  |> list.unique
}

/// The module of a constructor, for a name such as `issue.Todo`. The result is
/// an error if there is none, or if more than one module fits.
pub fn module_of_constructor(
  last_part: String,
  name: String,
  own: String,
  modules: List(Module),
) -> Result(String, Nil) {
  let found =
    list.filter(modules, fn(module) {
      string.split(module.name, "/") |> list.last == Ok(last_part)
      && defines(module, Constructor(name))
    })
    |> without_cycles(modules, own)
  case found {
    [module] -> Ok(module.name)
    _ -> Error(Nil)
  }
}

/// The edits that import some constructors that the script does not have.
pub fn constructor_edits(
  source: String,
  module: String,
  names: List(String),
) -> Result(List(JsonValue), Nil) {
  edits(source, module, string.join(names, ", "))
}

// DEFINITIONS -----------------------------------------------------------------

fn defines(module: Module, missing: Missing) -> Bool {
  // Most modules do not have the name at all.
  use <- bool.guard(!string.contains(module.source, missing.name), False)
  let source = "\n" <> string.replace(module.source, "\r\n", "\n")
  let types = public(source, "\npub type ", module.is_own)
  case missing {
    Type(name) ->
      list.append(types, public(source, "\npub opaque type ", module.is_own))
      |> list.any(starts_with_name(_, name))
    Constructor(name) ->
      list.filter(types, string.contains(_, name))
      |> list.any(has_constructor(_, name))
  }
}

/// The text after each `start`, without the internal types of a dependency.
fn public(source: String, start: String, is_own: Bool) -> List(String) {
  string.split(source, start)
  |> list.window_by_2
  |> list.filter_map(fn(pair) {
    case !is_own && string.ends_with(string.trim_end(pair.0), "@internal") {
      True -> Error(Nil)
      False -> Ok(pair.1)
    }
  })
}

fn starts_with_name(text: String, name: String) -> Bool {
  string.starts_with(text, name)
  && {
    let next = text.drop_start(text, string.length(name)) |> string.first
    !result.unwrap(result.map(next, positions.is_name_char), False)
  }
}

/// `text` starts with the name of a type.
fn has_constructor(text: String, name: String) -> Bool {
  let definition = case string.split_once(text, "\n}") {
    Ok(#(definition, _)) -> definition <> "\n}"
    Error(Nil) -> text
  }
  case outline.definitions("type " <> definition, Position(0, 0)) {
    [symbol, ..] -> list.any(symbol.children, fn(child) { child.name == name })
    [] -> False
  }
}

/// Removes the modules that import `own`, also through other modules. Gleam
/// does not permit an import in the two directions.
fn without_cycles(
  found: List(Module),
  modules: List(Module),
  own: String,
) -> List(Module) {
  let importers =
    list.filter(modules, fn(module) { module.is_own })
    |> list.map(fn(module) { #(module.name, module.source) })
    |> importers(own, _)
  list.filter(found, fn(module) { !set.contains(importers, module.name) })
}

/// The names of the modules that import `own`, also through other modules, and
/// `own` itself. `sources` has the name and the text of each module.
pub fn importers(own: String, sources: List(#(String, String))) -> Set(String) {
  list.map(sources, pair.map_second(_, imported))
  |> importers_loop(set.from_list([own]))
}

fn importers_loop(
  modules: List(#(String, List(String))),
  found: Set(String),
) -> Set(String) {
  let #(more, others) =
    list.partition(modules, fn(module) {
      list.any(module.1, set.contains(found, _))
    })
  case more {
    [] -> found
    _ ->
      list.fold(more, found, fn(found, module) { set.insert(found, module.0) })
      |> importers_loop(others, _)
  }
}

/// The names of the modules that a text imports. This runs for each module of
/// the project while a person types, so it reads only the start of each import.
fn imported(source: String) -> List(String) {
  string.split("\n" <> string.replace(source, "\r\n", "\n"), "\nimport ")
  |> list.drop(1)
  |> list.map(fn(rest) {
    let line = text.first_line(rest)
    let name =
      string.split_once(line, ".")
      |> result.map(pair.first)
      |> result.unwrap(line)
    string.split_once(name, " ")
    |> result.map(pair.first)
    |> result.unwrap(name)
  })
}

// EDITS -----------------------------------------------------------------------

/// Adds the name to the import of the module, or adds a new import. The result
/// is an error if the import already has the name.
fn edits(
  source: String,
  module: String,
  item: String,
) -> Result(List(JsonValue), Nil) {
  let existing = {
    use block <- result.try(sfc.only_block(source, "script"))
    use found <- result.map(find_import(
      tokens.tokens(block.content),
      string.split(module, "/"),
    ))
    #(block, found)
  }
  case existing {
    Error(Nil) ->
      Ok(actions.import_edits(source, module <> ".{" <> item <> "}"))
    Ok(#(block, #(module_end, after))) -> {
      use #(at, text) <- result.map(added(module_end, after, item))
      let line =
        string.split(source, "\n")
        |> list.drop(block.line - 1)
        |> list.first
        |> result.unwrap("")
      let start = positions.from_column(line, block.line, block.column)
      let at = case at.line {
        0 -> Position(start.line, start.character + at.character)
        _ -> Position(start.line + at.line, at.character)
      }
      [
        Object([
          #("range", positions.range_to_json(Range(at, at))),
          #("newText", String(text)),
        ]),
      ]
    }
  }
}

/// The end of the module name in its import, and the tokens after it.
fn find_import(
  tokens: List(Token),
  module: List(String),
) -> Result(#(Position, List(Token)), Nil) {
  case tokens {
    [] -> Error(Nil)
    [Token("import", _), ..rest] ->
      module_name(rest, module)
      |> result.lazy_or(fn() { find_import(rest, module) })
    [_, ..rest] -> find_import(rest, module)
  }
}

fn module_name(
  tokens: List(Token),
  module: List(String),
) -> Result(#(Position, List(Token)), Nil) {
  case tokens, module {
    // `gleam/dynamic` is not the import of `gleam/dynamic/decode`.
    [Token(text, _), Token("/", _), ..], [last] if text == last -> Error(Nil)
    [Token(text, _) as token, ..rest], [last] if text == last ->
      Ok(#(end(token), rest))
    [Token(text, _), Token("/", _), ..rest], [part, ..parts] if text == part ->
      module_name(rest, parts)
    _, _ -> Error(Nil)
  }
}

/// The place and the text of the new item in an import.
fn added(
  module_end: Position,
  after: List(Token),
  item: String,
) -> Result(#(Position, String), Nil) {
  case after {
    [Token(".", _), Token("{", _) as open, ..rest] -> {
      let items = list.take_while(rest, fn(token) { token.text != "}" })
      let words =
        list.map(items, fn(token) { token.text })
        |> string.join(" ")
        |> string.split(",")
        |> list.map(string.trim)
      let is_there =
        list.any(words, fn(word) {
          word == item || string.starts_with(word, item <> " as ")
        })
      use <- bool.guard(is_there, Error(Nil))
      case list.last(items) {
        Error(Nil) -> Ok(#(end(open), item))
        Ok(Token(",", _) as last) -> Ok(#(end(last), " " <> item <> ","))
        Ok(last) -> Ok(#(end(last), ", " <> item))
      }
    }
    _ -> Ok(#(module_end, ".{" <> item <> "}"))
  }
}

fn end(token: Token) -> Position {
  let Token(text, at) = token
  Position(..at, character: at.character + positions.utf16_length(text))
}
