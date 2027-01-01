//// The language server for `.gleamfc` files.
////
//// It is between the editor and the language server of Gleam. It gives the
//// generated module of each open component file to `gleam lsp`, in memory.
//// It writes a module only if the file does not exist, because `gleam lsp`
//// does not find a new module in memory. It changes the positions in each
//// message, so the editor sees only the component file. It also reports the
//// errors that gleamfc finds.
////
//// The functions in this module have no side effects. They take a message and
//// return the messages to send. `serve` connects them to the two programs.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/pair
import gleam/result
import gleam/set
import gleam/string
import gleam/uri
import gleamfc/codegen
import gleamfc/compiler
import gleamfc/diagnostic.{type Diagnostic}
import gleamfc/formatter
import gleamfc/language_server/actions
import gleamfc/language_server/case_to_if
import gleamfc/language_server/classes
import gleamfc/language_server/compiled.{type Compiled}
import gleamfc/language_server/complete_text
import gleamfc/language_server/components
import gleamfc/language_server/corrections.{Checked, Messages}
import gleamfc/language_server/definition
import gleamfc/language_server/hover
import gleamfc/language_server/imports
import gleamfc/language_server/json_value.{
  type JsonValue, Array, Bool, Int, Null, Object, String,
}
import gleamfc/language_server/markup
import gleamfc/language_server/messages
import gleamfc/language_server/names
import gleamfc/language_server/new_view
import gleamfc/language_server/outline
import gleamfc/language_server/patterns
import gleamfc/language_server/place
import gleamfc/language_server/positions.{
  type Position, type Positions, type Range, Position, Range,
}
import gleamfc/language_server/search.{type Search}
import gleamfc/language_server/style
import gleamfc/language_server/tokens
import gleamfc/misspelled
import gleamfc/sfc
import gleamfc/sourcemap
import gleamfc/text
import simplifile
import tom

/// A thing to do after a message.
pub type Action {
  WriteModule(path: String, text: String)
  ToEditor(JsonValue)
  ToGleam(JsonValue)
}

pub opaque type State {
  State(
    documents: Dict(String, Document),
    /// The method and the component file of each request that has no answer.
    pending: Dict(String, #(String, String)),
    /// Each rename and each list of references that is not complete, with the
    /// request that `gleam lsp` must answer next.
    searches: Dict(String, Search),
    /// Each request for the actions of a selection. `gleam lsp` must first give
    /// the arguments for a new view.
    selections: Dict(String, Selected),
    /// Each request for the actions of a missing message. `gleam lsp` must
    /// give the fields of the messages before the editor gets an answer.
    unknown_messages: Dict(String, Unknown),
    /// The actions of gleamfc that needed an answer of `gleam lsp`, for each
    /// request that has some.
    prepared_actions: Dict(String, List(JsonValue)),
    /// The question about code that is not complete that has no answer yet.
    /// There is only one at a time, because a person types faster than
    /// `gleam lsp` reads trial modules.
    trial: Option(Trial),
    /// The newest question of each method that waits for the answer of `trial`.
    waiting: List(Typed),
    /// The modules for which `gleam lsp` has or had a trial module. After the
    /// correct module, it gets a last question. Its diagnostics are correct
    /// only after the answer, so the state keeps the newest ones until then.
    /// Before the last question, its ID is `Null`.
    held: Dict(String, #(JsonValue, Option(JsonValue))),
    /// The modules with a syntax error of Gleam in their correct text.
    syntax_errors: List(String),
    /// The text of each module that `gleam lsp` compiled last. After some
    /// errors, its answers have the places of an earlier text.
    compiled: Compiled,
    /// The component file that the editor changed last.
    last_changed: String,
    /// Reads a file on disk.
    read: fn(String) -> Result(String, Nil),
    /// Gives the paths of all files in a directory.
    files: fn(String) -> List(String),
    /// Formats a Gleam module.
    format: fn(String) -> Result(String, String),
    /// True if the editor can put the cursor in an inserted text.
    has_snippets: Bool,
  )
}

/// A question about code that is not complete. `positions` is for the trial
/// module, and `end` is the end of the name at the cursor.
type Trial {
  Trial(
    key: String,
    file: String,
    positions: Positions,
    end: Position,
    /// The question if the cursor is in a pattern.
    pattern: Option(patterns.Question),
    /// True if `gleam lsp` got the correct module again.
    is_restored: Bool,
  )
}

/// A question that the editor asks while a person types, with the text of the
/// file at that time.
type Typed {
  Typed(
    message: JsonValue,
    id: JsonValue,
    method: String,
    file: String,
    source: String,
    is_complete: Bool,
    /// True if `gleam lsp` takes the name before the cursor only as a module,
    /// but it is a value too.
    hides_value: Bool,
    /// The question if the cursor is in a pattern.
    pattern: Option(patterns.Question),
  )
}

/// A question about the arguments of a new view. `trial` is the module that
/// Gleam reads for the answer.
type Selected {
  Selected(
    message: JsonValue,
    file: String,
    selection: new_view.Selection,
    trial: String,
  )
}

/// Questions about the fields of the messages that the script does not have.
type Unknown {
  Unknown(
    /// The ID of the request of the editor.
    id: JsonValue,
    /// The other actions for the request.
    actions: JsonValue,
    file: String,
    owner: messages.Owner,
    /// The missing message at the cursor.
    name: String,
    /// The missing messages that the component file must import.
    imported: List(String),
    /// The questions that have no answer, with the name of the message.
    waiting: List(#(JsonValue, String)),
    /// The names with the code of the messages, for example
    /// `DraftChanged(String)`. The last answer is the first one.
    variants: List(#(String, String)),
  )
}

type Document {
  Document(
    source: String,
    /// The generated module that `gleam lsp` has. It is `None` if the text
    /// has an error that gleamfc reports.
    positions: Option(Positions),
    /// The last module with no gleamfc error.
    module: String,
    errors: List(Diagnostic),
    /// The names and the arguments of the views of the last text with no
    /// gleamfc error.
    views: List(#(String, String)),
    /// The warnings of gleamfc for the text.
    warnings: List(Diagnostic),
    /// The number of versions that `gleam lsp` got. 0 means that the module
    /// is not open there.
    version: Int,
    /// The diagnostics of `gleam lsp`, with positions in the module.
    gleam_diagnostics: List(JsonValue),
  )
}

pub fn new(
  read read: fn(String) -> Result(String, Nil),
  files files: fn(String) -> List(String),
  format format: fn(String) -> Result(String, String),
) -> State {
  State(
    documents: dict.new(),
    pending: dict.new(),
    searches: dict.new(),
    selections: dict.new(),
    unknown_messages: dict.new(),
    prepared_actions: dict.new(),
    trial: None,
    waiting: [],
    held: dict.new(),
    syntax_errors: [],
    compiled: compiled.new(),
    last_changed: "",
    read:,
    files:,
    format:,
    has_snippets: False,
  )
}

/// Starts `gleam lsp` and passes the messages on until the editor stops the
/// server.
pub fn serve() -> Nil {
  let read = fn(path) { simplifile.read(path) |> result.replace_error(Nil) }
  let files = fn(path) { simplifile.get_files(path) |> result.unwrap([]) }
  let format = formatter.gleam(_, "build/gleamfc/format_editor.gleam", "")
  let step = fn(gleam, state, text, handle) {
    case json_value.parse(text) {
      Error(Nil) -> state
      Ok(message) -> {
        let #(state, actions) = handle(state, message)
        list.each(actions, fn(action) {
          case action {
            WriteModule(path:, text:) -> {
              let _ = simplifile.write(path, text)
              Nil
            }
            ToEditor(message) -> send_editor(json_value.to_string(message))
            ToGleam(message) -> send_gleam(gleam, json_value.to_string(message))
          }
        })
        state
      }
    }
  }
  run_server(
    "gleam",
    ["lsp"],
    new(read:, files:, format:),
    fn(gleam, state, text, has_later) {
      use state, message <- step(gleam, state, text)
      from_busy_editor(state, message, has_later)
    },
    fn(gleam, state, text) { step(gleam, state, text, from_gleam) },
  )
}

/// The running `gleam lsp` program.
type Gleam

@external(erlang, "gleamfc_ffi", "run_server")
@external(javascript, "../gleamfc_ffi.mjs", "run_server")
fn run_server(
  executable: String,
  arguments: List(String),
  state: State,
  from_editor: fn(Gleam, State, String, fn(fn(String) -> Bool) -> Bool) -> State,
  from_gleam: fn(Gleam, State, String) -> State,
) -> Nil

@external(erlang, "gleamfc_ffi", "send_editor")
@external(javascript, "../gleamfc_ffi.mjs", "send_editor")
fn send_editor(text: String) -> Nil

@external(erlang, "gleamfc_ffi", "send_program")
@external(javascript, "../gleamfc_ffi.mjs", "send_program")
fn send_gleam(gleam: Gleam, text: String) -> Nil

// FROM THE EDITOR -------------------------------------------------------------

/// The requests that `gleam lsp` answers for a position in a file.
const position_requests = [
  #("textDocument/hover", "hoverProvider"),
  #("textDocument/definition", "definitionProvider"),
  #("textDocument/typeDefinition", "typeDefinitionProvider"),
  #("textDocument/signatureHelp", "signatureHelpProvider"),
  #("textDocument/completion", "completionProvider"),
  #("textDocument/prepareRename", "renameProvider"),
]

/// The requests that find each place of a name. See `gleamfc/language_server/search`.
const search_requests = [
  #("textDocument/rename", "renameProvider"),
  #("textDocument/references", "referencesProvider"),
]

const code_action = "textDocument/codeAction"

/// Handles one message from the editor while newer messages can wait.
/// `has_later` tells if one of them satisfies a test. A large file needs more
/// time than a person between two keys. Thus, if a newer text of a file waits,
/// this does not compile the older one, and an older question about what the
/// person types gets an empty answer.
pub fn from_busy_editor(
  state: State,
  message: JsonValue,
  has_later: fn(fn(String) -> Bool) -> Bool,
) -> #(State, List(Action)) {
  let method = json_value.get_string(message, ["method"]) |> result.unwrap("")
  let uri = ["params", "textDocument", "uri"]
  let file = json_value.get_string(message, uri)
  let is_outdated = fn() {
    use text <- has_later
    // This check is fast, and most texts do not pass it.
    use <- bool.guard(!string.contains(text, method), False)
    let later = json_value.parse(text)
    let get = fn(path) { result.try(later, json_value.get_string(_, path)) }
    get(["method"]) == Ok(method) && get(uri) == file
  }
  case method, json_value.get(message, ["id"]), file {
    "textDocument/didChange", _, Ok(file) ->
      case dict.get(state.documents, file), new_text(message) {
        Ok(document), Ok(source) -> {
          use <- bool.lazy_guard(!is_outdated(), fn() {
            from_editor(state, message)
          })
          let #(state, stopped) = stop_requests(state)
          let document = Document(..document, source:, positions: None)
          #(with_document(state, file, document), stopped)
        }
        _, _ -> from_editor(state, message)
      }
    "textDocument/completion", Ok(id), _
    | "textDocument/signatureHelp", Ok(id), _
    -> {
      use <- bool.lazy_guard(!is_outdated(), fn() {
        from_editor(state, message)
      })
      #(state, [ToEditor(answer(id, Null))])
    }
    _, _, _ -> from_editor(state, message)
  }
}

/// The complete text of a file after a change.
fn new_text(message: JsonValue) -> Result(String, Nil) {
  case json_value.get(message, ["params", "contentChanges"]) {
    Ok(Array(changes)) -> {
      use change <- result.try(list.last(changes))
      json_value.get_string(change, ["text"])
    }
    _ -> Error(Nil)
  }
}

/// Handles one message from the editor.
pub fn from_editor(state: State, message: JsonValue) -> #(State, List(Action)) {
  edited(state, message) |> follow
}

/// Keeps which texts `gleam lsp` gets.
fn follow(next: #(State, List(Action))) -> #(State, List(Action)) {
  let #(state, actions) = next
  let compiled = {
    use compiled, action <- list.fold(actions, state.compiled)
    case action {
      ToGleam(message) -> compiled.sent(compiled, message)
      _ -> compiled
    }
  }
  #(State(..state, compiled:), actions)
}

fn edited(state: State, message: JsonValue) -> #(State, List(Action)) {
  let id = json_value.get(message, ["id"])
  let file =
    json_value.get_string(message, ["params", "textDocument", "uri"])
    |> result.unwrap("")
  case json_value.get_string(message, ["method"]), id {
    // An answer to a request of `gleam lsp`.
    Error(Nil), _ -> #(state, [ToGleam(message)])
    Ok("initialize" as method), Ok(id) -> {
      let has_snippets =
        json_value.get(message, [
          "params", "capabilities", "textDocument", "completion",
          "completionItem", "snippetSupport",
        ])
        == Ok(Bool(True))
      let state = State(..state, has_snippets:)
      #(expect(state, id, method, ""), [ToGleam(message)])
    }
    Ok("shutdown"), _ -> #(state, [ToGleam(message)])
    Ok("textDocument/didOpen"), _ -> {
      let text =
        json_value.get_string(message, ["params", "textDocument", "text"])
      change(state, file, result.unwrap(text, ""))
    }
    Ok("textDocument/didChange"), _ -> {
      let #(state, stopped) = stop_requests(state)
      let question = question_about_previous(state, file)
      let state = State(..state, last_changed: file)
      let #(state, actions) = case new_text(message) {
        Ok(text) -> change(state, file, text)
        Error(Nil) -> #(state, [])
      }
      #(state, list.flatten([stopped, question, actions]))
    }
    Ok("textDocument/didClose"), _ -> close(state, file)
    Ok("textDocument/formatting"), Ok(id) -> #(state, [
      ToEditor(answer(id, formatting(state, file))),
    ])
    Ok("textDocument/documentSymbol"), Ok(id) -> #(state, [
      ToEditor(answer(id, outline(state, file))),
    ])
    Ok(method), Ok(id) -> {
      let search_request = list.key_find(search_requests, method)
      case list.key_find(position_requests, method), search_request {
        Ok(_), _ if method == "textDocument/completion" ->
          complete(state, message, id, file)
        Ok(_), _ if method == "textDocument/hover" ->
          show(state, message, id, method, file, hover.hover)
        Ok(_), _ if method == "textDocument/definition" ->
          show(state, message, id, method, file, fn(source, at, _) {
            definition.definition(source, at, file)
          })
        Ok(_), _ | _, Ok(_) ->
          case about_class(state, message, id, method, file), search_request {
            Ok(message), _ -> #(state, [ToEditor(message)])
            _, Ok(_) -> {
              use state <- with_correct_module(state)
              start_search(state, message, id, file)
            }
            _, _ -> ask(state, message, id, method, file)
          }
        _, _ if method == code_action -> {
          use state <- with_correct_module(state)
          ask_arguments(state, message, id, file)
          |> result.lazy_unwrap(fn() { ask_actions(state, message, id, file) })
        }
        _, _ -> #(state, [ToEditor(not_supported(id, method))])
      }
    }
    Ok("textDocument/" <> _), _ -> #(state, [])
    Ok("$/cancelRequest"), _ -> cancel(state, message)
    // Other notifications, for example `initialized` and `exit`.
    Ok(_), _ -> #(state, [ToGleam(message)])
  }
}

