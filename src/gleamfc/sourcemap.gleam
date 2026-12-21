//// Maps a position in a generated module back to the component file.
////
//// gleamfc copies each Gleam expression of the markup into the generated
//// module without changes, but `gleam format` can change the white space.
//// Thus, the map finds each expression in both files with white space
//// ignored, and maps a position character by character. A position in the
//// script maps by the text of its line.

import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/template.{
  type Attribute, type Node, type Part, Call, Case, Code, Each, Element, Event,
  Expression, Flag, If, Literal, RawText, Render, Spread, Text, Value,
}
import gleamfc/text

pub opaque type SourceMap {
  SourceMap(
    generated: Positions,
    source: Positions,
    /// Each expression found in both files: the start of the expression in
    /// the white-space-free text of each file, and its length there.
    spans: List(Span),
    /// The script lines of the generated module and of the source, for a
    /// position in the script.
    generated_lines: List(String),
    source_lines: List(String),
    script_start_line: Int,
    script_line_count: Int,
    view_line: Int,
  )
}

type Span {
  Span(generated: Int, source: Int, length: Int)
}

/// A text as graphemes without white space, with the offset of each of
/// them in the full text.
type Positions {
  Positions(
    squeezed: String,
    offsets: Dict(Int, Int),
    squeezed_index: Dict(Int, Int),
    line_starts: List(Int),
  )
}

