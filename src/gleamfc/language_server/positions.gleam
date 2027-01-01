//// Changes positions between a component file and its generated module.
////
//// The language server protocol counts lines and columns from 0, and it
//// counts a column in UTF-16 code units. The source map counts from 1, and it
//// counts graphemes. A `Position` here is a position of the protocol.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/compiler
import gleamfc/language_server/json_value.{type JsonValue, Int, Object}
import gleamfc/sourcemap.{type Places, type SourceMap}
import gleamfc/text

pub type Position {
  Position(line: Int, character: Int)
}

pub type Range {
  Range(start: Position, end: Position)
}

pub opaque type Positions {
  Positions(
    map: SourceMap,
    /// The markup positions of the source map, in both directions.
    to_source: Places,
    to_generated: Places,
    script: Option(Script),
    source_lines: Dict(Int, String),
    generated_lines: Dict(Int, String),
    views: List(codegen.View),
  )
}

/// The place of the script. The generated module has the script without
/// changes, so a line number is different only by an offset.
type Script {
  Script(source_line: Int, generated_line: Int, count: Int, indent: Int)
}

/// Makes the positions for the text of a component file. `generated` is the
/// text of the module. It can be the formatted module.
pub fn new(
  source source: String,
  generated generated: String,
  output output: compiler.Output,
) -> Positions {
  let source = string.replace(source, "\r\n", "\n")
  let map =
    sourcemap.new(
      generated:,
      source:,
      script: output.script,
      views: output.views,
    )
  let to_source = sourcemap.markup_positions(map)
  let to_generated =
    dict.fold(to_source, dict.new(), fn(found, from, to) {
      dict.insert(found, sourcemap.key(to.0, to.1), sourcemap.from_key(from))
    })
  let script = {
    use #(content, line) <- option.then(output.script)
    let trimmed = string.trim(content)
    case trimmed, string.split_once(generated, trimmed) {
      "", _ | _, Error(Nil) -> None
      _, Ok(#(before, _)) -> {
        let lead_lines = string.split(white_space(content), "\n")
        Some(Script(
          source_line: line + list.length(lead_lines) - 1,
          generated_line: list.length(string.split(before, "\n")),
          count: list.length(string.split(trimmed, "\n")),
          indent: list.last(lead_lines) |> result.unwrap("") |> string.length,
        ))
      }
    }
  }
  Positions(
    map:,
    to_source:,
    to_generated:,
    script:,
    source_lines: numbered(source),
    generated_lines: numbered(generated),
    views: output.views,
  )
}

/// The white space at the start of a text.
pub fn white_space(text: String) -> String {
  case string.trim_start(text) {
    "" -> text
    body ->
      string.split_once(text, body)
      |> result.map(fn(parts) { parts.0 })
      |> result.unwrap("")
  }
}

/// The place of the first line of the script, if it has its own line. New
/// imports go there.
pub fn script_start(positions: Positions) -> Result(Position, Nil) {
  case positions.script {
    Some(Script(source_line:, indent: 0, ..)) if source_line > 1 ->
      Ok(Position(source_line - 1, 0))
    _ -> Error(Nil)
  }
}

/// The position in the generated module for a position in the component file.
/// A cursor is between two characters. If the character after it has no
/// position, the result comes from the character before it.
pub fn generated(positions: Positions, at: Position) -> Result(Position, Nil) {
  let line = at.line + 1
  let text = line_text(positions.source_lines, line)
  let column = to_column(text, at.character)
  use #(line, column) <- result.map(case positions.script {
    Some(script)
      if line >= script.source_line && line < script.source_line + script.count
    -> {
      let column = case line == script.source_line {
        True -> int.max(1, column - script.indent)
        False -> column
      }
      Ok(#(line - script.source_line + script.generated_line, column))
    }
    _ -> near(positions.to_generated, text, line, column)
  })
  from_column(line_text(positions.generated_lines, line), line, column)
}