/// Stops the requests that need more than one answer of `gleam lsp`, because a
/// text changed.
fn stop_requests(state: State) -> #(State, List(Action)) {
  let #(state, searches) = stop_searches(state)
  let #(state, actions) = stop_actions(state)
  #(state, list.append(searches, actions))
}

fn outline(state: State, file: String) -> JsonValue {
  dict.get(state.documents, file)
  |> result.map(fn(document) {
    outline.symbols(document.source) |> outline.to_json
  })
  |> result.unwrap(Null)
}

/// The changes that format the script of a component file. If the file has an
/// error, the answer is null, because the diagnostics show the error already.
fn formatting(state: State, file: String) -> JsonValue {
  let edits = {
    use document <- result.try(
      dict.get(state.documents, file) |> result.replace_error(""),
    )
    use text <- result.map(formatter.component(
      document.source,
      file,
      state.format,
    ))
    changed_lines(document.source, text)
  }
  case edits {
    Ok(edits) -> Array(edits)
    Error(_) -> Null
  }
}

/// One text edit from the first to the last line that is different. Thus, the
/// cursor and the folds of the other lines stay.
fn changed_lines(old: String, new: String) -> List(JsonValue) {
  use <- bool.guard(old == new, [])
  let #(old, new) = #(string.split(old, "\n"), string.split(new, "\n"))
  // The last line always stays a part of the comparison from the end.
  let but_last = fn(lines) { list.take(lines, list.length(lines) - 1) }
  let start = equal_lines(but_last(old), but_last(new), 0)
  let #(old, new) = #(list.drop(old, start), list.drop(new, start))
  let end = equal_lines(list.reverse(old), list.reverse(new), 0)
  let count = list.length(old) - end
  let lines = list.take(new, list.length(new) - end)
  let #(end, text) = case end {
    // The last line of the file is different, so there is no line after it.
    0 -> {
      let last = list.last(old) |> result.unwrap("")
      #(
        Position(start + count - 1, positions.utf16_length(last)),
        string.join(lines, "\n"),
      )
    }
    _ -> #(
      Position(start + count, 0),
      string.concat(list.map(lines, string.append(_, "\n"))),
    )
  }
  let range = Range(start: Position(start, 0), end:)
  [
    Object([
      #("range", positions.range_to_json(range)),
      #("newText", String(text)),
    ]),
  ]
}

/// The number of equal lines at the start.
fn equal_lines(a: List(String), b: List(String), count: Int) -> Int {
  case a, b {
    [x, ..a], [y, ..b] if x == y -> equal_lines(a, b, count + 1)
    _, _ -> count
  }
}

fn expect(state: State, id: JsonValue, method: String, file: String) -> State {
  let pending =
    dict.insert(state.pending, json_value.to_string(id), #(method, file))
  State(..state, pending:)
}

fn answer(id: JsonValue, result: JsonValue) -> JsonValue {
  Object([#("jsonrpc", String("2.0")), #("id", id), #("result", result)])
}

fn notification(method: String, params: JsonValue) -> JsonValue {
  Object([
    #("jsonrpc", String("2.0")),
    #("method", String(method)),
    #("params", params),
  ])
}

fn not_supported(id: JsonValue, method: String) -> JsonValue {
  let error =
    Object([
      #("code", Int(-32_601)),
      #("message", String("gleamfc does not support " <> method <> ".")),
    ])
  Object([#("jsonrpc", String("2.0")), #("id", id), #("error", error)])
}

/// A question about the file that the editor changed before `file`. Its answer
/// shows that `gleam lsp` compiled that text, before `file` can have an error
/// that prevents this. Usually, `gleam lsp` did it after the last key, so the
/// question needs almost no time.
fn question_about_previous(state: State, file: String) -> List(Action) {
  let previous = state.last_changed
  let module = module_uri(previous)
  let is_open = dict.has_key(state.documents, previous)
  case is_open && previous != file && !is_compiled(state, module) {
    True -> [ToGleam(last_question(String("gleamfc-read-" <> module), module))]
    False -> []
  }
}

/// Compiles the new text of a component file. If gleamfc finds an error,
/// `gleam lsp` keeps the previous module.
fn change(
  state: State,
  file: String,
  source: String,
) -> #(State, List(Action)) {
  let previous =
    dict.get(state.documents, file)
    |> result.unwrap(
      Document(
        source: "",
        positions: None,
        module: "",
        errors: [],
        views: [],
        warnings: [],
        version: 0,
        gleam_diagnostics: [],
      ),
    )
  let #(document, actions) = case compile(state, source, file) {
    Error(first) -> {
      let #(errors, warnings) = compiler.messages(source:, first:)
      let document =
        Document(..previous, source:, positions: None, errors:, warnings:)
      #(document, [])
    }
    Ok(output) -> {
      let positions = positions.new(source:, generated: output.module, output:)
      let version = previous.version + 1
      #(
        Document(
          ..previous,
          source:,
          positions: Some(positions),
          module: output.module,
          errors: [],
          views: list.map(output.views, fn(view) { #(view.name, view.args) }),
          warnings: output.warnings,
          version:,
        ),
        list.append(new_module(state, file, version, output.module), [
          ToGleam(module_text(module_uri(file), version, output.module)),
        ]),
      )
    }
  }
  let state =
    State(..state, documents: dict.insert(state.documents, file, document))
  // `gleam lsp` sends its diagnostics again only if they change. Thus, after
  // a change of the gleamfc diagnostics, show the previous ones.
  let show =
    is_skipped(previous)
    || document.errors != []
    || previous.errors != []
    || document.warnings != previous.warnings
  let actions = case show {
    True -> list.append(actions, [ToEditor(report(file, document))])
    False -> actions
  }
  // During an error, a caller can compile with arguments that are not complete.
  let is_correct_again = previous.errors != [] && document.errors == []
  case is_correct_again || document.views != previous.views {
    True -> change_callers(state, file, actions)
    False -> #(state, actions)
  }
}

/// Compiles the other open files again after a change of the view arguments
/// of `file`. A call of this component can then omit other arguments.
fn change_callers(
  state: State,
  file: String,
  actions: List(Action),
) -> #(State, List(Action)) {
  let module = string.drop_end(split_path(file).1, string.length(".gleamfc"))
  let callers =
    dict.to_list(state.documents)
    |> list.filter(fn(pair) {
      pair.0 != file && string.contains({ pair.1 }.source, module)
    })
  use #(state, actions), #(caller, document) <- list.fold(callers, #(
    state,
    actions,
  ))
  let is_same = case
    document.positions,
    compile(state, document.source, caller)
  {
    Some(positions), Ok(output) ->
      positions.generated_code(positions) == output.module
    _, _ -> False
  }
  use <- bool.guard(is_same, #(state, actions))
  let #(state, more) = change(state, caller, document.source)
  #(state, list.append(actions, more))
}

/// Writes the first version of a module that does not exist on disk.
fn new_module(
  state: State,
  file: String,
  version: Int,
  text: String,
) -> List(Action) {
  let is_component =
    string.contains(file, "/src/") && string.ends_with(file, ".gleamfc")
  case to_path(module_uri(file)) {
    Ok(path) if version == 1 && is_component ->
      case state.read(path) {
        Ok(_) -> []
        Error(Nil) -> [WriteModule(path:, text:)]
      }
    _ -> []
  }
}

fn compile(
  state: State,
  source: String,
  file: String,
) -> Result(compiler.Output, Diagnostic) {
  compile_with(source, file, component_source(state, file, _))
}

fn compile_with(
  source: String,
  file: String,
  components: fn(String) -> Result(String, Nil),
) -> Result(compiler.Output, Diagnostic) {
  let path = split_path(file).1
  compiler.compile_in_project(
    source:,
    path: "src/" <> path,
    module_name: string.drop_end(path, string.length(".gleamfc")),
    components:,
  )
}

/// The address of the generated module of a component file.
fn module_uri(file: String) -> String {
  string.drop_end(file, 2)
}

fn module_text(module: String, version: Int, text: String) -> JsonValue {
  case version {
    1 ->
      notification(
        "textDocument/didOpen",
        Object([
          #(
            "textDocument",
            Object([
              #("uri", String(module)),
              #("languageId", String("gleam")),
              #("version", Int(version)),
              #("text", String(text)),
            ]),
          ),
        ]),
      )
    _ ->
      notification(
        "textDocument/didChange",
        Object([
          #(
            "textDocument",
            Object([#("uri", String(module)), #("version", Int(version))]),
          ),
          #("contentChanges", Array([Object([#("text", String(text))])])),
        ]),
      )
  }
}

fn close(state: State, file: String) -> #(State, List(Action)) {
  let actions = case dict.get(state.documents, file) {
    Ok(Document(version:, ..)) if version > 0 -> [
      ToGleam(notification(
        "textDocument/didClose",
        Object([
          #("textDocument", Object([#("uri", String(module_uri(file)))])),
        ]),
      )),
    ]
    _ -> []
  }
  let state = State(..state, documents: dict.delete(state.documents, file))
  let actions = list.append(actions, [ToEditor(diagnostics(file, []))])
  // The file on the disk can have other arguments.
  change_callers(state, file, actions)
}

/// Gives a list of the names that fit at the cursor. In Gleam code, the list
/// comes from `gleam lsp`.
fn complete(
  state: State,
  message: JsonValue,
  id: JsonValue,
  file: String,
) -> #(State, List(Action)) {
  let method = "textDocument/completion"
  let list = in_markup(state, message, file, markup.complete)
  // In Gleam code, only a dot opens a list. The other signs are for markup.
  let sign =
    json_value.get_string(message, ["params", "context", "triggerCharacter"])
  use <- result.lazy_unwrap({
    use list <- result.map(list)
    #(state, [ToEditor(answer(id, list))])
  })
  use <- result.lazy_unwrap(ask_pattern(state, message, id, method, file))
  case sign {
    Ok(sign) if sign != "." -> #(state, [ToEditor(answer(id, Null))])
    _ -> ask(state, message, id, method, file)
  }
}

