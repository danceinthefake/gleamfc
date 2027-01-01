//// Which text of each module `gleam lsp` compiled last.
////
//// With some errors, `gleam lsp` does not compile a changed module, but it
//// still answers. The places in the answer are then for the earlier text, and
//// an edit at such a place damages the file. This module follows all messages
//// to and from `gleam lsp`, and tells if the answer is for the newest text.

import gleam/dict.{type Dict}
import gleam/list
import gleam/result
import gleam/set.{type Set}
import gleam/string
import gleamfc/language_server/json_value.{type JsonValue, Array}

pub opaque type Compiled {
  Compiled(
    /// The newest text of each open module.
    sent: Dict(String, String),
    /// The texts at the time of each request that has no answer.
    asked: Dict(String, Dict(String, String)),
    /// The text of each open module that `gleam lsp` compiled last.
    known: Dict(String, String),
    /// The modules with an error that stops the compiler for all modules, with
    /// the title of the error.
    stopping: Dict(String, String),
    /// The modules that `gleam lsp` cannot compile now.
    skipped: Set(String),
  )
}

/// With one of these errors, `gleam lsp` compiles no module of the project.
const stopping_errors = ["Syntax error", "Import cycle"]

/// With one of these errors, `gleam lsp` keeps the earlier form of the module.
const skipping_errors = [
  "Imported module with errors", "Duplicate definition",
  "Duplicate type definition", "Type cycle",
]

pub fn new() -> Compiled {
  Compiled(
    sent: dict.new(),
    asked: dict.new(),
    known: dict.new(),
    stopping: dict.new(),
    skipped: set.new(),
  )
}

/// Follows a message to `gleam lsp`.
pub fn sent(compiled: Compiled, message: JsonValue) -> Compiled {
  let module =
    json_value.get_string(message, ["params", "textDocument", "uri"])
    |> result.unwrap("")
  let text = fn(path) { json_value.get_string(message, path) }
  case text(["method"]), json_value.get(message, ["id"]) {
    Ok("textDocument/didOpen"), _ ->
      changed(compiled, module, text(["params", "textDocument", "text"]))
    Ok("textDocument/didChange"), _ -> {
      let change = case json_value.get(message, ["params", "contentChanges"]) {
        Ok(Array(changes)) -> list.last(changes)
        _ -> Error(Nil)
      }
      let text = result.try(change, json_value.get_string(_, ["text"]))
      changed(compiled, module, text)
    }
    Ok("textDocument/didClose"), _ ->
      Compiled(
        ..compiled,
        sent: dict.delete(compiled.sent, module),
        known: dict.delete(compiled.known, module),
      )
    Ok(_), Ok(id) -> {
      let key = json_value.to_string(id)
      let asked = dict.insert(compiled.asked, key, compiled.sent)
      Compiled(..compiled, asked:)
    }
    _, _ -> compiled
  }
}

fn changed(
  compiled: Compiled,
  module: String,
  text: Result(String, Nil),
) -> Compiled {
  case text {
    Ok(text) ->
      Compiled(..compiled, sent: dict.insert(compiled.sent, module, text))
    Error(Nil) -> compiled
  }
}

/// Follows a message from `gleam lsp`. It compiles before it answers, and it
/// sends the diagnostics of that run before the answer.
pub fn received(compiled: Compiled, message: JsonValue) -> Compiled {
  case
    json_value.get_string(message, ["method"]),
    json_value.get(message, ["id"])
  {
    Ok("textDocument/publishDiagnostics"), _ -> diagnosed(compiled, message)
    Error(Nil), Ok(id) -> {
      let key = json_value.to_string(id)
      let texts = dict.get(compiled.asked, key) |> result.unwrap(dict.new())
      let known = {
        use known, module, text <- dict.fold(texts, compiled.known)
        // A module can close before the answer.
        let is_open = dict.has_key(compiled.sent, module)
        case is_open && !is_blocked(compiled, module) {
          True -> dict.insert(known, module, text)
          False -> known
        }
      }
      Compiled(..compiled, known:, asked: dict.delete(compiled.asked, key))
    }
    _, _ -> compiled
  }
}

fn diagnosed(compiled: Compiled, message: JsonValue) -> Compiled {
  let module =
    json_value.get_string(message, ["params", "uri"]) |> result.unwrap("")
  let texts = case json_value.get(message, ["params", "diagnostics"]) {
    Ok(Array(items)) ->
      list.filter_map(items, json_value.get_string(_, ["message"]))
    _ -> []
  }
  let find = fn(titles) {
    use title <- list.find(titles)
    list.any(texts, string.starts_with(_, title))
  }
  let stopping = case find(stopping_errors) {
    Ok(title) -> dict.insert(compiled.stopping, module, title)
    Error(Nil) -> dict.delete(compiled.stopping, module)
  }
  let skipped = case find(skipping_errors) {
    Ok(_) -> set.insert(compiled.skipped, module)
    Error(Nil) -> set.delete(compiled.skipped, module)
  }
  Compiled(..compiled, stopping:, skipped:)
}

/// True if `gleam lsp` cannot compile the module now.
pub fn is_blocked(compiled: Compiled, module: String) -> Bool {
  !dict.is_empty(compiled.stopping) || set.contains(compiled.skipped, module)
}

/// True if an answer of `gleam lsp` is for `text`, the newest text of an open
/// module.
pub fn is_current(compiled: Compiled, module: String, text: String) -> Bool {
  dict.get(compiled.known, module) == Ok(text)
}

/// A module with an error that stops the compiler, and the title of the error.
pub fn stopping_error(compiled: Compiled) -> Result(#(String, String), Nil) {
  dict.to_list(compiled.stopping) |> list.first
}
