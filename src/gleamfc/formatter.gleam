//// Formats Gleam code with `gleam format`. gleamfc uses it for each generated
//// module, and for the script of a component file. It also formats the
//// arguments of the views.

import filepath
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleamfc/cursor
import gleamfc/diagnostic
import gleamfc/sfc
import gleamfc/template
import gleamfc/text
import simplifile

/// Formats the script and the arguments of the views of a component file, and
/// returns the new text of the file. The markup and the style stay as they
/// are. `path` is the name of the file in an error. `format` formats a Gleam
/// module.
pub fn component(
  source: String,
  path: String,
  format: fn(String) -> Result(String, String),
) -> Result(String, String) {
  use component <- result.try(
    sfc.parse(source)
    |> result.map_error(diagnostic.to_string(_, path, source)),
  )
  let views =
    list.filter_map(component.markup, fn(node) {
      case node {
        template.Define(start: #(line, column), ..) ->
          Ok(Place(line, column, ViewHeader))
        _ -> Error(Nil)
      }
    })
  let script = case component.script {
    Some(block) -> [Place(block.line, block.column, Script(block))]
    None -> []
  }
  let text = string.replace(source, "\r\n", "\n")
  // From the end to the start, a change does not move the other places.
  let places =
    list.append(script, views)
    |> list.sort(fn(a, b) {
      int.compare(b.line, a.line)
      |> order.break_tie(int.compare(b.column, a.column))
    })
  use text <- result.try(
    list.try_fold(places, text, fn(text, place) {
      let #(before, after) = split_at(text, place.line, place.column)
      case place.part {
        ViewHeader -> Ok(before <> view_header(before, after))
        Script(block) -> {
          let after = text.drop_start(after, string.length(block.content))
          use code <- result.map(script_code(block, format))
          script_tag(before, block.attributes) <> code <> after
        }
      }
    }),
  )
  use text <- result.map(check(text, component, path))
  case string.contains(source, "\r\n") {
    True -> string.replace(text, "\n", "\r\n")
    False -> text
  }
}

/// A fault in this module must not damage a file. Thus, the new text must have
/// the same parts as the old text.
fn check(
  text: String,
  component: sfc.Component,
  path: String,
) -> Result(String, String) {
  let is_same = case sfc.parse(text) {
    Ok(new) ->
      style_text(new) == style_text(component)
      && list.length(new.markup) == list.length(component.markup)
    Error(_) -> False
  }
  case is_same {
    True -> Ok(text)
    False ->
      Error(
        "error: gleamfc cannot format "
        <> path
        <> " correctly, so the file did not change. This is a fault in gleamfc.",
      )
  }
}

fn style_text(component: sfc.Component) -> String {
  case component.style {
    Some(block) -> string.replace(block.content, "\r\n", "\n")
    None -> ""
  }
}

/// A part of the file that this module changes.
type Place {
  Place(line: Int, column: Int, part: Part)
}

type Part {
  /// The place is the start of `{#view name(arguments)}`.
  ViewHeader
  /// The place is the start of the code, after the `<script>` tag.
  Script(sfc.Block)
}

fn split_at(text: String, line: Int, column: Int) -> #(String, String) {
  let #(lines, rest) = list.split(string.split(text, "\n"), line - 1)
  let last =
    list.first(rest) |> result.unwrap("") |> string.slice(0, column - 1)
  let before = string.join(list.append(lines, [last]), "\n")
  #(before, text.drop_start(text, string.length(before)))
}

fn script_code(
  block: sfc.Block,
  format: fn(String) -> Result(String, String),
) -> Result(String, String) {
  use <- bool.guard(string.trim(block.content) == "", Ok(block.content))
  // With the empty lines, an error has the line number of the component file.
  format(string.repeat("\n", block.line - 1) <> block.content)
  |> result.map(string.append("\n", _))
}

// ARGUMENTS -------------------------------------------------------------------

/// `gleam format` uses the same width.
pub const max_width = 80

/// Formats the value of `args` in the `<script>` tag at the end of `before`.
fn script_tag(before: String, attributes: List(#(String, String))) -> String {
  let formatted = {
    use args <- result.try(list.key_find(attributes, "args"))
    use quote <- list.find_map(["\"", "'"])
    let name = "args=" <> quote
    let tag = last_part(before, "<script")
    use #(start, end) <- result.try(string.split_once(
      tag,
      name <> args <> quote,
    ))
    // The end of a different name, for example `data-args=`.
    use <- bool.guard(string.trim_end(start) == start, Error(Nil))
    let start = string.drop_end(before, string.length(tag)) <> start <> name
    let end = quote <> end
    Ok(start <> arguments(args, start, first_line(end)) <> end)
  }
  result.unwrap(formatted, before)
}

/// Formats the arguments of the `{#view}` at the start of `after`.
fn view_header(before: String, after: String) -> String {
  let formatted = {
    let start = cursor.new(text.drop_start(after, 1), 1, 1)
    use #(header, rest) <- result.try(cursor.take_expression(start))
    use #(name, args) <- result.map(string.split_once(header, "("))
    let args = string.drop_end(string.trim_end(args), 1)
    let start = "{" <> name <> "("
    start
    <> arguments(args, last_part(before, "\n") <> start, ")}")
    <> ")}"
    <> string.concat(rest.chars)
  }
  result.unwrap(formatted, after)
}

/// Writes the arguments on one line, or each one on its own line if the line
/// is too long. `start` is the text before them, and `end` is the text after
/// them on the same line.
pub fn arguments(args: String, start: String, end: String) -> String {
  let start = last_part(start, "\n")
  let parameters =
    text.split_top_level(args, ",")
    |> list.map(string.trim)
    |> list.filter(fn(parameter) { parameter != "" })
  let line = string.join(parameters, ", ")
  let has_comment = list.length(text.split_top_level(args, "//")) > 1
  let is_short =
    !string.contains(line, "\n")
    && string.length(start <> line <> end) <= max_width
  case parameters {
    [] -> args
    _ if has_comment -> args
    _ if is_short -> line
    _ -> {
      let indent =
        string.drop_end(start, string.length(string.trim_start(start)))
      let lines =
        list.map(parameters, fn(parameter) {
          indent <> "  " <> parameter <> ",\n"
        })
      "\n" <> string.concat(lines) <> indent
    }
  }
}

fn first_line(text: String) -> String {
  string.split(text, "\n") |> list.first |> result.unwrap("")
}

fn last_part(text: String, separator: String) -> String {
  string.split(text, separator) |> list.last |> result.unwrap("")
}

// GLEAM FORMAT ----------------------------------------------------------------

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