/// Asks for the patterns that fit at the cursor. The result is an error if the
/// cursor is not in a pattern of the markup.
fn ask_pattern(
  state: State,
  message: JsonValue,
  id: JsonValue,
  method: String,
  file: String,
) -> Result(#(State, List(Action)), Nil) {
  use document <- result.try(dict.get(state.documents, file))
  use at <- result.try(json_value.get(message, ["params", "position"]))
  use at <- result.try(positions.from_json(at))
  let source = string.replace(document.source, "\r\n", "\n")
  use question <- result.map(patterns.question(source, at))
  case question.trial {
    None -> #(state, [ToEditor(answer(id, Array([])))])
    Some(_) ->
      Typed(
        message:,
        id:,
        method:,
        file:,
        source: document.source,
        is_complete: False,
        hides_value: False,
        pattern: Some(question),
      )
      |> ask_typed(state, _)
  }
}

/// The answer to a rename or a search of a class. The result is an error if the
/// request is about something else.
fn about_class(
  state: State,
  message: JsonValue,
  id: JsonValue,
  method: String,
  file: String,
) -> Result(JsonValue, Nil) {
  let is_search =
    list.contains(
      [
        "textDocument/prepareRename",
        "textDocument/rename",
        "textDocument/references",
      ],
      method,
    )
  use <- bool.guard(!is_search, Error(Nil))
  use document <- result.try(dict.get(state.documents, file))
  use at <- result.try(json_value.get(message, ["params", "position"]))
  use at <- result.try(positions.from_json(at))
  let source = document.source
  use #(class, range) <- result.map(classes.at(source, at))
  case method {
    "textDocument/prepareRename" -> answer(id, positions.range_to_json(range))
    "textDocument/references" ->
      list.append(
        classes.uses(source, class),
        style.all_places_of(source, class),
      )
      |> list.map(fn(range) {
        Object([
          #("uri", String(file)),
          #("range", positions.range_to_json(range)),
        ])
      })
      |> Array
      |> answer(id, _)
    _ if document.errors != [] ->
      search.refuse(message, "Correct the error in this file first.")
    _ -> {
      let new_name =
        json_value.get_string(message, ["params", "newName"])
        |> result.unwrap("")
      case classes.rename(source, class, new_name) {
        Error(reason) -> search.refuse(message, reason)
        Ok(ranges) -> {
          let edits =
            list.map(ranges, fn(range) {
              Object([
                #("range", positions.range_to_json(range)),
                #("newText", String(new_name)),
              ])
            })
          let changes = Object([#(file, Array(edits))])
          answer(id, Object([#("changes", changes)]))
        }
      }
    }
  }
}

/// Answers a request about the name at the cursor. If `find` has no answer, the
/// answer comes from `gleam lsp`.
fn show(
  state: State,
  message: JsonValue,
  id: JsonValue,
  method: String,
  file: String,
  find: fn(String, Position, components.Project) -> Result(JsonValue, Nil),
) -> #(State, List(Action)) {
  case in_markup(state, message, file, find) {
    Ok(value) -> #(state, [ToEditor(answer(id, value))])
    Error(Nil) -> ask(state, message, id, method, file)
  }
}

/// Answers a request with only the text of the component file. This also works
/// if the text has an error.
fn in_markup(
  state: State,
  message: JsonValue,
  file: String,
  answer: fn(String, Position, components.Project) -> Result(JsonValue, Nil),
) -> Result(JsonValue, Nil) {
  use document <- result.try(dict.get(state.documents, file))
  use at <- result.try(json_value.get(message, ["params", "position"]))
  use at <- result.try(positions.from_json(at))
  let project =
    components.Project(
      source_of: source_of(state, file, _),
      modules: fn() { callable(state, file) },
      has_snippets: state.has_snippets,
    )
  string.replace(document.source, "\r\n", "\n") |> answer(at, project)
}

/// The modules that a component file can import and call: the other components
/// first, then the ordinary Gleam modules. Gleam does not permit an import of a
/// module that imports the component file.
fn callable(state: State, file: String) -> List(#(String, components.Source)) {
  let components =
    list.filter_map(modules(state, file), fn(module) {
      component_source(state, file, module) |> result.map(pair.new(module, _))
    })
  let known = set.from_list(list.map(components, pair.first))
  let gleam =
    list.filter(importable(state, file), fn(module) {
      !set.contains(known, module.name)
    })
  let importers =
    list.filter(gleam, fn(module) { module.is_own })
    |> list.map(fn(module) { #(module.name, module.source) })
    |> list.append(components)
    |> imports.importers(module_name(file), _)
  let components =
    list.map(components, pair.map_second(_, components.ComponentFile))
  list.map(gleam, fn(module) {
    #(module.name, components.GleamModule(module.source))
  })
  |> list.append(components, _)
  |> list.filter(fn(module) { !set.contains(importers, module.0) })
}

/// The modules of the other component files in the project of a file.
fn modules(state: State, file: String) -> List(String) {
  let #(folder, path) = split_path(file)
  case to_path(folder) {
    Error(Nil) -> []
    Ok(directory) -> {
      let files =
        state.files(string.drop_end(directory, 1)) |> list.sort(string.compare)
      use file <- list.filter_map(files)
      let name = text.drop_start(file, string.length(directory))
      case string.ends_with(name, ".gleamfc") && name != path {
        True -> Ok(string.drop_end(name, string.length(".gleamfc")))
        False -> Error(Nil)
      }
    }
  }
}

/// The address of the `src` directory of a component file, and the path of the
/// file from there.
fn split_path(file: String) -> #(String, String) {
  let path = case list.reverse(string.split(file, "/src/")) {
    [path, _, ..] -> path
    _ -> "component.gleamfc"
  }
  #(string.drop_end(file, string.length(path)), path)
}

/// The text of a module, for a call in `file`.
fn source_of(
  state: State,
  file: String,
  module: String,
) -> Result(components.Source, Nil) {
  component_source(state, file, module)
  |> result.map(components.ComponentFile)
  |> result.lazy_or(fn() {
    gleam_source(state, file, module) |> result.map(components.GleamModule)
  })
}

/// The text of the component file of a module. The text in the editor can be
/// newer than the file.
fn component_source(
  state: State,
  file: String,
  module: String,
) -> Result(String, Nil) {
  let file = split_path(file).0 <> module <> ".gleamfc"
  case dict.get(state.documents, file) {
    Ok(document) -> Ok(document.source)
    Error(Nil) -> to_path(file) |> result.try(state.read)
  }
}

/// The text of an ordinary Gleam module.
fn gleam_source(
  state: State,
  file: String,
  module: String,
) -> Result(String, Nil) {
  use source_directory <- result.try(to_path(split_path(file).0))
  let path = module <> ".gleam"
  use Nil <- result.try_recover(state.read(source_directory <> path))
  let root = string.drop_end(source_directory, string.length("src/"))
  use #(_, directory) <- list.find_map(dependencies(state, root))
  state.read(directory <> "src/" <> path)
}

/// Sends a request with a position to `gleam lsp`. If the position is not in
/// Gleam code, the answer is null.
fn ask(
  state: State,
  message: JsonValue,
  id: JsonValue,
  method: String,
  file: String,
) -> #(State, List(Action)) {
  let is_typed =
    method == "textDocument/completion"
    || method == "textDocument/signatureHelp"
  case dict.get(state.documents, file) {
    Ok(Document(source:, positions:, ..)) if is_typed -> {
      let hides_value =
        method == "textDocument/completion"
        && option.map(positions, hides_value(source, message, _)) == Some(True)
      let is_complete = positions != None
      Typed(
        message:,
        id:,
        method:,
        file:,
        source:,
        is_complete:,
        hides_value:,
        pattern: None,
      )
      |> ask_typed(state, _)
    }
    _ -> ask_correct(state, message, id, method, file)
  }
}

/// Asks with the correct module of each file.
fn ask_correct(
  state: State,
  message: JsonValue,
  id: JsonValue,
  method: String,
  file: String,
) -> #(State, List(Action)) {
  let #(state, actions) = ask_directly(state, message, id, method, file)
  case actions {
    [ToGleam(_), ..] -> {
      use state <- with_correct_module(state)
      #(state, actions)
    }
    _ -> #(state, actions)
  }
}

fn ask_directly(
  state: State,
  message: JsonValue,
  id: JsonValue,
  method: String,
  file: String,
) -> #(State, List(Action)) {
  let request = {
    use at <- result.map(generated_position(state, message, file))
    let params =
      json_value.get(message, ["params"]) |> result.unwrap(Object([]))
    let document = Object([#("uri", String(module_uri(file)))])
    json_value.set(
      message,
      "params",
      params
        |> json_value.set("textDocument", document)
        |> json_value.set("position", positions.to_json(at)),
    )
  }
  case request, method {
    // The answer needs the place in the component file.
    Ok(request), "textDocument/prepareRename"
    | Ok(request), "textDocument/completion"
    -> {
      let at = json_value.get(message, ["params", "position"])
      let file = file <> "#" <> json_value.to_string(result.unwrap(at, Null))
      #(expect(state, id, method, file), [ToGleam(request)])
    }
    Ok(request), _ -> #(expect(state, id, method, file), [ToGleam(request)])
    Error(Nil), _ -> #(state, [ToEditor(answer(id, Null))])
  }
}

// WHILE A PERSON TYPES --------------------------------------------------------

/// Asks a question about the text that a person types. An older question of the
/// same method that still waits gets an empty answer, because the editor no
/// longer needs it.
fn ask_typed(state: State, typed: Typed) -> #(State, List(Action)) {
  let #(old, waiting) =
    list.partition(state.waiting, fn(other) { other.method == typed.method })
  let old = list.map(old, fn(other) { ToEditor(answer(other.id, Null)) })
  let state = State(..state, waiting:)
  let needs_trial =
    !typed.is_complete || typed.hides_value || omits_argument(state, typed)
  let #(state, actions) = case needs_trial, state.trial {
    True, Some(_) -> #(
      State(..state, waiting: list.append(waiting, [typed])),
      [],
    )
    True, None ->
      ask_unfinished(state, typed)
      |> result.lazy_unwrap(fn() { ask_complete(state, typed) })
    False, _ -> ask_complete(state, typed)
  }
  #(state, list.append(old, actions))
}

/// True if the name before the cursor is a module and a value, for example
/// `issue` in `{issue.status_name(status)}`. If the module has the name after
/// the dot, `gleam lsp` does not list the fields of the value.
fn hides_value(
  source: String,
  message: JsonValue,
  positions: Positions,
) -> Bool {
  let name = {
    use at <- result.try(json_value.get(message, ["params", "position"]))
    use at <- result.try(positions.from_json(at))
    let source = string.replace(source, "\r\n", "\n")
    place.name_before_dot(positions.split_at(source, at).0)
  }
  case name {
    Ok(name) ->
      codegen.has_value(positions.views(positions), name)
      && {
        sfc.only_block(source, "script")
        |> result.map(fn(block) { codegen.imports(block.content) })
        |> result.unwrap([])
        |> list.any(fn(module) { module.1 == name })
      }
    Error(Nil) -> False
  }
}

/// True if a component call in a complete text does not have all its arguments.
fn omits_argument(state: State, typed: Typed) -> Bool {
  case dict.get(state.documents, typed.file) {
    Ok(Document(positions: Some(positions), ..)) ->
      components.omits_argument(
        typed.source,
        positions.views(positions),
        source_of(state, typed.file, _),
      )
    _ -> False
  }
}

/// Asks with no trial. If the text changed after the question, no module has
/// its positions, so the answer is empty.
fn ask_complete(state: State, typed: Typed) -> #(State, List(Action)) {
  let Typed(message:, id:, method:, file:, source:, ..) = typed
  case dict.get(state.documents, file) {
    // `gleam lsp` lists names that are not correct in a pattern.
    _ if typed.pattern != None -> #(state, [ToEditor(answer(id, Array([])))])
    Ok(document) if document.source == source ->
      ask_correct(state, message, id, method, file)
    _ -> #(state, [ToEditor(answer(id, Null))])
  }
}

