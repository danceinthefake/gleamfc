//// Moves the selected markup into a new `{#view}` of the same file.
////
//// The view needs an argument for each value that the markup uses. Only Gleam
//// knows these values and their types. Thus, `gleam lsp` first gets a trial
//// module, in which a `{#key}` block is around the selection. The block is one
//// expression, also if the selection has more than one element. For it, the
//// Gleam action "Extract function" gives the arguments of a function.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/cursor
import gleamfc/formatter
import gleamfc/language_server/actions
import gleamfc/language_server/blocks.{Tag}
import gleamfc/language_server/json_value.{type JsonValue, Array, Object}
import gleamfc/language_server/place.{type Open, OpenBlock, OpenTag}
import gleamfc/language_server/positions.{
  type Position, type Range, Position, Range,
}
import gleamfc/sfc
import gleamfc/text

/// The selected markup with no white space around it, and the text around it.
pub type Selection {
  Selection(before: String, markup: String, after: String, open: List(Open))
}

/// The value of the `{#key}` block. It marks the place in the trial module.
const marker = "\"gleamfc_selection\""

/// Reads a range of a component file. The result is an error if a view cannot
/// have this text, for example a part of a tag. The text of the file must have
/// no error that gleamfc reports.
pub fn selection(source: String, range: Range) -> Result(Selection, Nil) {
  let source = string.replace(source, "\r\n", "\n")
  let #(before, _) = positions.split_at(source, range.start)
  let #(to_end, after) = positions.split_at(source, range.end)
  let selected = text.drop_start(to_end, string.length(before))
  let markup = string.trim_start(selected)
  let space = string.length(selected) - string.length(markup)
  let before = before <> string.slice(selected, 0, space)
  let after =
    text.drop_start(markup, string.length(string.trim_end(markup))) <> after
  let markup = string.trim_end(markup)

  let has_node = string.contains(markup, "<") || string.contains(markup, "{")
  use <- bool.guard(!has_node, Error(Nil))
  use open <- result.try(open_at(before))
  let is_complete = open_at(before <> markup) == Ok(open)
  let is_markup =
    !list.contains(open, OpenTag("pre"))
    && { open != [] || !has_file_block(markup) }
  let gives_name = gives_name_to(before, markup, after, open)
  case is_complete && is_markup && !gives_name {
    True -> Ok(Selection(before:, markup:, after:, open:))
    False -> Error(Nil)
  }
}

/// The open tags and blocks at the end of a text. It is an error if markup
/// cannot be there.
fn open_at(before: String) -> Result(List(Open), Nil) {
  case place.at_end(before <> "{#") {
    place.Block(open:, ..) -> Ok(open)
    _ -> Error(Nil)
  }
}

fn has_file_block(markup: String) -> Bool {
  list.any(["<script", "<style", "{#view"], string.contains(markup, _))
}

/// True if the selection has a `{@let}` for a name that the text after it uses.
fn gives_name_to(
  before: String,
  markup: String,
  after: String,
  open: List(Open),
) -> Bool {
  use <- bool.guard(!string.contains(markup, "{@let"), False)
  let start = cursor.new(markup, 1, 1)
  let after = codegen.names_in(after)
  use tag <- list.any(blocks.tags(start, []))
  case tag.code {
    "@let" <> code -> {
      let is_direct =
        open_at(before <> cursor.text_between(start, tag.start)) == Ok(open)
      let names =
        text.split_top_level(code, "=")
        |> list.take(1)
        |> list.flat_map(codegen.names_in)
      is_direct && list.any(names, list.contains(after, _))
    }
    _ -> False
  }
}

// THE QUESTION FOR GLEAM ------------------------------------------------------

/// The text of the component file for the trial module.
pub fn trial(selection: Selection) -> String {
  let Selection(before:, markup:, after:, ..) = selection
  before <> "{#key " <> marker <> "}" <> markup <> "{/key}" <> after
}

/// The range of the `{#key}` block in the trial module.
pub fn trial_range(module: String) -> Result(Range, Nil) {
  use #(before, _) <- result.try(string.split_once(module, marker))
  // `keyed.fragment([#(string.inspect(marker), content)])`
  let parts = string.split(before, ".fragment([#(")
  use last <- result.try(list.last(parts))
  use <- bool.guard(list.length(parts) < 2, Error(Nil))
  let start = string.drop_end(before, string.length(last) + 13)
  let name =
    string.to_graphemes(start)
    |> list.reverse
    |> list.take_while(positions.is_name_char)
  let start = string.drop_end(start, list.length(name))
  use code <- result.map(
    expression(text.drop_start(module, string.length(start))),
  )
  let from = positions.after(Position(0, 0), start)
  Range(from, positions.after(from, code))
}