/// Finds the position of the character at a column. If it has none, the
/// function goes to the left over white space, to the end of a character that
/// has a position.
fn near(
  places: Places,
  text: String,
  line: Int,
  column: Int,
) -> Result(#(Int, Int), Nil) {
  use <- result.lazy_or(dict.get(places, sourcemap.key(line, column)))
  case dict.get(places, sourcemap.key(line, column - 1)) {
    Ok(#(line, column)) -> Ok(#(line, column + 1))
    Error(Nil) ->
      case string.slice(text, column - 2, 1) {
        " " | "\t" | "," if column > 1 -> near(places, text, line, column - 1)
        _ -> Error(Nil)
      }
  }
}

/// The position in the component file for a position in the generated module.
pub fn source(positions: Positions, at: Position) -> Result(Position, Nil) {
  let line = at.line + 1
  let text = line_text(positions.generated_lines, line)
  let column = to_column(text, at.character)
  use #(line, column) <- result.map(
    source_place(positions, line, column)
    |> result.lazy_or(fn() {
      use #(line, column) <- result.map(source_place(
        positions,
        line,
        column - 1,
      ))
      #(line, column + 1)
    }),
  )
  from_column(line_text(positions.source_lines, line), line, column)
}

fn source_place(
  positions: Positions,
  line: Int,
  column: Int,
) -> Result(#(Int, Int), Nil) {
  case positions.script {
    Some(script)
      if line >= script.generated_line
      && line < script.generated_line + script.count
    -> {
      let column = case line == script.generated_line {
        True -> column + script.indent
        False -> column
      }
      Ok(#(line - script.generated_line + script.source_line, column))
    }
    _ -> sourcemap.lookup(positions.map, line, column)
  }
}

/// The range in the component file for a range in the generated module. The
/// range can have generated code in it. The result then has only the part that
/// comes from the component file.
pub fn source_range(positions: Positions, range: Range) -> Result(Range, Nil) {
  let start = place(positions, range.start)
  let end = place(positions, range.end)
  let last = source_place(positions, end.0, end.1 - 1)
  case source_place(positions, start.0, start.1), last {
    Ok(from), Ok(to) -> Ok(between(positions, from, to))
    from, _ -> {
      let start = sourcemap.key(start.0, start.1)
      let end = sourcemap.key(end.0, end.1)
      let inside =
        dict.to_list(positions.to_source)
        |> list.filter(fn(pair) { pair.0 >= start && pair.0 < end })
        |> list.sort(fn(a, b) { int.compare(a.0, b.0) })
      case from, inside {
        Ok(from), _ -> {
          let to = list.last(inside) |> result.map(fn(pair) { pair.1 })
          Ok(between(positions, from, result.unwrap(to, from)))
        }
        Error(Nil), [#(_, from), ..] -> {
          let to = list.last(inside) |> result.map(fn(pair) { pair.1 })
          Ok(between(positions, from, result.unwrap(to, from)))
        }
        Error(Nil), [] -> Error(Nil)
      }
    }
  }
}

/// The range of the name of a `{#view}`, for its public function. See
/// `sourcemap.public_view`.
pub fn view_range(positions: Positions, range: Range) -> Result(Range, Nil) {
  use #(from, to) <- result.map(sourcemap.public_view(
    positions.map,
    place(positions, range.start),
  ))
  between(positions, from, to)
}

/// The range of the condition of an `{#if}`, for the range of a pattern that
/// gleamfc generated for it. See `sourcemap.condition`.
pub fn condition_range(
  positions: Positions,
  range: Range,
) -> Result(Range, Nil) {
  use #(from, to) <- result.map(sourcemap.condition(
    positions.map,
    place(positions, range.start),
  ))
  between(positions, from, to)
}

fn place(positions: Positions, at: Position) -> #(Int, Int) {
  let line = at.line + 1
  #(line, to_column(line_text(positions.generated_lines, line), at.character))
}

/// The range from one character of the component file to another one. If the
/// second one comes first, the range has only the first one.
fn between(positions: Positions, from: #(Int, Int), to: #(Int, Int)) -> Range {
  let to = case compare(to, from) {
    order.Lt -> from
    _ -> to
  }
  let position = fn(line, column) {
    from_column(line_text(positions.source_lines, line), line, column)
  }
  Range(position(from.0, from.1), position(to.0, to.1 + 1))
}

fn compare(a: #(Int, Int), b: #(Int, Int)) -> order.Order {
  order.break_tie(int.compare(a.0, b.0), int.compare(a.1, b.1))
}

// NAMES -----------------------------------------------------------------------

pub fn views(positions: Positions) -> List(codegen.View) {
  positions.views
}