/// Makes the map for one component file.
///
/// - `generated` is the formatted text of the generated module.
/// - `source` is the text of the component file.
/// - `script` is the script block: its content and the line of its first
///   character in the source, if the file has a script.
/// - `view` is the view of the file, if it has one.
pub fn new(
  generated generated: String,
  source source: String,
  script script: Option(#(String, Int)),
  view view: Option(codegen.View),
) -> SourceMap {
  let source = string.replace(source, "\r\n", "\n")
  let markup_only = blank_blocks(source)
  let generated_positions = positions(generated)
  let source_positions = positions(markup_only)
  let fragments = case view {
    Some(view) -> fragments(view)
    None -> []
  }
  let view_start =
    string.split_once(generated_positions.squeezed, "pubfnview(")
    |> result.map(fn(pair) { string.length(pair.0) })
    |> result.unwrap(0)
  let spans =
    locate(
      fragments,
      generated_positions.squeezed,
      source_positions.squeezed,
      view_start,
      0,
      [],
    )
  let generated_lines = string.split(generated, "\n")
  let view_line =
    generated_lines
    |> list.index_map(fn(line, index) { #(line, index + 1) })
    |> list.find(fn(pair) { string.starts_with(pair.0, "pub fn view(") })
    |> result.map(fn(pair) { pair.1 })
    |> result.unwrap(list.length(generated_lines) + 1)
  let #(script_lines, script_start_line) = case script {
    Some(#(content, line)) -> #(string.split(content, "\n"), line)
    None -> #([], 0)
  }
  SourceMap(
    generated: generated_positions,
    source: source_positions,
    spans:,
    generated_lines:,
    source_lines: script_lines,
    script_start_line:,
    script_line_count: list.length(script_lines),
    view_line:,
  )
}

/// Maps a line and a column of the generated module to a line and a column
/// of the component file. Lines and columns start at 1.
pub fn lookup(
  map: SourceMap,
  line: Int,
  column: Int,
) -> Result(#(Int, Int), Nil) {
  case line < map.view_line {
    True -> lookup_script(map, line, column)
    False -> lookup_markup(map, line, column)
  }
}

fn lookup_markup(
  map: SourceMap,
  line: Int,
  column: Int,
) -> Result(#(Int, Int), Nil) {
  use offset <- result.try(offset_of(map.generated, line, column))
  use index <- result.try(dict.get(map.generated.squeezed_index, offset))
  use span <- result.try(
    list.find(map.spans, fn(span) {
      index >= span.generated && index < span.generated + span.length
    }),
  )
  use source_offset <- result.try(dict.get(
    map.source.offsets,
    span.source + index - span.generated,
  ))
  Ok(line_and_column(map.source, source_offset))
}

/// Maps a script line by its text. If the same text is on more than one
/// line, the same occurrence number is used in both files.
fn lookup_script(
  map: SourceMap,
  line: Int,
  column: Int,
) -> Result(#(Int, Int), Nil) {
  use generated_line <- result.try(nth(map.generated_lines, line - 1))
  let wanted = string.trim(generated_line)
  use <- guard(wanted == "", Error(Nil))
  let occurrence =
    map.generated_lines
    |> list.take(line - 1)
    |> list.filter(fn(other) { string.trim(other) == wanted })
    |> list.length
  use #(source_line, index) <- result.try(
    map.source_lines
    |> list.index_map(fn(text, index) { #(text, index) })
    |> list.filter(fn(pair) { string.trim(pair.0) == wanted })
    |> nth(occurrence),
  )
  let column = column - indent_of(generated_line) + indent_of(source_line)
  Ok(#(map.script_start_line + index, int.max(column, 1)))
}

fn guard(condition: Bool, otherwise: a, next: fn() -> a) -> a {
  case condition {
    True -> otherwise
    False -> next()
  }
}

fn indent_of(line: String) -> Int {
  string.length(line) - string.length(string.trim_start(line))
}

fn nth(items: List(a), index: Int) -> Result(a, Nil) {
  items |> list.drop(index) |> list.first
}

// FRAGMENTS -------------------------------------------------------------------

/// The Gleam code of a view that comes from the component file, in the
/// order that the code generator writes it.
pub fn fragments(view: codegen.View) -> List(String) {
  let parameters =
    text.split_top_level(view.args, ",")
    |> list.map(string.trim)
    |> list.filter(fn(part) { part != "" })
  list.append(parameters, list.flat_map(view.nodes, node_fragments))
  |> list.filter(fn(code) { string.trim(code) != "" })
}

fn node_fragments(node: Node) -> List(String) {
  case node {
    Text(_) -> []
    Expression(code) | Render(code) -> [code]
    RawText(attributes:, ..) -> list.flat_map(attributes, attribute_fragments)
    Element(attributes:, children:, ..) ->
      list.append(
        list.flat_map(attributes, attribute_fragments),
        list.flat_map(children, node_fragments),
      )
    Call(function:, attributes:, children:) ->
      list.flatten([
        [function],
        list.flat_map(attributes, attribute_fragments),
        list.flat_map(children, node_fragments),
      ])
    If(branches:, otherwise:) ->
      list.append(
        list.flat_map(branches, fn(branch) {
          [branch.0, ..list.flat_map(branch.1, node_fragments)]
        }),
        list.flat_map(otherwise, node_fragments),
      )
    Each(items:, pattern:, index:, key:, body:) ->
      list.flatten([
        [items, pattern],
        option.values([index, key]),
        list.flat_map(body, node_fragments),
      ])
    Case(subject:, clauses:) -> [
      subject,
      ..list.flat_map(clauses, fn(clause) {
        [clause.0, ..list.flat_map(clause.1, node_fragments)]
      })
    ]
  }
}

fn attribute_fragments(attribute: Attribute) -> List(String) {
  case attribute {
    Value(parts:, ..) -> list.filter_map(parts, part_code)
    Flag(..) -> []
    Event(handler:, ..) -> [handler]
    Spread(code) -> [code]
  }
}

fn part_code(part: Part) -> Result(String, Nil) {
  case part {
    Code(code) -> Ok(code)
    Literal(_) -> Error(Nil)
  }
}

/// Finds each fragment in both texts. The search starts after the previous
/// match. If it fails, it starts again at the start of the text.
fn locate(
  fragments: List(String),
  generated: String,
  source: String,
  generated_from: Int,
  source_from: Int,
  found: List(Span),
) -> List(Span) {
  case fragments {
    [] -> list.reverse(found)
    [fragment, ..rest] -> {
      let squeezed = squeeze(fragment)
      let length = string.length(squeezed)
      let generated_at =
        find(generated, squeezed, generated_from)
        |> result.lazy_or(fn() { find(generated, squeezed, 0) })
      let source_at =
        find(source, squeezed, source_from)
        |> result.lazy_or(fn() { find(source, squeezed, 0) })
      case generated_at, source_at {
        Ok(g), Ok(s) ->
          locate(rest, generated, source, g + length, s + length, [
            Span(generated: g, source: s, length:),
            ..found
          ])
        _, _ ->
          locate(rest, generated, source, generated_from, source_from, found)
      }
    }
  }
}

fn find(text: String, part: String, from: Int) -> Result(Int, Nil) {
  case part {
    "" -> Error(Nil)
    _ ->
      string.drop_start(text, from)
      |> string.split_once(part)
      |> result.map(fn(pair) { from + string.length(pair.0) })
  }
}

// POSITIONS -------------------------------------------------------------------

fn squeeze(text: String) -> String {
  text
  |> string.to_graphemes
  |> list.filter(fn(char) { !is_space(char) })
  |> string.concat
}

fn is_space(char: String) -> Bool {
  char == " " || char == "\n" || char == "\t" || char == "\r"
}

fn positions(text: String) -> Positions {
  let chars = string.to_graphemes(text)
  let #(_, _, offsets, squeezed_index, squeezed, line_starts) =
    list.fold(chars, #(0, 0, dict.new(), dict.new(), [], [0]), fn(state, char) {
      let #(offset, count, offsets, index, squeezed, line_starts) = state
      let index = dict.insert(index, offset, count)
      let line_starts = case char {
        "\n" -> [offset + 1, ..line_starts]
        _ -> line_starts
      }
      case is_space(char) {
        True -> #(offset + 1, count, offsets, index, squeezed, line_starts)
        False -> #(
          offset + 1,
          count + 1,
          dict.insert(offsets, count, offset),
          index,
          [char, ..squeezed],
          line_starts,
        )
      }
    })
  Positions(
    squeezed: string.concat(list.reverse(squeezed)),
    offsets:,
    squeezed_index:,
    line_starts: list.reverse(line_starts),
  )
}

fn offset_of(positions: Positions, line: Int, column: Int) -> Result(Int, Nil) {
  use start <- result.map(nth(positions.line_starts, line - 1))
  start + column - 1
}

fn line_and_column(positions: Positions, offset: Int) -> #(Int, Int) {
  let before =
    list.take_while(positions.line_starts, fn(start) { start <= offset })
  let line = list.length(before)
  let start = list.last(before) |> result.unwrap(0)
  #(line, offset - start + 1)
}

/// Replaces the content of the `<script>` and `<style>` blocks with spaces.
/// The offsets and the line breaks stay the same. Thus, a search for markup
/// code does not find the same text in the script.
fn blank_blocks(source: String) -> String {
  blank_loop(source, ["<script", "<style"], "")
}

fn blank_loop(rest: String, openers: List(String), done: String) -> String {
  let next =
    openers
    |> list.filter_map(fn(opener) {
      string.split_once(rest, opener)
      |> result.map(fn(pair) { #(string.length(pair.0), opener) })
    })
    |> list.sort(fn(a, b) { int.compare(a.0, b.0) })
    |> list.first
  case next {
    Error(Nil) -> done <> rest
    Ok(#(at, opener)) -> {
      let before = string.slice(rest, 0, at)
      let after_opener = string.drop_start(rest, at)
      let close = "</" <> string.drop_start(opener, 1) <> ">"
      case string.split_once(after_opener, ">") {
        Error(Nil) -> done <> rest
        Ok(#(tag, body)) ->
          case string.split_once(body, close) {
            Error(Nil) -> done <> rest
            Ok(#(content, tail)) ->
              blank_loop(
                tail,
                openers,
                done <> before <> tag <> ">" <> spaces(content) <> close,
              )
          }
      }
    }
  }
}

fn spaces(text: String) -> String {
  text
  |> string.to_graphemes
  |> list.map(fn(char) {
    case char {
      "\n" -> "\n"
      _ -> " "
    }
  })
  |> string.concat
}

// OUTPUT ----------------------------------------------------------------------

/// One generated module and its map.
pub type Module {
  Module(
    generated_path: String,
    source_path: String,
    source: String,
    map: SourceMap,
  )
}

/// Rewrites the output of `gleam build`. Each location in a generated module
/// becomes the location in its component file, and the code line below it
/// shows the line of the component file.
pub fn rewrite(output: String, modules: List(Module)) -> String {
  output
  |> string.split("\n")
  |> rewrite_lines(modules, [])
  |> string.join("\n")
}

fn rewrite_lines(
  lines: List(String),
  modules: List(Module),
  out: List(String),
) -> List(String) {
  case lines {
    [] -> list.reverse(out)
    [line, ..rest] ->
      case location(line, modules) {
        Error(Nil) -> rewrite_lines(rest, modules, [line, ..out])
        Ok(#(prefix, module, generated_line, generated_column)) ->
          case lookup(module.map, generated_line, generated_column) {
            Error(Nil) ->
              rewrite_lines(rest, modules, [
                line
                  <> "  (code that gleamfc generated from "
                  <> module.source_path
                  <> ")",
                ..out
              ])
            Ok(#(source_line, source_column)) -> {
              // The gutter must be wide enough for the larger line number.
              let width =
                int.max(
                  string.length(prefix),
                  string.length(int.to_string(source_line)) + 1,
                )
              let header =
                pad("", width)
                <> "┌─ "
                <> module.source_path
                <> ":"
                <> int.to_string(source_line)
                <> ":"
                <> int.to_string(source_column)
              let #(snippet, rest) =
                rewrite_snippet(
                  rest,
                  module,
                  generated_line,
                  source_line,
                  source_column,
                  width,
                )
              rewrite_lines(
                rest,
                modules,
                list.append(list.reverse(snippet), [header, ..out]),
              )
            }
          }
      }
  }
}

/// Finds `┌─ path:line:column` with a path that ends in a generated module.
/// The prefix in the result is the white space before `┌─`.
fn location(
  line: String,
  modules: List(Module),
) -> Result(#(String, Module, Int, Int), Nil) {
  use #(prefix, place) <- result.try(string.split_once(line, "┌─ "))
  use <- guard(string.trim(prefix) != "", Error(Nil))
  case list.reverse(string.split(string.trim_end(place), ":")) {
    [column, line, ..path] -> {
      let path = string.join(list.reverse(path), ":")
      use module <- result.try(
        list.find(modules, fn(module) {
          path == module.generated_path
          || string.ends_with(path, "/" <> module.generated_path)
        }),
      )
      use line <- result.try(int.parse(line))
      use column <- result.try(int.parse(column))
      Ok(#(prefix, module, line, column))
    }
    _ -> Error(Nil)
  }
}

/// Rewrites the code lines that follow a location: the gutter line, the
/// numbered code line, and the caret line. Other shapes stay as they are.
fn rewrite_snippet(
  lines: List(String),
  module: Module,
  generated_line: Int,
  source_line: Int,
  source_column: Int,
  width: Int,
) -> #(List(String), List(String)) {
  let number = int.to_string(generated_line)
  case lines {
    [_gutter, code, carets, ..rest] ->
      case
        string.starts_with(string.trim_start(code), number <> " │"),
        source_text(module.source, source_line)
      {
        True, Ok(text) -> {
          let caret_body =
            string.split_once(carets, "│")
            |> result.map(fn(pair) { string.trim_start(pair.1) })
            |> result.unwrap("^")
          let snippet = [
            pad("", width) <> "│",
            pad(int.to_string(source_line), width - 1) <> " │ " <> text,
            pad("", width)
              <> "│ "
              <> string.repeat(" ", source_column - 1)
              <> caret_body,
          ]
          #(snippet, rest)
        }
        _, _ -> #([], lines)
      }
    _ -> #([], lines)
  }
}

fn pad(text: String, width: Int) -> String {
  string.pad_start(text, width, " ")
}

fn source_text(source: String, line: Int) -> Result(String, Nil) {
  source |> string.replace("\r\n", "\n") |> string.split("\n") |> nth(line - 1)
}