/// Asks about code that is not complete. If gleamfc finds an error in the file,
/// there is no module for it, and if a call omits an argument, Gleam does not
/// know the types of the others. Thus, `gleam lsp` gets a trial module. After
/// the answer, it gets the correct module again or the next trial module.
fn ask_unfinished(
  state: State,
  typed: Typed,
) -> Result(#(State, List(Action)), Nil) {
  let Typed(message:, id:, method:, file:, is_complete:, ..) = typed
  use document <- result.try(dict.get(state.documents, file))
  use #(document, new_files) <- result.try(with_module(state, document, file))
  let source = string.replace(typed.source, "\r\n", "\n")
  use at <- result.try(json_value.get(message, ["params", "position"]))
  use at <- result.try(positions.from_json(at))
  let #(before, after) = positions.split_at(source, at)
  let name = place.rest_of_code_name(after)
  let pattern = option.then(typed.pattern, fn(question) { question.trial })
  use source <- result.try(case typed.hides_value, is_complete {
    _, _ if pattern != None ->
      option.map(pattern, fn(trial) { trial.source }) |> option.to_result(Nil)
    // With one more sign, the name is usually not in the module. Then
    // `gleam lsp` looks at the value too.
    True, _ ->
      complete_text.at(
        before <> name <> "_" <> text.drop_start(after, string.length(name)),
        at,
      )
    False, True -> Ok(source)
    False, False -> complete_text.at(source, at)
  })
  use output <- result.try(
    compile_with(source, file, fn(module) {
      source_of(state, file, module)
      |> result.map(components.with_optional_arguments(module, _))
    })
    |> result.replace_error(Nil),
  )
  // The call omits no argument that it needs.
  let is_correct =
    output.module == document.module && typed.source == document.source
  use <- bool.guard(is_correct, Error(Nil))
  let positions = positions.new(source:, generated: output.module, output:)
  let trial_state =
    with_document(
      state,
      file,
      Document(..document, source:, positions: Some(positions)),
    )
  let uri = module_uri(file)
  let pattern =
    option.map(
      pattern,
      patterns.in_module(_, positions.generated(positions, _)),
    )
  use #(state, question) <- result.map(case pattern {
    Some(trial) -> {
      use patterns.Trial(at:, ..) <- result.map(trial)
      let question = action_question(id, uri, Range(at, at))
      #(expect(trial_state, id, method, file), [ToGleam(question)])
    }
    None -> {
      use _ <- result.map(generated_position(trial_state, message, file))
      ask_directly(trial_state, message, id, method, file)
    }
  })
  let version = document.version + 1
  let newest =
    dict.get(state.held, uri) |> result.map(pair.second) |> result.unwrap(None)
  let trial =
    Trial(
      key: json_value.to_string(id),
      file:,
      positions:,
      end: positions.after(at, name),
      pattern: option.map(typed.pattern, fn(question) {
        let trial = option.then(pattern, option.from_result)
        patterns.Question(..question, trial:)
      }),
      is_restored: False,
    )
  let held = dict.insert(state.held, uri, #(Null, newest))
  let state =
    State(..state, trial: Some(trial), held:)
    |> with_document(file, Document(..document, version:))
  let module = ToGleam(module_text(uri, version, output.module))
  #(state, list.flatten([new_files, [module], question]))
}

/// Does something that needs the correct module of each file in `gleam lsp`.
fn with_correct_module(
  state: State,
  next: fn(State) -> #(State, List(Action)),
) -> #(State, List(Action)) {
  let #(state, before) = restore(state)
  let #(state, actions) = next(state)
  #(state, list.append(before, actions))
}

/// Gives `gleam lsp` the correct module in place of the trial module.
fn restore(state: State) -> #(State, List(Action)) {
  case state.trial {
    Some(Trial(is_restored: False, ..) as trial) -> {
      let uri = module_uri(trial.file)
      let #(state, actions) = case dict.get(state.documents, trial.file) {
        Ok(document) if document.version > 0 -> {
          let version = document.version + 1
          #(with_document(state, trial.file, Document(..document, version:)), [
            ToGleam(module_text(uri, version, document.module)),
          ])
        }
        // The editor closed the file.
        _ -> #(state, [])
      }
      let last_id = String("gleamfc-held-" <> trial.key)
      let newest =
        dict.get(state.held, uri)
        |> result.map(pair.second)
        |> result.unwrap(None)
      let held = dict.insert(state.held, uri, #(last_id, newest))
      let trial = Some(Trial(..trial, is_restored: True))
      #(
        State(..state, trial:, held:),
        list.append(actions, [ToGleam(last_question(last_id, uri))]),
      )
    }
    _ -> #(state, [])
  }
}

/// Stops a question that still waits. `gleam lsp` answers all others.
fn cancel(state: State, message: JsonValue) -> #(State, List(Action)) {
  let id = json_value.get(message, ["params", "id"])
  let #(stopped, waiting) =
    list.partition(state.waiting, fn(typed) { Ok(typed.id) == id })
  let actions =
    list.map(stopped, fn(typed) { ToEditor(answer(typed.id, Null)) })
  #(State(..state, waiting:), actions)
}

/// Finds a correct module for a file that had an error from the start. It is the
/// generated module on the disk. If there is none, only the script makes a new
/// one, because `gleam lsp` needs a file for each module.
fn with_module(
  state: State,
  document: Document,
  file: String,
) -> Result(#(Document, List(Action)), Nil) {
  use <- bool.guard(document.version > 0, Ok(#(document, [])))
  use path <- result.try(to_path(module_uri(file)))
  case state.read(path) {
    Ok(module) ->
      case string.starts_with(module, codegen.header_prefix) {
        True -> Ok(#(Document(..document, module:), []))
        False -> Error(Nil)
      }
    Error(Nil) -> {
      let script = complete_text.only_script(document.source)
      use output <- result.map(
        compile(state, script, file) |> result.replace_error(Nil),
      )
      let module = output.module
      #(Document(..document, module:), new_module(state, file, 1, module))
    }
  }
}

/// A question with a short answer. `gleam lsp` answers after it read the module.
fn last_question(id: JsonValue, uri: String) -> JsonValue {
  let params =
    Object([
      #("textDocument", Object([#("uri", String(uri))])),
      #("position", positions.to_json(Position(0, 0))),
    ])
  Object([
    #("jsonrpc", String("2.0")),
    #("id", id),
    #("method", String("textDocument/hover")),
    #("params", params),
  ])
}

fn with_document(state: State, file: String, document: Document) -> State {
  State(..state, documents: dict.insert(state.documents, file, document))
}

/// The position in the generated module for the position of a request.
fn generated_position(
  state: State,
  message: JsonValue,
  file: String,
) -> Result(Position, Nil) {
  use document <- result.try(dict.get(state.documents, file))
  use positions <- result.try(option.to_result(document.positions, Nil))
  use at <- result.try(json_value.get(message, ["params", "position"]))
  use at <- result.try(positions.from_json(at))
  let generated = positions.generated_name(positions, at)
  case json_value.get_string(message, ["method"]) {
    // The answer has a range, and it must be at the cursor.
    Ok("textDocument/hover") -> positions.generated(positions, at)
    Ok("textDocument/rename") | Ok("textDocument/prepareRename") ->
      positions.word(positions, at) |> result.try(fn(_) { generated })
    _ -> generated
  }
}

/// Asks for the arguments of a new view for the selected markup. `gleam lsp`
/// gets a trial module for the question, and then the correct module again.
fn ask_arguments(
  state: State,
  message: JsonValue,
  id: JsonValue,
  file: String,
) -> Result(#(State, List(Action)), Nil) {
  use <- bool.guard(!permits_kind(message, "refactor.extract"), Error(Nil))
  use document <- result.try(dict.get(state.documents, file))
  use positions <- result.try(option.to_result(document.positions, Nil))
  use range <- result.try(json_value.get(message, ["params", "range"]))
  use range <- result.try(positions.range_from_json(range))
  // With an error, Gleam does not know all types.
  let has_error =
    state.syntax_errors != []
    || list.any(document.gleam_diagnostics, fn(item) {
      json_value.get(item, ["severity"]) == Ok(Int(1))
    })
  use <- bool.guard(range.start == range.end || has_error, Error(Nil))
  use selection <- result.try(new_view.selection(document.source, range))
  use trial <- result.try(
    compile(state, new_view.trial(selection), file)
    |> result.replace_error(Nil),
  )
  let trial = trial.module
  use range <- result.map(new_view.trial_range(trial))

  let uri = module_uri(file)
  let question_id = String("gleamfc-view-" <> json_value.to_string(id))
  let question = action_question(question_id, uri, range)
  let version = document.version + 2
  let document = Document(..document, version:)
  let selected = Selected(message:, file:, selection:, trial:)
  let key = json_value.to_string(question_id)
  let state =
    State(
      ..state,
      documents: dict.insert(state.documents, file, document),
      selections: dict.insert(state.selections, key, selected),
    )
  #(state, [
    ToGleam(module_text(uri, version - 1, trial)),
    ToGleam(question),
    ToGleam(module_text(uri, version, positions.generated_code(positions))),
  ])
}

/// Asks for the fields of the missing messages, if one of them is at the
/// cursor. As in `ask_arguments`, `gleam lsp` gets a trial module. `actions`
/// has the other actions. With their answer, Gleam also gave the errors of the
/// last text.
fn ask_messages(
  state: State,
  id: JsonValue,
  file: String,
  range: Result(Range, Nil),
  actions: JsonValue,
) -> Result(#(State, List(Action)), Nil) {
  use range <- result.try(range)
  use document <- result.try(dict.get(state.documents, file))
  use positions <- result.try(option.to_result(document.positions, Nil))
  let missing = missing_messages(document, positions)
  let is_compiled = is_compiled(state, module_uri(file))
  use <- bool.guard(missing == [] || !is_compiled, Error(Nil))
  use owner <- result.try(
    messages.owner(document.source, fn(module) {
      // A component file with its own `Msg` has local state.
      case component_source(state, file, module) {
        Ok(_) -> Error(Nil)
        Error(Nil) -> {
          use path <- result.try(to_path(split_path(file).0))
          state.read(path <> module <> ".gleam")
        }
      }
    }),
  )
  let missing =
    list.filter(missing, fn(item) {
      case { item.0 }.module, owner {
        None, _ -> True
        Some(module), messages.Module(name:, ..) -> module == name
        Some(_), _ -> False
      }
    })
  use #(here, _) <- result.map(
    list.find(missing, fn(item) { tokens.touches(item.1, range) }),
  )
  let missing =
    list.map(missing, fn(item) { item.0 })
    |> list.fold([], fn(found: List(messages.Missing), item) {
      case list.any(found, fn(other) { other.name == item.name }) {
        True -> found
        False -> [item, ..found]
      }
    })
    |> list.reverse
  let trial =
    messages.trial(
      owner,
      positions.generated_code(positions),
      positions.views(positions),
      missing,
    )

  let uri = module_uri(file)
  let questions =
    list.index_map(trial.missing, fn(missing, index) {
      let id =
        "gleamfc-message-"
        <> int.to_string(index)
        <> "-"
        <> json_value.to_string(id)
      #(String(id), missing)
    })
  let version = document.version + 2
  let document = Document(..document, version:)
  let waiting =
    list.map(questions, fn(question) { #(question.0, { question.1 }.name) })
  let imported =
    list.filter(missing, fn(missing) { missing.module == None })
    |> list.map(fn(missing) { missing.name })
  let unknown =
    Unknown(
      id:,
      actions:,
      file:,
      owner:,
      name: here.name,
      imported:,
      waiting:,
      variants: [],
    )
  let key = json_value.to_string(id)
  let state =
    State(
      ..state,
      documents: dict.insert(state.documents, file, document),
      unknown_messages: dict.insert(state.unknown_messages, key, unknown),
    )
  #(
    state,
    list.flatten([
      [ToGleam(module_text(uri, version - 1, trial.module))],
      list.map(questions, fn(question) {
        ToGleam(action_question(question.0, uri, { question.1 }.at))
      }),
      [ToGleam(module_text(uri, version, positions.generated_code(positions)))],
    ]),
  )
}

/// The constructors in the markup that Gleam does not know, with their places
/// in the component file.
fn missing_messages(
  document: Document,
  positions: Positions,
) -> List(#(messages.Missing, Range)) {
  use item <- list.filter_map(document.gleam_diagnostics)
  use text <- result.try(json_value.get_string(item, ["message"]))
  use at <- result.try(json_value.get(item, ["range"]))
  use at <- result.try(positions.range_from_json(at))
  use missing <- result.try(messages.missing(text, at))
  use place <- result.try(positions.source_range(positions, at))
  case positions.is_in_script(positions, at.start) {
    True -> Error(Nil)
    False -> Ok(#(missing, place))
  }
}

fn action_question(id: JsonValue, uri: String, range: Range) -> JsonValue {
  Object([
    #("jsonrpc", String("2.0")),
    #("id", id),
    #("method", String(code_action)),
    #(
      "params",
      Object([
        #("textDocument", Object([#("uri", String(uri))])),
        #("range", positions.range_to_json(range)),
        #("context", Object([#("diagnostics", Array([]))])),
      ]),
    ),
  ])
}

/// Keeps the answer to a question of `ask_messages`. After the last answer,
/// the editor gets its answer.
fn message_answered(
  state: State,
  id: JsonValue,
  reply: JsonValue,
) -> #(State, List(Action)) {
  let found =
    dict.to_list(state.unknown_messages)
    |> list.find_map(fn(entry) {
      use name <- result.map(list.key_find({ entry.1 }.waiting, id))
      #(entry.0, entry.1, name)
    })
  case found {
    // The file changed.
    Error(Nil) -> #(state, [])
    Ok(#(key, unknown, name)) -> {
      let waiting = list.filter(unknown.waiting, fn(item) { item.0 != id })
      let source =
        dict.get(state.documents, unknown.file)
        |> result.map(fn(document) { document.source })
        |> result.unwrap("")
      let variants = case
        json_value.get(reply, ["result"])
        |> result.try(messages.variant(unknown.owner, source, name, _))
      {
        Ok(variant) -> [#(name, variant), ..unknown.variants]
        Error(Nil) -> unknown.variants
      }
      let unknown = Unknown(..unknown, waiting:, variants:)
      let others = dict.delete(state.unknown_messages, key)
      case waiting {
        [_, ..] -> {
          let unknown_messages = dict.insert(others, key, unknown)
          #(State(..state, unknown_messages:), [])
        }
        [] -> {
          let own = message_actions(state, unknown)
          let actions = case own, unknown.actions {
            [], actions -> actions
            _, Array(actions) ->
              // For a message, Gleam has an action that changes only the type.
              list.filter(actions, fn(action) {
                !messages.is_generated_variant(action)
              })
              |> list.append(own, _)
              |> Array
            _, _ -> Array(own)
          }
          #(State(..state, unknown_messages: others), [
            ToEditor(answer(unknown.id, actions)),
          ])
        }
      }
    }
  }
}