/// The lines of the generated module, with the number of each line from 0.
pub fn generated_text(positions: Positions) -> List(#(Int, String)) {
  dict.to_list(positions.generated_lines)
  |> list.map(fn(line) { #(line.0 - 1, line.1) })
  |> list.sort(fn(a, b) { int.compare(a.0, b.0) })
}

/// The generated module as one text.
pub fn generated_code(positions: Positions) -> String {
  generated_text(positions)
  |> list.map(fn(line) { line.1 })
  |> string.join("\n")
}

pub fn compare_positions(a: Position, b: Position) -> order.Order {
  compare(#(a.line, a.character), #(b.line, b.character))
}

/// The text of the generated module from a position to the end of its line.
pub fn generated_after(positions: Positions, at: Position) -> String {
  let #(line, column) = place(positions, at)
  text.drop_start(line_text(positions.generated_lines, line), column - 1)
}

/// A line of the component file. The first line has the number 0.
pub fn source_line(positions: Positions, line: Int) -> String {
  line_text(positions.source_lines, line + 1)
}

/// The text of a range in one line of the generated module.
pub fn generated_name_at(positions: Positions, range: Range) -> String {
  line_text(positions.generated_lines, range.start.line + 1) |> part(range)
}

/// The text of a range in one line.
pub fn part(line: String, range: Range) -> String {
  let start = to_column(line, range.start.character)
  let end = to_column(line, range.end.character)
  string.slice(line, start - 1, int.max(0, end - start))
}

/// True if the character at a position of the generated module comes from the
/// component file.
pub fn has_source(positions: Positions, at: Position) -> Bool {
  let #(line, column) = place(positions, at)
  source_place(positions, line, column) != Error(Nil)
}

/// The range in the component file for a name in the generated module. The
/// text must be equal in both files. If the generated name has a prefix of
/// gleamfc, the range has the name without it. An empty range is a place where
/// an edit adds text.
pub fn exact_range(positions: Positions, range: Range) -> Result(Range, Nil) {
  use <- bool.lazy_guard(range.start == range.end, fn() {
    use at <- result.map(source(positions, range.start))
    Range(at, at)
  })
  let #(line, column) = place(positions, range.start)
  let name = generated_name_at(positions, range)
  let short = codegen.without_prefix(name)
  let column = column + string.length(name) - string.length(short)
  use from <- result.try(source_place(positions, line, column))
  let text = line_text(positions.source_lines, from.0)
  let length = string.length(short)
  case
    range.start.line == range.end.line
    && string.slice(text, from.1 - 1, length) == short
  {
    True -> Ok(between(positions, from, #(from.0, from.1 + length - 1)))
    False -> Error(Nil)
  }
}

/// The range in the component file for a range in the generated module that an
/// edit replaces. The two texts must be equal. An empty range in the markup
/// must be in an expression. `source_text` and `generated_code` give the texts.
pub fn verbatim_range(
  positions: Positions,
  range: Range,
  source_text: String,
  generated_code: String,
) -> Result(Range, Nil) {
  use <- bool.lazy_guard(range.start == range.end, fn() {
    use at <- result.try(source(positions, range.start))
    let #(_, rest) = split_at(source_text, at)
    let #(_, generated_rest) = split_at(generated_code, range.start)
    // White space has no place of its own. In an expression, both texts have
    // the same white space after the place.
    let is_before_space = case string.first(rest) {
      Ok(" " as space) | Ok("\n" as space) ->
        string.starts_with(generated_rest, space)
      _ -> False
    }
    let is_in_code =
      has_source(positions, range.start)
      || is_before_space
      || is_in_script(positions, range.start)
      || string.starts_with(rest, "}")
      || string.starts_with(rest, " as ")
    case is_in_code {
      True -> Ok(Range(at, at))
      False -> Error(Nil)
    }
  })
  let old = text_in(generated_code, range)
  let #(line, column) = place(positions, range.start)
  use #(line, column) <- result.try(source_place(positions, line, column))
  let start = from_column(line_text(positions.source_lines, line), line, column)
  let last = case range.end.character {
    0 -> Error(Nil)
    character ->
      Position(..range.end, character: character - 1)
      |> source(positions, _)
      |> result.map(fn(at) { Position(..at, character: at.character + 1) })
  }
  [last, source(positions, range.end)]
  |> list.filter_map(fn(end) { result.map(end, Range(start, _)) })
  |> list.find(fn(range) {
    compare_positions(range.start, range.end) != order.Gt
    && text_in(source_text, range) == old
  })
}

/// True for a position of the generated module that is in the script.
pub fn is_in_script(positions: Positions, at: Position) -> Bool {
  case positions.script {
    Some(Script(generated_line:, count:, ..)) ->
      at.line + 1 >= generated_line && at.line + 1 < generated_line + count
    None -> False
  }
}

/// True for a line of the script in the component file.
pub fn is_script_line(positions: Positions, line: Int) -> Bool {
  case positions.script {
    Some(Script(source_line:, count:, ..)) ->
      line + 1 > source_line && line + 1 < source_line + count
    None -> False
  }
}

/// The component file as one text.
pub fn source_text(positions: Positions) -> String {
  dict.to_list(positions.source_lines)
  |> list.sort(fn(a, b) { int.compare(a.0, b.0) })
  |> list.map(fn(line) { line.1 })
  |> string.join("\n")
}

fn text_in(text: String, range: Range) -> String {
  let #(before, _) = split_at(text, range.end)
  let #(_, text) = split_at(before, range.start)
  text
}

/// The parts of a text before and after a position.
pub fn split_at(text: String, at: Position) -> #(String, String) {
  let #(before, rest) = string.split(text, "\n") |> list.split(at.line)
  let #(line, rest) = case rest {
    [line, ..rest] -> #(line, rest)
    [] -> #("", [])
  }
  let column = to_column(line, at.character)
  #(
    string.join(list.append(before, [string.slice(line, 0, column - 1)]), "\n"),
    string.join([text.drop_start(line, column - 1), ..rest], "\n"),
  )
}

/// The place after a text that starts at a position.
pub fn after(at: Position, text: String) -> Position {
  case string.split(text, "\n") |> list.reverse {
    [last, _, ..] as lines ->
      Position(at.line + list.length(lines) - 1, utf16_length(last))
    _ -> Position(..at, character: at.character + utf16_length(text))
  }
}

/// The name at a position of the component file. `_` is not a name.
pub fn word(positions: Positions, at: Position) -> Result(Range, Nil) {
  let text = line_text(positions.source_lines, at.line + 1)
  let column = to_column(text, at.character)
  let #(before, after) = around(text, column, is_name_char)
  let length = string.length(before)
  case before <> after {
    "" | "_" -> Error(Nil)
    _ ->
      Ok(Range(
        from_column(text, at.line + 1, column - length),
        from_column(text, at.line + 1, column + string.length(after)),
      ))
  }
}

/// The name at a position of the generated module.
pub fn generated_word(
  positions: Positions,
  at: Position,
) -> Result(Range, Nil) {
  let #(line, column) = place(positions, at)
  let text = line_text(positions.generated_lines, line)
  let #(before, after) = around(text, column, is_name_char)
  case before <> after {
    "" -> Error(Nil)
    _ ->
      Ok(Range(
        from_column(text, line, column - string.length(before)),
        from_column(text, line, column + string.length(after)),
      ))
  }
}

/// The parts of a text directly before and directly after a column that have
/// only characters that fit.
fn around(
  text: String,
  column: Int,
  fits: fn(String) -> Bool,
) -> #(String, String) {
  let take = fn(chars) { list.take_while(chars, fits) }
  let #(before, after) = text.graphemes(text) |> list.split(column - 1)
  #(
    list.reverse(before) |> take |> list.reverse |> string.concat,
    take(after) |> string.concat,
  )
}

