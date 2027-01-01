//// Tests which text of a module `gleam lsp` compiled last.

import gleam/list
import gleam/result
import gleamfc/language_server/compiled.{type Compiled}
import gleamfc/language_server/json_value.{
  type JsonValue, Array, Int, Object, String,
}

const a = "a.gleam"

const b = "b.gleam"

fn message(
  method: String,
  module: String,
  fields: List(#(String, JsonValue)),
) -> JsonValue {
  let document = Object([#("uri", String(module)), ..fields])
  Object([
    #("method", String(method)),
    #(
      "params",
      Object([
        #("textDocument", document),
        #("contentChanges", Array([Object(fields)])),
      ]),
    ),
  ])
}

fn change(compiled: Compiled, module: String, text: String) -> Compiled {
  let fields = [#("text", String(text))]
  compiled.sent(compiled, message("textDocument/didChange", module, fields))
}

fn opened(texts: List(#(String, String))) -> Compiled {
  use compiled, #(module, text) <- list.fold(texts, compiled.new())
  let fields = [#("text", String(text))]
  compiled.sent(compiled, message("textDocument/didOpen", module, fields))
}

fn ask(compiled: Compiled, id: Int) -> Compiled {
  let question = message("textDocument/hover", a, [])
  compiled.sent(compiled, json_value.set(question, "id", Int(id)))
}

fn answer(compiled: Compiled, id: Int) -> Compiled {
  compiled.received(compiled, Object([#("id", Int(id))]))
}

/// The diagnostics of a module, with these titles.
fn report(
  compiled: Compiled,
  module: String,
  titles: List(String),
) -> Compiled {
  let items =
    list.map(titles, fn(title) {
      Object([#("message", String(title <> "\n\nno"))])
    })
  compiled.received(
    compiled,
    Object([
      #("method", String("textDocument/publishDiagnostics")),
      #(
        "params",
        Object([#("uri", String(module)), #("diagnostics", Array(items))]),
      ),
    ]),
  )
}

pub fn an_answer_shows_the_compiled_text_test() {
  let asked = opened([#(a, "1")]) |> ask(1)
  assert !compiled.is_current(asked, a, "1")
  assert compiled.is_current(answer(asked, 1), a, "1")
  // The answer is for the text at the time of the question.
  let changed = asked |> change(a, "2") |> answer(1)
  assert compiled.is_current(changed, a, "1")
  assert !compiled.is_current(changed, a, "2")
  assert compiled.is_current(changed |> ask(2) |> answer(2), a, "2")
}

pub fn an_error_in_one_module_can_stop_all_modules_test() {
  use title <- list.each(["Syntax error", "Import cycle"])
  let broken =
    opened([#(a, "1"), #(b, "1")])
    |> ask(1)
    |> answer(1)
    |> report(b, [title])
    |> change(a, "2")
    |> ask(2)
    |> answer(2)
  assert compiled.is_blocked(broken, a)
  assert compiled.stopping_error(broken) == Ok(#(b, title))
  assert compiled.is_current(broken, a, "1")
  assert !compiled.is_current(broken, a, "2")
  let correct = broken |> report(b, []) |> ask(3) |> answer(3)
  assert result.is_error(compiled.stopping_error(correct))
  assert compiled.is_current(correct, a, "2")
}

pub fn some_errors_stop_only_their_module_test() {
  let after = fn(title) {
    opened([#(a, "1"), #(b, "1")])
    |> report(a, ["Unused value", title])
    |> ask(1)
    |> answer(1)
  }
  list.each(
    [
      "Imported module with errors", "Duplicate definition",
      "Duplicate type definition", "Type cycle",
    ],
    fn(title) {
      let broken = after(title)
      assert !compiled.is_current(broken, a, "1")
      assert compiled.is_current(broken, b, "1")
    },
  )
  // Gleam also compiles a module with a usual error.
  assert compiled.is_current(after("Type mismatch"), a, "1")
}

pub fn a_closed_module_has_no_text_test() {
  let closed =
    opened([#(a, "1")])
    |> ask(1)
    |> compiled.sent(message("textDocument/didClose", a, []))
    |> answer(1)
  assert !compiled.is_current(closed, a, "1")
  assert !compiled.is_blocked(closed, a)
}