fn request_id(message: JsonValue) -> JsonValue {
  json_value.get(message, ["id"]) |> result.unwrap(Null)
}

/// The actions that add the message at the cursor, or all missing messages.
fn message_actions(state: State, unknown: Unknown) -> List(JsonValue) {
  let Unknown(file:, owner:, name:, ..) = unknown
  let action = fn(title, variants, is_preferred) {
    use document <- result.try(dict.get(state.documents, file))
    let names = list.map(variants, pair.first)
    let imported = list.filter(names, list.contains(unknown.imported, _))
    let codes = list.map(variants, pair.second)
    use change <- result.map(messages.change(
      owner,
      document.source,
      codes,
      imported,
    ))
    let module = case owner {
      messages.Module(name:, ..) -> split_path(file).0 <> name <> ".gleam"
      _ -> ""
    }
    let changes =
      list.filter(
        [#(file, change.component), #(module, change.module)],
        fn(item) { item.1 != [] },
      )
      |> list.map(pair.map_second(_, Array))
    Object([
      #("title", String(title)),
      #("kind", String("quickfix")),
      #("isPreferred", Bool(is_preferred)),
      #("edit", Object([#("changes", Object(changes))])),
    ])
  }
  let all = list.reverse(unknown.variants)
  let one = {
    use variant <- result.try(list.key_find(unknown.variants, name))
    let title = case owner {
      messages.Script -> "Add the message `" <> variant <> "`"
      messages.NewType -> "Add the type `Msg` with `" <> variant <> "`"
      messages.Module(name: module, ..) ->
        "Add the message `" <> variant <> "` to `" <> module <> "`"
    }
    action(title, [#(name, variant)], True)
  }
  let count = list.length(all)
  case one {
    Error(Nil) -> []
    Ok(one) if count < 2 -> [one]
    Ok(one) -> {
      let title = "Add all " <> int.to_string(count) <> " missing messages"
      [one, ..result.values([action(title, all, False)])]
    }
  }
}

/// False if the editor asks only for other kinds of actions, for example to
/// sort the imports when it saves a file.
fn permits_kind(message: JsonValue, kind: String) -> Bool {
  case json_value.get(message, ["params", "context", "only"]) {
    Ok(Array(kinds)) ->
      list.any(kinds, fn(wanted) {
        case wanted {
          String("") -> True
          String(wanted) ->
            wanted == kind || string.starts_with(kind, wanted <> ".")
          _ -> False
        }
      })
    _ -> True
  }
}

/// The action that moves the selection into a new view. `arguments` is the
/// answer of Gleam.
fn new_view_action(
  state: State,
  selected: Selected,
  arguments: JsonValue,
) -> Result(JsonValue, Nil) {
  let Selected(file:, selection:, trial:, ..) = selected
  let source = selection.before <> selection.markup <> selection.after
  let name = new_view.free_name(source)
  let find_module = fn(module, type_name) {
    let found =
      imports.modules_of_type(
        type_name,
        module_name(file),
        importable(state, file),
      )
      |> list.filter(fn(name) {
        list.last(string.split(name, "/")) == Ok(module)
      })
    case found {
      [module] -> Ok(module)
      _ -> Error(Nil)
    }
  }
  use arguments <- result.try(new_view.arguments(arguments))
  use edits <- result.try(new_view.edits(
    selection,
    name,
    arguments,
    find_module,
  ))
  use output <- result.try(
    compile(state, actions.applied(source, edits), file)
    |> result.replace_error(Nil),
  )
  case new_view.has_same_code(trial, output.module) {
    False -> Error(Nil)
    True ->
      Ok(
        Object([
          #("title", String("Move to a new view `" <> name <> "`")),
          #("kind", String("refactor.extract")),
          #("edit", Object([#("changes", Object([#(file, Array(edits))]))])),
        ]),
      )
  }
}

/// Asks for the code actions of a range. The diagnostics of the editor have
/// positions in the component file, and Gleam does not need them.
fn ask_actions(
  state: State,
  message: JsonValue,
  id: JsonValue,
  file: String,
) -> #(State, List(Action)) {
  let request = {
    use document <- result.try(dict.get(state.documents, file))
    use positions <- result.try(option.to_result(document.positions, Nil))
    use range <- result.try(json_value.get(message, ["params", "range"]))
    use range <- result.try(positions.range_from_json(range))
    use start <- result.map(positions.generated(positions, range.start))
    let end = positions.generated(positions, range.end) |> result.unwrap(start)
    let end = case positions.compare_positions(end, start) {
      order.Lt -> start
      _ -> end
    }
    let context =
      json_value.get(message, ["params", "context"])
      |> result.unwrap(Object([]))
      |> json_value.set("diagnostics", Array([]))
    json_value.set(
      message,
      "params",
      Object([
        #("textDocument", Object([#("uri", String(module_uri(file)))])),
        #("range", positions.range_to_json(Range(start, end))),
        #("context", context),
      ]),
    )
  }
  let range = json_value.get(message, ["params", "range"])
  case request {
    // The answer also gets the actions of gleamfc for the range.
    Ok(request) -> {
      let file = file <> "#" <> json_value.to_string(result.unwrap(range, Null))
      #(expect(state, id, code_action, file), [ToGleam(request)])
    }
    Error(Nil) -> {
      let actions =
        own_actions(state, file, result.try(range, positions.range_from_json))
      let #(state, actions) = add_prepared(state, id, Array(actions))
      #(state, [ToEditor(answer(id, actions))])
    }
  }
}

/// Keeps some actions until Gleam gives the other actions of the request.
fn with_prepared(state: State, key: String, actions: List(JsonValue)) -> State {
  let prepared_actions = dict.insert(state.prepared_actions, key, actions)
  State(..state, prepared_actions:)
}

/// Adds the actions of `with_prepared` to the other actions.
fn add_prepared(
  state: State,
  id: JsonValue,
  actions: JsonValue,
) -> #(State, JsonValue) {
  let key = json_value.to_string(id)
  let prepared_actions = dict.delete(state.prepared_actions, key)
  let all = case dict.get(state.prepared_actions, key), actions {
    Ok(prepared), Array(actions) -> Array(list.append(prepared, actions))
    Ok([_, ..] as prepared), Null -> Array(prepared)
    _, _ -> actions
  }
  #(State(..state, prepared_actions:), all)
}

/// The actions of gleamfc for a range of a component file.
fn own_actions(
  state: State,
  file: String,
  range: Result(Range, Nil),
) -> List(JsonValue) {
  let actions = {
    use range <- result.try(range)
    use document <- result.map(dict.get(state.documents, file))
    let corrections = correction_actions(state, file, document, range)
    let others = module_actions(state, file, document, range)
    list.append(corrections, others)
  }
  result.unwrap(actions, [])
}

/// The actions that need a generated module, so the file has no gleamfc error.
fn module_actions(
  state: State,
  file: String,
  document: Document,
  range: Range,
) -> List(JsonValue) {
  let actions = {
    use positions <- result.map(option.to_result(document.positions, Nil))
    list.flatten([
      class_actions(file, document, range),
      import_actions(state, file, document, positions, range),
      block_actions(state, file, document, positions, range),
    ])
  }
  result.unwrap(actions, [])
}

/// The actions that change the syntax of another framework: one for the mistake
/// in the range, and one for all mistakes of the file.
fn correction_actions(
  state: State,
  file: String,
  document: Document,
  range: Range,
) -> List(JsonValue) {
  let source = document.source
  let compile = fn(source) {
    case compile(state, source, file) {
      Ok(output) -> Messages([], output.warnings)
      Error(first) -> {
        let #(errors, warnings) = compiler.messages(source:, first:)
        Messages(errors:, warnings:)
      }
    }
  }
  let messages = Messages(document.errors, document.warnings)
  let old = Checked(source:, messages:)
  let action = fn(title, edits, is_preferred) {
    Object([
      #("title", String(title)),
      #("kind", String("quickfix")),
      #("isPreferred", Bool(is_preferred)),
      #("edit", Object([#("changes", Object([#(file, Array(edits))]))])),
    ])
  }
  let here = {
    use error <- list.filter_map(list.append(document.errors, document.warnings))
    use found <- result.try(corrections.correction(source, error))
    // For a component call, the message is at its start, and the mistake can
    // be some lines after it.
    let start = place_of(source, error)
    let end = case positions.compare_positions(found.place.end, start.end) {
      order.Gt -> found.place.end
      _ -> start.end
    }
    let is_here = tokens.touches(Range(start.start, end), range)
    use <- bool.guard(!is_here, Error(Nil))
    use _ <- result.map(corrections.corrected(old, found, error, compile))
    action(found.title, list.map(found.edits, actions.to_json), True)
  }
  use <- bool.guard(here == [], [])
  let #(text, count) = corrections.all(old, compile)
  use <- bool.guard(count < 2, here)
  let title =
    "Correct all "
    <> int.to_string(count)
    <> " mistakes from other frameworks in this file"
  list.append(here, [action(title, changed_lines(source, text), False)])
}

/// The actions that correct a misspelled class. If no element uses the class of
/// the rule, the error can also be in the rule.
fn class_actions(
  file: String,
  document: Document,
  range: Range,
) -> List(JsonValue) {
  use warning <- list.flat_map(document.warnings)
  let found = {
    use names <- result.try(misspelled.correction(warning.message))
    let place = place_of(document.source, warning)
    case tokens.touches(place, range) {
      True -> Ok(#(names.0, names.1, place))
      False -> Error(Nil)
    }
  }
  case found {
    Error(Nil) -> []
    Ok(#(class, similar, place)) -> {
      let source = document.source
      let can_change_rule =
        classes.uses(source, similar) == [] && !style.is_global(source, similar)
      let title = "Change `" <> class <> "` to `" <> similar <> "`"
      let in_markup =
        new_name(file, title, [place], similar, is_only: !can_change_rule)
      let title = "Change the rule `." <> similar <> "` to `." <> class <> "`"
      let places = style.all_places_of(source, similar)
      case can_change_rule {
        True -> [
          in_markup,
          new_name(file, title, places, class, is_only: False),
        ]
        False -> [in_markup]
      }
    }
  }
}

fn new_name(
  file: String,
  title: String,
  places: List(Range),
  name: String,
  is_only is_only: Bool,
) -> JsonValue {
  let edits =
    list.map(places, fn(place) {
      Object([
        #("range", positions.range_to_json(place)),
        #("newText", String(name)),
      ])
    })
  Object([
    #("title", String(title)),
    #("kind", String("quickfix")),
    #("isPreferred", Bool(is_only)),
    #("edit", Object([#("changes", Object([#(file, Array(edits))]))])),
  ])
}

/// The actions that import a missing name in a range of a component file.
fn import_actions(
  state: State,
  file: String,
  document: Document,
  positions: Positions,
  range: Range,
) -> List(JsonValue) {
  let missing =
    list.filter_map(document.gleam_diagnostics, fn(item) {
      use message <- result.try(json_value.get_string(item, ["message"]))
      use missing <- result.try(imports.missing(message))
      let item = gleam_diagnostic(positions, item)
      use place <- result.try(json_value.get(item, ["range"]))
      use place <- result.try(positions.range_from_json(place))
      case tokens.touches(place, range) {
        True -> Ok(missing)
        False -> Error(Nil)
      }
    })
    |> list.unique
  use <- bool.guard(missing == [], [])
  let own = module_name(file)
  let modules = importable(state, file)
  use missing <- list.flat_map(missing)
  imports.actions(missing, file, document.source, own, modules)
}

/// The actions that change a `{#case}` with an empty branch into an `{#if}`.
fn block_actions(
  state: State,
  file: String,
  document: Document,
  positions: Positions,
  range: Range,
) -> List(JsonValue) {
  use <- bool.guard(document.errors != [], [])
  let missing = missing_patterns(document, positions)
  let source = string.replace(document.source, "\r\n", "\n")
  use change <- list.filter_map(case_to_if.changes(source, range))
  // An `{#if}` hides a missing pattern, so Gleam must not report one.
  let misses_pattern = list.any(missing, tokens.touches(_, change.block))
  use <- bool.guard(misses_pattern, Error(Nil))
  let before = positions.split_at(source, change.block.start).0
  let after = positions.split_at(source, change.block.end).1
  use _ <- result.map(
    compile(state, before <> change.text <> after, file)
    |> result.replace_error(Nil),
  )
  let edit =
    Object([
      #("range", positions.range_to_json(change.block)),
      #("newText", String(change.text)),
    ])
  Object([
    #("title", String("Change to `{#if " <> change.condition <> "}`")),
    #("kind", String("refactor.rewrite")),
    #("edit", Object([#("changes", Object([#(file, Array([edit]))]))])),
  ])
}

/// The places where Gleam reports a missing pattern.
fn missing_patterns(document: Document, positions: Positions) -> List(Range) {
  use item <- list.filter_map(document.gleam_diagnostics)
  use message <- result.try(json_value.get_string(item, ["message"]))
  case string.starts_with(message, "Inexhaustive patterns") {
    True ->
      json_value.get(gleam_diagnostic(positions, item), ["range"])
      |> result.try(positions.range_from_json)
    False -> Error(Nil)
  }
}

fn module_name(file: String) -> String {
  string.drop_end(split_path(file).1, string.length(".gleamfc"))
}

/// The modules of the project, and the public modules of its dependencies.
fn importable(state: State, file: String) -> List(imports.Module) {
  case to_path(split_path(file).0) {
    Error(Nil) -> []
    Ok(source_directory) -> {
      let root = string.drop_end(source_directory, string.length("src/"))
      let own = gleam_modules(state, source_directory, True, [])
      use modules, #(name, directory) <- list.fold(
        dependencies(state, root),
        own,
      )
      let internal = internal_modules(state, name, directory)
      gleam_modules(state, directory <> "src/", False, internal)
      |> list.append(modules, _)
    }
  }
}

/// The name and the directory of each dependency in `gleam.toml`. Gleam gives a
/// warning for an import from another package.
fn dependencies(state: State, root: String) -> List(#(String, String)) {
  let packages =
    configuration(state, root)
    |> result.try(fn(toml) {
      tom.get_table(toml, ["dependencies"]) |> result.replace_error(Nil)
    })
    |> result.unwrap(dict.new())
  use #(name, value) <- list.map(dict.to_list(packages) |> list.sort(by_name))
  let path = case value {
    tom.InlineTable(table) | tom.Table(table) ->
      tom.get_string(table, ["path"]) |> result.replace_error(Nil)
    _ -> Error(Nil)
  }
  case path {
    Ok("/" <> _ as path) -> #(name, path <> "/")
    Ok(path) -> #(name, root <> path <> "/")
    Error(Nil) -> #(name, root <> "build/packages/" <> name <> "/")
  }
}

fn configuration(
  state: State,
  directory: String,
) -> Result(Dict(String, tom.Toml), Nil) {
  use text <- result.try(state.read(directory <> "gleam.toml"))
  tom.parse(text) |> result.replace_error(Nil)
}

/// The modules that a package hides from its documentation. A name can end
/// with `*`.
fn internal_modules(
  state: State,
  name: String,
  directory: String,
) -> List(String) {
  let names = {
    use toml <- result.try(configuration(state, directory))
    use items <- result.map(
      tom.get_array(toml, ["internal_modules"]) |> result.replace_error(Nil),
    )
    use item <- list.filter_map(items)
    tom.as_string(item) |> result.replace_error(Nil)
  }
  // The names that Gleam uses if the package gives none.
  result.unwrap(names, [name <> "/internal", name <> "/internal/*"])
}

/// The standard library comes first.
fn by_name(a: #(String, a), b: #(String, a)) -> order.Order {
  case a.0, b.0 {
    "gleam_stdlib", _ -> order.Lt
    _, "gleam_stdlib" -> order.Gt
    a, b -> string.compare(a, b)
  }
}

fn gleam_modules(
  state: State,
  directory: String,
  is_own: Bool,
  internal: List(String),
) -> List(imports.Module) {
  use path <- list.filter_map(
    state.files(directory) |> list.sort(string.compare),
  )
  use <- bool.guard(!string.ends_with(path, ".gleam"), Error(Nil))
  // `simplifile` can give a path with two slashes.
  let name =
    text.drop_start(path, string.length(directory) - 1)
    |> string.split("/")
    |> list.filter(fn(part) { part != "" })
    |> string.join("/")
    |> string.drop_end(string.length(".gleam"))
  let is_internal = {
    use pattern <- list.any(internal)
    case string.split_once(pattern, "*") {
      Ok(#(start, _)) -> string.starts_with(name, start)
      Error(Nil) -> name == pattern
    }
  }
  use <- bool.guard(is_internal, Error(Nil))
  use source <- result.map(state.read(path))
  imports.Module(name:, source:, is_own:)
}

// SEARCHES --------------------------------------------------------------------

fn start_search(
  state: State,
  message: JsonValue,
  id: JsonValue,
  file: String,
) -> #(State, List(Action)) {
  let document = dict.get(state.documents, file)
  let has_error = case document {
    Ok(document) -> document.errors != []
    Error(Nil) -> False
  }
  let place = {
    use at <- result.try(generated_position(state, message, file))
    use document <- result.try(document)
    use positions <- result.map(option.to_result(document.positions, Nil))
    #(positions, at)
  }
  case place {
    Ok(#(positions, at)) ->
      do(state, search.start(message, module_uri(file), positions, at))
    Error(Nil) if has_error -> {
      let reason = "Correct the error in this file first."
      #(state, [ToEditor(search.refuse(message, reason))])
    }
    Error(Nil) -> #(state, [ToEditor(answer(id, Null))])
  }
}

fn do(state: State, step: search.Step) -> #(State, List(Action)) {
  case step {
    search.Finish(message:) -> #(state, [ToEditor(message)])
    search.Send(message:, search:) -> {
      let id = json_value.get(message, ["id"]) |> result.unwrap(Null)
      let searches =
        dict.insert(state.searches, json_value.to_string(id), search)
      #(State(..state, searches:), [ToGleam(message)])
    }
  }
}

/// Stops each search. After a change of a file, its places are not correct.
fn stop_searches(state: State) -> #(State, List(Action)) {
  let actions =
    dict.values(state.searches)
    |> list.map(fn(search) {
      search.request(search)
      |> search.refuse("A file changed. Do this again.")
      |> ToEditor
    })
  #(State(..state, searches: dict.new()), actions)
}

