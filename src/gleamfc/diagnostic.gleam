//// Error messages with a position in a component file.

import gleam/int
import gleam/list
import gleam/string

/// A compile error. `line` and `column` start at 1.
pub type Diagnostic {
  Diagnostic(message: String, line: Int, column: Int)
}

/// Formats a diagnostic as `path:line:column: error: message`, then the
/// source line and a caret under the column.
pub fn to_string(
  diagnostic: Diagnostic,
  path: String,
  source: String,
) -> String {
  format(diagnostic, "error", path, source)
}

/// The same as `to_string`, with the word `warning`.
pub fn warning_to_string(
  diagnostic: Diagnostic,
  path: String,
  source: String,
) -> String {
  format(diagnostic, "warning", path, source)
}

fn format(
  diagnostic: Diagnostic,
  level: String,
  path: String,
  source: String,
) -> String {
  let Diagnostic(message:, line:, column:) = diagnostic
  let header =
    path
    <> ":"
    <> int.to_string(line)
    <> ":"
    <> int.to_string(column)
    <> ": "
    <> level
    <> ": "
    <> message
  case source_line(source, line) {
    Error(Nil) -> header
    Ok(text) -> {
      let gutter = int.to_string(line) <> " | "
      let caret = string.repeat(" ", string.length(gutter) + column - 1) <> "^"
      header <> "\n" <> gutter <> text <> "\n" <> caret
    }
  }
}

fn source_line(source: String, line: Int) -> Result(String, Nil) {
  source
  |> string.replace("\r\n", "\n")
  |> string.split("\n")
  |> list.drop(line - 1)
  |> list.first
}