/// The tag of a component call that has a column in it, for example
/// `button.view` or `.pill`, and the column where it starts. `open` is the
/// text before the tag: `<` or `</`.
fn tag_at(
  line: String,
  column: Int,
  open: String,
) -> Result(#(String, Int), Nil) {
  let #(before, after) = around(line, column, is_tag_char)
  let start = column - string.length(before)
  let tag = before <> after
  let is_open = string.ends_with(string.slice(line, 0, start - 1), open)
  case is_open && string.contains(tag, ".") {
    True -> Ok(#(tag, start))
    False -> Error(Nil)
  }
}

fn is_tag_char(char: String) -> Bool {
  char == "." || is_name_char(char)
}

/// The name of a type can have uppercase letters.
pub fn is_name_char(char: String) -> Bool {
  text.is_name_char(string.lowercase(char))
}

/// If a range is in the opening tag of a component call, this gives the same
/// part of each closing tag that has the same name.
pub fn in_closing_tags(positions: Positions, range: Range) -> List(Range) {
  let line = range.start.line + 1
  let text = line_text(positions.source_lines, line)
  let column = to_column(text, range.start.character)
  let end = to_column(text, range.end.character)
  case tag_at(text, column, "<") {
    Error(Nil) -> []
    Ok(#(tag, start)) -> {
      use #(line, at) <- list.map(tags(positions, "</", tag))
      let first = at + column - start
      between(positions, #(line, first), #(line, first + end - column - 1))
    }
  }
}

/// The line and the column of each tag with a name. A tag in a comment, in the
/// script, or in the style is not a part of the result.
fn tags(positions: Positions, open: String, tag: String) -> List(#(Int, Int)) {
  let lines =
    dict.to_list(positions.source_lines)
    |> list.sort(fn(a, b) { int.compare(a.0, b.0) })
    |> list.map(fn(line) { line.1 })
    |> string.join("\n")
    |> sourcemap.blank_blocks
    |> string.split("\n")
    |> list.index_map(fn(text, index) { #(index + 1, text) })
  use #(line, text) <- list.flat_map(lines)
  let parts = string.split(text, open <> tag)
  let length = string.length(open <> tag)
  let #(_, found) =
    list.window_by_2(parts)
    |> list.fold(#(0, []), fn(state, pair) {
      let #(before, after) = pair
      let start = state.0 + string.length(before)
      let is_complete = !is_tag_char(string.slice(after, 0, 1))
      let found = case is_complete {
        True -> [#(line, start + string.length(open) + 1), ..state.1]
        False -> state.1
      }
      #(start + length, found)
    })
  list.reverse(found)
}

/// The position in the generated module for a position in the component file.
/// For a closing tag, it is the position of the same name in the opening tag.
pub fn generated_name(
  positions: Positions,
  at: Position,
) -> Result(Position, Nil) {
  let line = line_text(positions.source_lines, at.line + 1)
  let column = to_column(line, at.character)
  case tag_at(line, column, "</") {
    Error(Nil) -> generated(positions, at)
    Ok(#(tag, start)) -> {
      use #(line, first) <- result.try(list.first(tags(positions, "<", tag)))
      line_text(positions.source_lines, line)
      |> from_column(line, first + column - start)
      |> generated(positions, _)
    }
  }
}

// JSON ------------------------------------------------------------------------

pub fn from_json(value: JsonValue) -> Result(Position, Nil) {
  use line <- result.try(json_value.get_int(value, ["line"]))
  use character <- result.map(json_value.get_int(value, ["character"]))
  Position(line, character)
}

pub fn to_json(position: Position) -> JsonValue {
  Object([
    #("line", Int(position.line)),
    #("character", Int(position.character)),
  ])
}

pub fn range_from_json(value: JsonValue) -> Result(Range, Nil) {
  use start <- result.try(json_value.get(value, ["start"]))
  use start <- result.try(from_json(start))
  use end <- result.try(json_value.get(value, ["end"]))
  use end <- result.map(from_json(end))
  Range(start, end)
}

pub fn range_to_json(range: Range) -> JsonValue {
  Object([#("start", to_json(range.start)), #("end", to_json(range.end))])
}

// COLUMNS ---------------------------------------------------------------------

fn numbered(text: String) -> Dict(Int, String) {
  string.split(text, "\n")
  |> list.index_map(fn(line, index) { #(index + 1, line) })
  |> dict.from_list
}

fn line_text(lines: Dict(Int, String), line: Int) -> String {
  dict.get(lines, line) |> result.unwrap("")
}

/// Makes a protocol position from a line and a column that start at 1.
pub fn from_column(text: String, line: Int, column: Int) -> Position {
  // Gleam can answer for an earlier text. Its column can be after the end.
  Position(line - 1, utf16_length(string.slice(text, 0, column - 1)))
}

fn to_column(text: String, character: Int) -> Int {
  column_loop(text.graphemes(text), character, 1)
}

fn column_loop(chars: List(String), character: Int, column: Int) -> Int {
  case chars {
    [char, ..rest] if character > 0 ->
      column_loop(rest, character - utf16_length(char), column + 1)
    _ -> column + int.max(0, character)
  }
}

/// The length of a text as the protocol counts it.
pub fn utf16_length(text: String) -> Int {
  string.to_utf_codepoints(text)
  |> list.fold(0, fn(length, codepoint) {
    case string.utf_codepoint_to_int(codepoint) > 0xFFFF {
      True -> length + 2
      False -> length + 1
    }
  })
}