/// The answer to each open request for code actions becomes null, because its
/// edits are for the previous text.
fn stop_actions(state: State) -> #(State, List(Action)) {
  let pending = {
    use _, request <- dict.map_values(state.pending)
    case request {
      #(method, file) if method == code_action -> #("", file)
      _ -> request
    }
  }
  let answers =
    list.append(
      list.map(dict.values(state.selections), fn(selected) {
        request_id(selected.message)
      }),
      list.map(dict.values(state.unknown_messages), fn(unknown) { unknown.id }),
    )
    |> list.map(fn(id) { ToEditor(answer(id, Null)) })
  let state =
    State(
      ..state,
      pending:,
      selections: dict.new(),
      unknown_messages: dict.new(),
      prepared_actions: dict.new(),
    )
  #(state, answers)
}

// FROM GLEAM ------------------------------------------------------------------

/// Handles one message from `gleam lsp`.
pub fn from_gleam(state: State, message: JsonValue) -> #(State, List(Action)) {
  let compiled = compiled.received(state.compiled, message)
  State(..state, compiled:) |> replied(message) |> follow
}

fn replied(state: State, message: JsonValue) -> #(State, List(Action)) {
  let id = json_value.get(message, ["id"])
  case json_value.get_string(message, ["method"]), id {
    Ok("textDocument/publishDiagnostics"), _ -> {
      let uri =
        json_value.get_string(message, ["params", "uri"]) |> result.unwrap("")
      case dict.get(state.held, uri) {
        Ok(#(last_id, _)) -> {
          let held = dict.insert(state.held, uri, #(last_id, Some(message)))
          #(State(..state, held:), [])
        }
        Error(Nil) -> diagnosed(state, message)
      }
    }
    Error(Nil), Ok(String("gleamfc-held-" <> _) as id) -> release(state, id)
    Error(Nil), Ok(String("gleamfc-read-" <> _)) -> #(state, [])
    Error(Nil), Ok(String("gleamfc-view-" <> _) as id) -> {
      use state <- with_correct_module(state)
      let key = json_value.to_string(id)
      case dict.get(state.selections, key) {
        Ok(selected) -> {
          let selections = dict.delete(state.selections, key)
          let state = State(..state, selections:)
          let id = request_id(selected.message)
          let module = module_uri(selected.file)
          let action = {
            let is_blocked = compiled.is_blocked(state.compiled, module)
            use <- bool.guard(is_blocked, Error(Nil))
            json_value.get(message, ["result"])
            |> result.try(new_view_action(state, selected, _))
          }
          with_prepared(
            state,
            json_value.to_string(id),
            result.values([action]),
          )
          |> ask_actions(selected.message, id, selected.file)
        }
        // The file changed.
        Error(Nil) -> #(state, [])
      }
    }
    Error(Nil), Ok(String("gleamfc-message-" <> _) as id) -> {
      use state <- with_correct_module(state)
      message_answered(state, id, message)
    }
    Error(Nil), Ok(String("gleamfc-" <> _) as id) -> {
      use state <- with_correct_module(state)
      let key = json_value.to_string(id)
      let rest = State(..state, searches: dict.delete(state.searches, key))
      case dict.get(state.searches, key) {
        Ok(search) ->
          case search.is_rename(search), rename_obstacle(state) {
            True, Ok(reason) -> {
              let request = search.request(search)
              #(rest, [ToEditor(search.refuse(request, reason))])
            }
            _, _ ->
              do(rest, search.answered(search, message, module_at(rest, _)))
          }
        // The search stopped.
        Error(Nil) -> #(state, [])
      }
    }
    Error(Nil), Ok(id) -> {
      let key = json_value.to_string(id)
      let pending = dict.delete(state.pending, key)
      let request = dict.get(state.pending, key)
      let state = State(..state, pending:)
      case request, json_value.get(message, ["result"]) {
        Ok(#(method, file)), Ok(result) if method == code_action -> {
          use state <- with_correct_module(state)
          let #(state, actions) =
            add_prepared(state, id, answered(state, method, file, result))
          let #(file, range) =
            string.split_once(file, "#") |> result.unwrap(#(file, ""))
          let range =
            json_value.parse(range) |> result.try(positions.range_from_json)
          ask_messages(state, id, file, range, actions)
          |> result.unwrap(
            #(state, [
              ToEditor(json_value.set(message, "result", actions)),
            ]),
          )
        }
        Ok(#(method, file)), Ok(result) -> {
          let trial = trial_of(state, key)
          let result = case trial, method {
            Ok(Trial(pattern: Some(question), ..)), _ -> {
              use module, name <- patterns.items(
                question,
                result,
                state.has_snippets,
              )
              constructor_imports(state, file, module, name)
            }
            Ok(Trial(positions:, end:, ..)), "textDocument/completion" -> {
              let at = string.split_once(file, "#") |> result.map(pair.second)
              let at =
                result.try(at, json_value.parse)
                |> result.try(positions.from_json)
              completion(positions, at, result) |> without_more(end)
            }
            _, _ -> answered(state, method, file, result)
          }
          let message = json_value.set(message, "result", result)
          trial_answered(state, trial, message)
        }
        _, _ -> trial_answered(state, trial_of(state, key), message)
      }
    }
    // Requests and other notifications, for example the progress.
    _, _ -> #(state, [ToEditor(message)])
  }
}