/// The text to the closing bracket of the first bracket.
fn expression(code: String) -> Result(String, Nil) {
  expression_loop(string.to_graphemes(code), 0, [])
}

fn expression_loop(
  chars: List(String),
  depth: Int,
  taken: List(String),
) -> Result(String, Nil) {
  case chars {
    [] -> Error(Nil)
    ["\"", ..rest] -> {
      let #(string, rest) = string_end(rest, ["\"", ..taken])
      expression_loop(rest, depth, string)
    }
    ["/", "/", ..rest] -> {
      let #(comment, rest) = list.split_while(rest, fn(char) { char != "\n" })
      expression_loop(rest, depth, [string.concat(["//", ..comment]), ..taken])
    }
    [char, ..rest] -> {
      let taken = [char, ..taken]
      case char {
        "(" | "[" | "{" -> expression_loop(rest, depth + 1, taken)
        ")" | "]" | "}" if depth == 1 -> Ok(string.concat(list.reverse(taken)))
        ")" | "]" | "}" -> expression_loop(rest, depth - 1, taken)
        _ -> expression_loop(rest, depth, taken)
      }
    }
  }
}

fn string_end(
  chars: List(String),
  taken: List(String),
) -> #(List(String), List(String)) {
  case chars {
    [] -> #(taken, [])
    ["\\", char, ..rest] -> string_end(rest, [char, "\\", ..taken])
    ["\"", ..rest] -> #(["\"", ..taken], rest)
    [char, ..rest] -> string_end(rest, [char, ..taken])
  }
}

