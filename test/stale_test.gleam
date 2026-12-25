//// Tests of the comparison between an old module and its component file.

import gleam/string
import gleamfc/compiler
import gleamfc/formatter
import gleamfc/sourcemap
import gleamfc/stale

const script =
  "<script args='label: String, on_press: fn(Int) -> msg = todo'>
import gleam/int

pub type Kind {
  Plain
}

pub const size = 1

pub fn text(size: Int) -> String {
  int.to_string(size)
}

pub fn double(size) {
  size + size
}
</script>
"

const markup =
  "<p>{label}</p>
{#view label(text: String, kind: Kind, rows: List(#(Int, String)))}{text}{/view}"

fn format(code: String) -> Result(String, Nil) {
  let scratch = "build/stale_test.gleam"
  case formatter.gleam(code, scratch, "a") {
    Ok(code) -> Ok(code)
    Error(_) -> Error(Nil)
  }
}

/// Is the module of the correct component current for a different one?
fn is_current(source: String) -> Bool {
  let assert Ok(output) =
    compiler.compile(
      source: script <> markup,
      path: "src/a.gleamfc",
      module_name: "a",
    )
  let assert Ok(previous) = format(output.module)
  stale.is_current(
    source:,
    path: "src/a.gleamfc",
    module_name: "a",
    previous:,
    format:,
  )
}

pub fn an_error_in_the_markup_keeps_the_public_part_test() {
  assert is_current(script <> markup <> "<p")
  assert is_current(script <> "{#if a}" <> markup)
  assert is_current(string.replace(script <> markup, "\n", "\r\n") <> "<b>")
  // Gleam reads the type of this function, not its body.
  assert is_current(
    string.replace(script, "int.to_string(size)", "\"\"") <> markup <> "<p",
  )
}

pub fn a_different_public_part_test() {
  let change = fn(from, to) {
    let source = string.replace(script <> markup, from, to)
    assert source != script <> markup
    assert !is_current(source <> "<p")
  }
  change("label: String", "label: Int")
  change("label: String", "name: String")
  change("args='", "args='more: Int, ")
  change(" = todo", "")
  change("  Plain", "  Plain\n  Other")
  change("size = 1", "size = 2")
  change("text(size: Int)", "text(size: Float)")
  change("size + size", "size +. size")
  change("kind: Kind", "kind: String")
  change("{#view label", "{#view other")
  change("</script>", "")
}

pub fn dependents_test() {
  let project = [
    #("button", ""),
    #("form", "import button\n"),
    #("page", "import gleam/int\nimport form as f\n"),
    #("text", "import gleam/string\n"),
    #("main", "import page.{view}\nimport text"),
  ]
  assert stale.dependents(of: ["button"], in: project)
    == ["form", "page", "main"]
  assert stale.dependents(of: ["text"], in: project) == ["main"]
  assert stale.dependents(of: ["main"], in: project) == []
}

pub fn hides_the_messages_of_a_file_test() {
  let message = fn(kind, path) {
    kind <> ": Text\n  ┌─ " <> path <> ":1:2\n  │\n1 │ a\n  │  ^\n\n"
  }
  let first = "  Compiling a\n"
  let a = message("error", "src/ui/a.gleamfc")
  let b = message("warning", "/x/src/b.gleam")
  let c = message("error", "/x/src/ui/b.gleam")
  let hide = fn(files) { sourcemap.hide(first <> a <> b <> c, files) }
  assert hide([]) == #(first <> a <> b <> c, [])
  assert hide(["src/ui/a.gleamfc", "src/b.gleam", "src/c.gleam"])
    == #(first <> c, ["src/ui/a.gleamfc", "src/b.gleam"])
}