/// The reason why a rename is not safe. After some errors, `gleam lsp` does not
/// compile the newest text, so it gives the places of an earlier one.
fn rename_obstacle(state: State) -> Result(String, Nil) {
  let name = fn(module) {
    let extension = case dict.has_key(state.documents, module <> "fc") {
      True -> "fc"
      False -> ""
    }
    { string.split(module, "/") |> list.last |> result.unwrap("") } <> extension
  }
  case compiled.stopping_error(state.compiled) {
    Ok(#(module, title)) ->
      Ok(
        "Correct the "
        <> string.lowercase(title)
        <> " in "
        <> name(module)
        <> " before you rename.",
      )
    Error(Nil) -> {
      use file <- result.map(
        list.find(dict.keys(state.documents), fn(file) {
          let module = module_uri(file)
          compiled.is_blocked(state.compiled, module)
          && !is_compiled(state, module)
        }),
      )
      "Gleam cannot read the new text of "
      <> name(module_uri(file))
      <> ". Correct the errors in this file and in its imports before you rename."
    }
  }
}

/// The edits that import the module of a constructor, if the script does not
/// have it.
fn constructor_imports(
  state: State,
  request_file: String,
  module: String,
  name: String,
) -> List(JsonValue) {
  let file =
    string.split_once(request_file, "#")
    |> result.map(pair.first)
    |> result.unwrap(request_file)
  let edits = {
    use document <- result.try(dict.get(state.documents, file))
    let imports =
      sfc.only_block(document.source, "script")
      |> result.map(fn(block) { codegen.imports(block.content) })
      |> result.unwrap([])
    let is_imported = list.any(imports, fn(item) { item.1 == module })
    use <- bool.guard(is_imported, Error(Nil))
    use module <- result.map(imports.module_of_constructor(
      module,
      name,
      module_name(file),
      importable(state, file),
    ))
    actions.importer(document.source)(module)
  }
  result.unwrap(edits, [])
}

/// The trial that an answer is for.
fn trial_of(state: State, key: String) -> Result(Trial, Nil) {
  case state.trial {
    Some(trial) if trial.key == key -> Ok(trial)
    _ -> Error(Nil)
  }
}

fn trial_answered(
  state: State,
  trial: Result(Trial, Nil),
  message: JsonValue,
) -> #(State, List(Action)) {
  let #(state, actions) = case trial {
    Ok(trial) -> after_trial(state, trial)
    Error(Nil) -> #(state, [])
  }
  #(state, [ToEditor(message), ..actions])
}

/// Goes on after the answer to a trial. The next question can use its own trial
/// module at once.
fn after_trial(state: State, trial: Trial) -> #(State, List(Action)) {
  case state.waiting {
    [] -> {
      let #(state, actions) = restore(state)
      #(State(..state, trial: None), actions)
    }
    [typed, ..waiting] -> {
      let state = State(..state, waiting:)
      let #(state, before) = case typed.file == trial.file {
        True -> #(state, [])
        False -> restore(state)
      }
      let #(state, actions) = case ask_unfinished(state, typed) {
        Ok(asked) -> asked
        Error(Nil) -> {
          let #(state, actions) = ask_complete(state, typed)
          let #(state, more) = after_trial(state, trial)
          #(state, list.append(actions, more))
        }
      }
      #(state, list.append(before, actions))
    }
  }
}

/// Shows the diagnostics that came during a trial. If there was a later trial,
/// they wait for its answer.
fn release(state: State, id: JsonValue) -> #(State, List(Action)) {
  let found =
    dict.to_list(state.held)
    |> list.find(fn(item) { item.1.0 == id })
  case found {
    Error(Nil) -> #(state, [])
    Ok(#(uri, #(_, newest))) -> {
      let state = State(..state, held: dict.delete(state.held, uri))
      case newest {
        Some(message) -> diagnosed(state, message)
        None -> #(state, [])
      }
    }
  }
}

/// Changes the result of a request.
fn answered(
  state: State,
  method: String,
  file: String,
  result: JsonValue,
) -> JsonValue {
  let #(file, at) = string.split_once(file, "#") |> result.unwrap(#(file, ""))
  let positions = {
    use document <- result.try(dict.get(state.documents, file))
    option.to_result(document.positions, Nil)
  }
  let place = json_value.parse(at)
  let at = result.try(place, positions.from_json)
  let range = result.try(place, positions.range_from_json)
  case method, positions {
    "textDocument/prepareRename", Ok(positions) ->
      result.map(at, search.prepared(positions, _, result))
      |> result.unwrap(Null)
    "initialize", _ -> capabilities(result)
    "textDocument/definition", _ | "textDocument/typeDefinition", _ ->
      locations(state, result)
    "textDocument/hover", Ok(positions) ->
      gleam_hover(positions, result) |> usual_names
    "textDocument/completion", Ok(positions) ->
      completion(positions, at, result)
    "textDocument/signatureHelp", _ -> usual_names(result)
    "textDocument/codeAction", Ok(_) -> {
      let own = own_actions(state, file, range)
      use <- bool.guard(!is_compiled(state, module_uri(file)), Array(own))
      let module_of = fn(module) {
        case is_compiled(state, module) {
          True -> module_at(state, module)
          // The places of the edits are for an earlier text.
          False -> search.Broken(module <> "fc")
        }
      }
      let changed =
        actions.changed(result, module_of, fn(file, source) {
          compile(state, source, file) |> result.is_ok
        })
      case own, changed {
        [], _ -> changed
        _, Array(changed) -> Array(list.append(own, changed))
        _, _ -> Array(own)
      }
    }
    _, _ -> Null
  }
}