/// Reads the arguments of the new function in the answer of Gleam.
pub fn arguments(answer: JsonValue) -> Result(String, Nil) {
  use actions <- result.try(case answer {
    Array(actions) -> Ok(actions)
    _ -> Error(Nil)
  })
  use action <- result.try(
    list.find(actions, fn(action) {
      json_value.get_string(action, ["title"]) == Ok("Extract function")
    }),
  )
  use files <- result.try(json_value.get(action, ["edit", "changes"]))
  use edits <- result.try(case files {
    Object([#(_, Array(edits))]) -> Ok(edits)
    _ -> Error(Nil)
  })
  use edit <- list.find_map(edits)
  use new <- result.try(json_value.get_string(edit, ["newText"]))
  use #(_, function) <- result.try(string.split_once("\n" <> new, "\nfn "))
  use #(_, rest) <- result.try(string.split_once(function, "("))
  use list <- result.map(expression("(" <> rest))
  text.drop_start(list, 1) |> string.drop_end(1) |> string.trim
}

// THE CHANGE ------------------------------------------------------------------

/// Finds the module that a component file must import for a type. The first
/// argument is the last part of the name of the module.
pub type FindModule =
  fn(String, String) -> Result(String, Nil)

/// The edits of the action. The result is an error if a type is private,
/// because each `{#view}` is public.
pub fn edits(
  selection: Selection,
  name: String,
  arguments: String,
  find_module: FindModule,
) -> Result(List(JsonValue), Nil) {
  let Selection(before:, markup:, after:, ..) = selection
  let source = before <> markup <> after
  let script =
    sfc.only_block(source, "script")
    |> result.map(fn(block) { block.content })
    |> result.unwrap("")
  let arguments =
    string.replace(arguments, "gleamfc_element.Element(", "Element(")
  use <- bool.guard(has_private_type(arguments, script), Error(Nil))
  use imports <- result.map(missing_imports(arguments, script, find_module))

  let start = positions.after(Position(0, 0), before)
  let end = positions.after(start, markup)
  let call = call(before, name, arguments)
  let #(between, _) = split_for_view(selection)
  let place = positions.after(end, between)
  let view = "\n\n" <> view(before, markup, name, arguments)
  let changes = case between {
    "" -> [edit(start, end, call <> view)]
    _ -> [edit(start, end, call), edit(place, place, view)]
  }
  list.flat_map(imports, actions.import_edits(source, _))
  |> list.append(changes)
}

fn edit(start: Position, end: Position, new: String) -> JsonValue {
  Object([
    #("range", positions.range_to_json(Range(start, end))),
    #("newText", json_value.String(new)),
  ])
}

/// A name that the file does not use. The user can rename the view later.
pub fn free_name(source: String) -> String {
  let used = codegen.names_in(source)
  free_name_loop(used, 1)
}

fn free_name_loop(used: List(String), number: Int) -> String {
  let name = case number {
    1 -> "part"
    _ -> "part_" <> string.inspect(number)
  }
  case list.contains(used, name) {
    True -> free_name_loop(used, number + 1)
    False -> name
  }
}

fn labels(arguments: String) -> List(String) {
  codegen.parse_parameters(arguments)
  |> list.filter_map(fn(parameter) { parameter.label })
}

/// The call of the view. A long call has each argument on its own line.
fn call(before: String, name: String, arguments: String) -> String {
  let indent = line_indentation(before)
  let arguments =
    list.map(labels(arguments), fn(label) { label <> "={" <> label <> "}" })
  let short = "<" <> string.join(["." <> name, ..arguments], " ") <> " />"
  let is_short = string.length(indent <> short) <= formatter.max_width
  case is_short || arguments == [] {
    True -> short
    False -> {
      let lines =
        list.map(arguments, fn(argument) { indent <> "  " <> argument })
      string.join(["<." <> name, ..lines], "\n") <> "\n" <> indent <> "/>"
    }
  }
}

fn view(
  before: String,
  markup: String,
  name: String,
  arguments: String,
) -> String {
  let start = "{#view " <> name <> "("
  let markup = case blocks.has_raw_text(markup) {
    True -> markup
    False -> blocks.move(markup, line_indentation(before), "  ")
  }
  start
  <> formatter.arguments(arguments, start, ")}")
  <> ")}\n  "
  <> markup
  <> "\n{/view}"
}

fn line_indentation(before: String) -> String {
  let line = string.split(before, "\n") |> list.last |> result.unwrap("")
  string.drop_end(line, string.length(string.trim_start(line)))
}

/// Splits the text after the selection at the place of the new view. It comes
/// after the `{#view}` that has the selection, or after the main markup.
fn split_for_view(selection: Selection) -> #(String, String) {
  let Selection(after:, open:, ..) = selection
  let length = case list.contains(open, OpenBlock("view")) {
    True -> {
      let start = cursor.new(after, 1, 1)
      blocks.tags(start, [])
      |> list.find(fn(tag) { tag.code == "/view" })
      |> result.map(fn(tag) {
        let Tag(end:, ..) = tag
        string.length(cursor.text_between(start, end))
      })
      |> result.unwrap(string.length(after))
    }
    False -> string.length(main_markup(after))
  }
  let between = string.trim_end(string.slice(after, 0, length))
  #(between, text.drop_start(after, string.length(between)))
}

/// The text to the next block of the file that starts a line.
fn main_markup(after: String) -> String {
  let is_block = fn(line) {
    list.any(["<script", "<style", "{#view"], string.starts_with(line, _))
  }
  let #(lines, rest) =
    string.split(after, "\n")
    |> list.split_while(fn(line) { !is_block(line) })
  let markup = string.join(lines, "\n")
  // A comment directly before a view is its documentation.
  let has_comment = string.ends_with(string.trim_end(markup), "-->")
  let last_comment = string.split(markup, "<!--") |> list.last
  case rest, last_comment {
    [_, ..], Ok(comment) if has_comment ->
      string.drop_end(markup, string.length(comment) + 4)
    _, _ -> markup
  }
}

// TYPES -----------------------------------------------------------------------

fn has_private_type(arguments: String, script: String) -> Bool {
  let used = codegen.names_in(arguments)
  use line <- list.any(string.split(script, "\n"))
  case line {
    "type " <> rest | "opaque type " <> rest ->
      case codegen.names_in(rest) {
        // Gleam reads an alias as the type that it stands for.
        [name, ..] -> !string.contains(line, "=") && list.contains(used, name)
        [] -> False
      }
    _ -> False
  }
}

/// The modules of types such as `option.Option` that the script does not
/// import. `gleam lsp` uses the last part of the name for these.
fn missing_imports(
  arguments: String,
  script: String,
  find_module: FindModule,
) -> Result(List(String), Nil) {
  let imported = codegen.imports(script) |> list.map(fn(pair) { pair.1 })
  string.split(arguments, ".")
  |> list.window_by_2
  |> list.filter_map(fn(pair) {
    use module <- result.try(list.last(codegen.names_in(pair.0)))
    use type_name <- result.try(list.first(codegen.names_in(pair.1)))
    case list.contains(imported, module) {
      True -> Error(Nil)
      False -> Ok(#(module, type_name))
    }
  })
  |> list.unique
  |> list.try_map(fn(pair) { find_module(pair.0, pair.1) })
  |> result.map(list.unique)
}

// THE CHECK -------------------------------------------------------------------

/// True if the view has the same code as the selection. The markup around an
/// element can change its code, for example an `<svg>`.
pub fn has_same_code(trial_module: String, new_module: String) -> Bool {
  let same = {
    use #(_, rest) <- result.try(string.split_once(trial_module, marker <> "),"))
    use content <- result.map(expression("(" <> rest))
    let content = without_space(string.drop_end(text.drop_start(content, 1), 1))
    string.contains(without_space(new_module), "{" <> content <> "}")
  }
  result.unwrap(same, False)
}

fn without_space(code: String) -> String {
  string.split(code, "\n")
  |> list.map(string.trim)
  |> string.concat
  |> string.replace(" ", "")
}
