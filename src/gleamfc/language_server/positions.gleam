//// Changes positions between a component file and its generated module.
////
//// The language server protocol counts lines and columns from 0, and it
//// counts a column in UTF-16 code units. The source map counts from 1, and it
//// counts graphemes. A `Position` here is a position of the protocol.

import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleamfc/compiler
import gleamfc/sourcemap.{type SourceMap}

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
    to_source: Dict(#(Int, Int), #(Int, Int)),
    to_generated: Dict(#(Int, Int), #(Int, Int)),
    script: Option(Script),
    source_lines: Dict(Int, String),
    generated_lines: Dict(Int, String),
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
      dict.insert(found, to, from)
    })
  let script = {
    use #(content, line) <- option.then(output.script)
    let trimmed = string.trim(content)
    case trimmed, string.split_once(generated, trimmed) {
      "", _ | _, Error(Nil) -> None
      _, Ok(#(before, _)) -> {
        let lead =
          string.drop_end(content, string.length(string.trim_start(content)))
        let lead_lines = string.split(lead, "\n")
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
  )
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
  places: Dict(#(Int, Int), #(Int, Int)),
  text: String,
  line: Int,
  column: Int,
) -> Result(#(Int, Int), Nil) {
  use <- result.lazy_or(dict.get(places, #(line, column)))
  case dict.get(places, #(line, column - 1)) {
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
      let inside =
        dict.to_list(positions.to_source)
        |> list.filter(fn(pair) {
          compare(pair.0, start) != order.Lt && compare(pair.0, end) == order.Lt
        })
        |> list.sort(fn(a, b) { compare(a.0, b.0) })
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
  let before = string.slice(text, 0, column - 1)
  // A column after the end of the line stays after the end.
  let extra = int.max(0, column - 1 - string.length(before))
  Position(line - 1, utf16_length(before) + extra)
}

fn to_column(text: String, character: Int) -> Int {
  column_loop(string.to_graphemes(text), character, 1)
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