/// The server can do only the things that it can change the positions for.
fn capabilities(result: JsonValue) -> JsonValue {
  let provided =
    list.append(position_requests, search_requests)
    |> list.map(fn(request) { request.1 })
    |> list.unique
    |> list.filter(fn(name) { name != "completionProvider" })
    |> list.filter_map(fn(name) {
      json_value.get(result, ["capabilities", name])
      |> result.map(fn(value) { #(name, value) })
    })
  // These signs open a list with no request of the person.
  let signs = Array(list.map([".", "<", "/", "#", ":", "@", " ", "\""], String))
  let sync = Object([#("openClose", Bool(True)), #("change", Int(1))])
  Object([
    #(
      "capabilities",
      Object([
        #("textDocumentSync", sync),
        #("documentFormattingProvider", Bool(True)),
        #("codeActionProvider", Bool(True)),
        #("documentSymbolProvider", Bool(True)),
        #("completionProvider", Object([#("triggerCharacters", signs)])),
        ..provided
      ]),
    ),
    #("serverInfo", Object([#("name", String("gleamfc"))])),
  ])
}

/// `codegen.usual_names` for each text in an answer that only shows text.
fn usual_names(value: JsonValue) -> JsonValue {
  case value {
    String(text) -> String(codegen.usual_names(text))
    Array(items) -> Array(list.map(items, usual_names))
    Object(fields) ->
      Object(list.map(fields, fn(field) { #(field.0, usual_names(field.1)) }))
    _ -> value
  }
}

fn gleam_hover(positions: Positions, result: JsonValue) -> JsonValue {
  let range = {
    use range <- result.try(json_value.get(result, ["range"]))
    use range <- result.try(positions.range_from_json(range))
    positions.source_range(positions, range)
  }
  case range {
    Ok(range) -> json_value.set(result, "range", positions.range_to_json(range))
    Error(Nil) -> json_value.delete(result, "range")
  }
}

/// Changes the locations in generated modules to the component files.
fn locations(state: State, result: JsonValue) -> JsonValue {
  case result {
    Array(items) -> Array(list.map(items, locations(state, _)))
    Object(_) -> {
      // A `Location` has `uri` and `range`. A `LocationLink` has other names.
      result
      |> location(state, _, "uri", ["range"])
      |> location(state, _, "targetUri", ["targetRange", "targetSelectionRange"])
      |> json_value.delete("originSelectionRange")
    }
    _ -> result
  }
}

fn location(
  state: State,
  value: JsonValue,
  uri_field: String,
  range_fields: List(String),
) -> JsonValue {
  let found = {
    use module <- result.try(json_value.get_string(value, [uri_field]))
    use #(file, positions) <- result.map(case component_of(state, module) {
      Ok(#(file, positions)) -> Ok(#(file, Some(positions)))
      // The component file has an error, so it has no positions.
      Error(Nil) ->
        case module_at(state, module) {
          search.Broken(file) -> Ok(#(file, None))
          _ -> Error(Nil)
        }
    })
    use value, field <- list.fold(
      range_fields,
      json_value.set(value, uri_field, String(file)),
    )
    let range = {
      use range <- result.try(json_value.get(value, [field]))
      use range <- result.try(positions.range_from_json(range))
      use positions <- result.try(option.to_result(positions, Nil))
      positions.source_range(positions, range)
    }
    // Generated code, for example the head of `view`, is not in the
    // component file. Go to the start of the file.
    let start = Position(0, 0)
    let range = result.unwrap(range, Range(start, start))
    json_value.set(value, field, positions.range_to_json(range))
  }
  result.unwrap(found, value)
}

/// The component file of a generated module, with its positions. If the
/// editor does not have the file open, the text comes from the disk.
fn component_of(
  state: State,
  module: String,
) -> Result(#(String, Positions), Nil) {
  let file = module <> "fc"
  case dict.get(state.documents, file) {
    Ok(Document(positions: Some(positions), ..)) -> Ok(#(file, positions))
    Ok(_) -> Error(Nil)
    Error(Nil) -> {
      use source <- result.try(to_path(file) |> result.try(state.read))
      use generated <- result.try(to_path(module) |> result.try(state.read))
      let is_generated = string.starts_with(generated, codegen.header_prefix)
      use output <- result.try(
        compile(state, source, file) |> result.replace_error(Nil),
      )
      case is_generated {
        True -> Ok(#(file, positions.new(source:, generated:, output:)))
        False -> Error(Nil)
      }
    }
  }
}

/// True if the last answer of `gleam lsp` is for the newest text of a module.
fn is_compiled(state: State, module: String) -> Bool {
  case dict.get(state.documents, module <> "fc") {
    Ok(document) -> compiled.is_current(state.compiled, module, document.module)
    // `gleam lsp` reads a module that is not open from the disk.
    Error(Nil) -> !compiled.is_blocked(state.compiled, module)
  }
}

/// What the module at an address is, for a search.
fn module_at(state: State, module: String) -> search.Module {
  let file = module <> "fc"
  let source = to_path(module) |> result.try(state.read) |> result.unwrap("")
  let is_component =
    dict.has_key(state.documents, file)
    || string.starts_with(source, codegen.header_prefix)
  use <- bool.guard(!is_component, search.Ordinary(source:))
  case component_of(state, module) {
    Ok(#(file, positions)) ->
      search.Component(file:, positions:, names: names.new(positions))
    Error(Nil) -> search.Broken(file)
  }
}

fn to_path(file: String) -> Result(String, Nil) {
  case file {
    "file://" <> path -> uri.percent_decode(path)
    _ -> Error(Nil)
  }
}

fn completion(
  positions: Positions,
  at: Result(Position, Nil),
  result: JsonValue,
) -> JsonValue {
  case result, json_value.get(result, ["items"]) {
    Array(items), _ -> Array(completion_items(positions, at, items))
    _, Ok(Array(items)) ->
      json_value.set(
        result,
        "items",
        Array(completion_items(positions, at, items)),
      )
    _, _ -> result
  }
}

/// A trial module can have a `todo` directly after the cursor. An item must not
/// replace it, because the component file does not have it.
fn without_more(result: JsonValue, end: Position) -> JsonValue {
  let change = fn(item) {
    let path = ["textEdit", "range"]
    let range =
      json_value.get(item, path) |> result.try(positions.range_from_json)
    case range, json_value.get(item, ["textEdit"]) {
      Ok(range), Ok(edit) if range.end.character > end.character -> {
        let range = positions.range_to_json(Range(..range, end:))
        json_value.set(item, "textEdit", json_value.set(edit, "range", range))
      }
      _, _ -> item
    }
  }
  case result, json_value.get(result, ["items"]) {
    Array(items), _ -> Array(list.map(items, change))
    _, Ok(Array(items)) ->
      json_value.set(result, "items", Array(list.map(items, change)))
    _, _ -> result
  }
}

/// Changes the ranges of the items. A list can have thousands of items, and
/// most of them have the same range. Thus, `ranges` keeps each new range.
fn completion_items(
  positions: Positions,
  at: Result(Position, Nil),
  items: List(JsonValue),
) -> List(JsonValue) {
  let #(_, found) =
    list.fold(items, #(dict.new(), []), fn(state, item) {
      let #(ranges, found) = state
      let edits =
        list.append(
          json_value.get(item, ["textEdit"])
            |> result.map(list.wrap)
            |> result.unwrap([]),
          case json_value.get(item, ["additionalTextEdits"]) {
            Ok(Array(edits)) -> edits
            _ -> []
          },
        )
      let ranges =
        list.fold(edits, ranges, fn(ranges, edit) {
          add_range(positions, ranges, edit)
        })
      case completion_item(positions, at, ranges, item) {
        Ok(item) -> #(ranges, [item, ..found])
        Error(Nil) -> #(ranges, found)
      }
    })
  list.reverse(found)
}

/// The new range of an edit for each range in the generated module.
type Ranges =
  Dict(JsonValue, Result(JsonValue, Nil))

fn add_range(positions: Positions, ranges: Ranges, edit: JsonValue) -> Ranges {
  case json_value.get(edit, ["range"]) {
    Ok(range) ->
      case dict.has_key(ranges, range) {
        True -> ranges
        False -> dict.insert(ranges, range, edit_range(positions, range))
      }
    Error(Nil) -> ranges
  }
}

fn edit_range(
  positions: Positions,
  range: JsonValue,
) -> Result(JsonValue, Nil) {
  use range <- result.try(positions.range_from_json(range))
  use start <- result.try(positions.source(positions, range.start))
  use end <- result.map(positions.source(positions, range.end))
  positions.range_to_json(Range(start, end))
}

fn completion_item(
  positions: Positions,
  at: Result(Position, Nil),
  ranges: Ranges,
  item: JsonValue,
) -> Result(JsonValue, Nil) {
  let change = fn(edit) {
    use range <- result.try(json_value.get(edit, ["range"]))
    use range <- result.map(dict.get(ranges, range) |> result.flatten)
    json_value.set(edit, "range", range)
  }
  // The names that only the generated code uses start with `gleamfc_`.
  let label = json_value.get_string(item, ["label"]) |> result.unwrap("")
  use <- bool.guard(string.starts_with(label, "gleamfc_"), Error(Nil))
  use item <- result.try(case json_value.get(item, ["textEdit"]) {
    Ok(edit) -> {
      let range =
        json_value.get(edit, ["range"])
        |> result.try(positions.range_from_json)
      let edit = case range, at {
        // The new text goes to the cursor. In the generated module, the white
        // space before the cursor can be different.
        Ok(Range(start, end)), Ok(at) if start == end ->
          json_value.set(edit, "range", positions.range_to_json(Range(at, at)))
          |> Ok
        _, Ok(at) -> change(edit) |> result.map(at_cursor(positions, at, _))
        _, Error(Nil) -> change(edit)
      }
      result.map(edit, json_value.set(item, "textEdit", _))
    }
    Error(Nil) -> Ok(item)
  })
  let item = case json_value.get(item, ["detail"]) {
    Ok(detail) -> json_value.set(item, "detail", usual_names(detail))
    Error(Nil) -> item
  }
  case json_value.get(item, ["additionalTextEdits"]) {
    Ok(Array(edits)) ->
      list.try_map(edits, fn(edit) {
        result.lazy_or(change(edit), fn() { import_edit(positions, edit) })
      })
      |> result.map(fn(edits) {
        json_value.set(item, "additionalTextEdits", Array(edits))
      })
    _ -> Ok(item)
  }
}

/// After white space that the generated module does not have, Gleam completes
/// the word before it. The new text must not replace that word.
fn at_cursor(positions: Positions, at: Position, edit: JsonValue) -> JsonValue {
  let is_after_word =
    json_value.get(edit, ["range"])
    |> result.try(positions.range_from_json)
    |> result.map(fn(range) {
      range.end.line == at.line && range.end.character < at.character
    })
    |> result.unwrap(False)
  let is_same_place = fn() {
    positions.generated(positions, at)
    |> result.try(positions.source(positions, _))
    == Ok(at)
  }
  case is_after_word && !is_same_place() {
    True ->
      json_value.set(edit, "range", positions.range_to_json(Range(at, at)))
    False -> edit
  }
}

/// An edit that adds an import. The generated module can have its own imports
/// before the script, so the place can be there. The new import then goes to
/// the start of the script.
fn import_edit(
  positions: Positions,
  edit: JsonValue,
) -> Result(JsonValue, Nil) {
  use start <- result.map(positions.script_start(positions))
  json_value.set(edit, "range", positions.range_to_json(Range(start, start)))
}

// DIAGNOSTICS -----------------------------------------------------------------

fn keep_syntax_error(
  state: State,
  module: String,
  items: List(JsonValue),
) -> State {
  let others = list.filter(state.syntax_errors, fn(other) { other != module })
  let has_error =
    list.any(items, fn(item) {
      json_value.get_string(item, ["message"])
      |> result.unwrap("")
      |> string.starts_with("Syntax error")
    })
  case has_error {
    True -> State(..state, syntax_errors: [module, ..others])
    False -> State(..state, syntax_errors: others)
  }
}

/// True if the server did not compile the text, because a newer one waits.
fn is_skipped(document: Document) -> Bool {
  document.positions == None && document.errors == [] && document.version > 0
}

/// Keeps the diagnostics of a generated module and shows them in its
/// component file. The Gleam server of the editor shows the others.
fn diagnosed(state: State, message: JsonValue) -> #(State, List(Action)) {
  let found = {
    use module <- result.try(json_value.get_string(message, ["params", "uri"]))
    use items <- result.map(json_value.get(message, ["params", "diagnostics"]))
    case items {
      Array(items) -> #(module, items)
      _ -> #(module, [])
    }
  }
  case found {
    Error(Nil) -> #(state, [])
    Ok(#(module, items)) -> {
      let state = keep_syntax_error(state, module, items)
      let file = module <> "fc"
      case dict.get(state.documents, file) {
        Ok(document) -> {
          let document = Document(..document, gleam_diagnostics: items)
          let actions = case is_skipped(document) {
            True -> []
            False -> [ToEditor(report(file, document))]
          }
          #(with_document(state, file, document), actions)
        }
        Error(Nil) ->
          case component_of(state, module) {
            Ok(#(file, positions)) -> {
              let items =
                list.map(items, gleam_diagnostic(positions, _)) |> list.unique
              #(state, [ToEditor(diagnostics(file, items))])
            }
            Error(Nil) -> #(state, [])
          }
      }
    }
  }
}

fn diagnostics(file: String, items: List(JsonValue)) -> JsonValue {
  notification(
    "textDocument/publishDiagnostics",
    Object([#("uri", String(file)), #("diagnostics", Array(items))]),
  )
}

/// The diagnostics of an open component file.
fn report(file: String, document: Document) -> JsonValue {
  let warnings =
    list.map(document.warnings, gleamfc_diagnostic(document.source, _, 2))
  let items = case document.errors, document.positions {
    [_, ..] as errors, _ ->
      list.map(errors, gleamfc_diagnostic(document.source, _, 1))
      |> list.append(warnings)
    [], Some(positions) ->
      list.map(document.gleam_diagnostics, gleam_diagnostic(positions, _))
      |> list.unique
      |> list.append(warnings)
    [], None -> []
  }
  diagnostics(file, items)
}

/// The severity is 1 for an error and 2 for a warning.
fn gleamfc_diagnostic(
  source: String,
  error: Diagnostic,
  severity: Int,
) -> JsonValue {
  Object([
    #("range", positions.range_to_json(place_of(source, error))),
    #("severity", Int(severity)),
    #("source", String("gleamfc")),
    #("message", String(error.message)),
  ])
}

/// The range of a misspelled class, or the first character for another message.
fn place_of(source: String, error: Diagnostic) -> Range {
  let text =
    string.split(source, "\n")
    |> list.drop(error.line - 1)
    |> list.first
    |> result.unwrap("")
  // An error at the end of a line has its place at the last character.
  let length = string.length(text)
  let column = int.min(error.column, int.max(1, length))
  let start = positions.from_column(text, error.line, column)
  let end = positions.from_column(text, error.line, int.min(column, length) + 1)
  case misspelled.correction(error.message) {
    Ok(#(class, _)) -> Range(start, positions.after(start, class))
    Error(Nil) -> Range(start, end)
  }
}

fn gleam_diagnostic(positions: Positions, item: JsonValue) -> JsonValue {
  let range =
    json_value.get(item, ["range"])
    |> result.try(positions.range_from_json)
  let place = {
    use range <- result.try(range)
    use <- result.lazy_or(positions.source_range(positions, range))
    positions.view_range(positions, range)
  }
  let condition = case place {
    Ok(_) -> Error(Nil)
    Error(Nil) -> result.try(range, positions.condition_range(positions, _))
  }
  let item = json_value.delete(item, "relatedInformation")
  let message = json_value.get_string(item, ["message"]) |> result.unwrap("")
  let message = case condition {
    Ok(_) -> sourcemap.condition_message(message)
    Error(Nil) -> message
  }
  // The messages of the server have no code, and some hints need it.
  let code = case place {
    Ok(place) -> "\n\n" <> positions.source_line(positions, place.start.line)
    Error(Nil) -> ""
  }
  let message = case sourcemap.hint(message <> code) {
    Error(Nil) -> message
    Ok(hint) -> message <> "\n\n" <> hint
  }
  let message = codegen.usual_names(message)
  let item = json_value.set(item, "message", String(message))
  case place, condition {
    Ok(range), _ ->
      json_value.set(item, "range", positions.range_to_json(range))
    _, Ok(range) ->
      json_value.set(item, "range", positions.range_to_json(range))
    Error(Nil), Error(Nil) -> {
      let start = Position(0, 0)
      item
      |> json_value.set("range", positions.range_to_json(Range(start, start)))
      |> json_value.set(
        "message",
        String("In the code that gleamfc generates: " <> message),
      )
    }
  }
}
