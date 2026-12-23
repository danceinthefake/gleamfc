//// Formats Gleam code with `gleam format`. gleamfc uses it for each generated
//// module, and for the script of a component file.

import filepath
import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleamfc/diagnostic
import gleamfc/sfc
import simplifile

/// Formats the script of a component file and returns the new text of the
/// file. The arguments, the markup, and the style stay as they are. `path` is
/// the name of the file in an error. `format` formats a Gleam module.
pub fn component(
  source: String,
  path: String,
  format: fn(String) -> Result(String, String),
) -> Result(String, String) {
  use component <- result.try(
    sfc.parse(source)
    |> result.map_error(diagnostic.to_string(_, path, source)),
  )
  case component.script {
    Some(block) ->
      case string.trim(block.content) {
        "" -> Ok(source)
        _ -> script(source, block, format)
      }
    None -> Ok(source)
  }
}

fn script(
  source: String,
  block: sfc.Block,
  format: fn(String) -> Result(String, String),
) -> Result(String, String) {
  let has_crlf = string.contains(source, "\r\n")
  let text = string.replace(source, "\r\n", "\n")
  let #(lines, rest) = list.split(string.split(text, "\n"), block.line - 1)
  let last =
    list.first(rest)
    |> result.unwrap("")
    |> string.slice(0, block.column - 1)
  let before = string.join(list.append(lines, [last]), "\n")
  let after =
    string.drop_start(
      text,
      string.length(before) + string.length(block.content),
    )
  // With the empty lines, an error has the line number of the component file.
  let code = string.repeat("\n", block.line - 1) <> block.content
  use code <- result.map(format(code))
  let text = before <> "\n" <> code <> after
  use <- bool.guard(!has_crlf, text)
  string.replace(text, "\n", "\r\n")
}

/// Formats a module. The code goes through the file `scratch`, so the same
/// code works on JavaScript and on Erlang. The error is the output of
/// `gleam format`, with `path` as the name of the file.
pub fn gleam(
  code: String,
  scratch: String,
  path: String,
) -> Result(String, String) {
  let formatted = {
    use _ <- result.try(
      simplifile.create_directory_all(filepath.directory_name(scratch))
      |> result.map_error(simplifile.describe_error),
    )
    use _ <- result.try(
      simplifile.write(scratch, code)
      |> result.map_error(simplifile.describe_error),
    )
    use _ <- result.try(run_command("gleam", ["format", scratch]))
    simplifile.read(scratch) |> result.map_error(simplifile.describe_error)
  }
  let _ = simplifile.delete(scratch)
  use output <- result.map_error(formatted)
  string.replace(output, scratch, path) |> string.trim_end
}

/// Runs a program and waits for it. The result holds the output. It is an
/// error if the program is not found or exits with a code that is not 0.
@external(erlang, "gleamfc_ffi", "run_command")
@external(javascript, "../gleamfc_ffi.mjs", "run_command")
fn run_command(
  executable: String,
  arguments: List(String),
) -> Result(String, String)
