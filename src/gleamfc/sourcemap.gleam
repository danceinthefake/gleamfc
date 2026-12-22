//// Maps a position in a generated module back to the component file.
////
//// gleamfc copies each Gleam expression of the markup into the generated
//// module, but `gleam format` can change the white space and the trailing
//// commas. Thus, the map finds each expression in both files with these
//// ignored, and maps a position character by character. A position in the
//// script maps by the text of its line.

import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/template.{
  type Attribute, type Node, type Part, Call, Case, ClassIf, Code, Each, Element,
  Event, Expression, Flag, If, Let, Literal, RawText, Render, Slot, Spread,
  StyleOf, Text, Value,
}
import gleamfc/text

pub opaque type SourceMap {
  SourceMap(
    /// The source position of each character of the markup code.
    markup: Dict(#(Int, Int), #(Int, Int)),
    /// The script lines of the generated module and of the source, for a
    /// position in the script.
    generated_lines: List(String),
    script_lines: List(String),
    script_start_line: Int,
    view_line: Int,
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
  let generated_lines = string.split(generated, "\n")
  let view_line =
    generated_lines
    |> list.take_while(fn(line) { !string.starts_with(line, "pub fn view(") })
    |> list.length
    |> int.add(1)
  let markup = case view {
    None -> dict.new()
    Some(view) -> {
      let view_code =
        marks(generated, True)
        |> list.drop_while(fn(mark) { mark.line < view_line })
      // The body starts at the first brace. A parameter has none.
      let body = list.drop_while(view_code, fn(mark) { mark.char != "{" })
      let source = marks(blank_blocks(source), False)
      let #(parameters, nodes) = fragments(view)
      dict.new()
      |> locate(parameters, view_code, source, view_code, source)
      |> locate(nodes, body, source, body, source)
      |> locate_defaults(view, body, source)
    }
  }
  let #(script_lines, script_start_line) = case script {
    Some(#(content, line)) -> #(string.split(content, "\n"), line)
    None -> #([], 0)
  }
  SourceMap(
    markup:,
    generated_lines:,
    script_lines:,
    script_start_line:,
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
    False -> dict.get(map.markup, #(line, column))
  }
}

/// Each character of the markup code: its place in the generated module and
/// its place in the component file.
pub fn markup_positions(map: SourceMap) -> Dict(#(Int, Int), #(Int, Int)) {
  map.markup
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
    map.script_lines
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

/// Gleam code from the component file. In the source, `before` comes
/// directly before the code and `after` comes directly after it.
type Fragment {
  Fragment(before: String, code: String, after: String)
  /// The name of an argument in a component call. In the generated code, a
  /// colon comes directly after it.
  Label(before: String, code: String)
  /// Fragments that have a different order in the two files. The source has
  /// `moved` and then `others`. The generated code has `others` first.
  Swapped(moved: List(Fragment), others: List(Fragment))
}

/// The parameters of a view and the code of its nodes, in the order that the
/// code generator writes them.
fn fragments(view: codegen.View) -> #(List(Fragment), List(Fragment)) {
  let parameters =
    text.split_top_level(view.args, ",")
    |> list.map(fn(parameter) {
      // The default is in a function after the view.
      let declaration =
        text.split_top_level(parameter, "=")
        |> list.first
        |> result.unwrap(parameter)
      Fragment("", declaration, "")
    })
  #(parameters, list.flat_map(view.nodes, node_fragments))
}

fn node_fragments(node: Node) -> List(Fragment) {
  case node {
    Text(_) -> []
    Expression(code) -> [Fragment("{", code, "}")]
    Let(code) -> [Fragment("{@let", code, "}")]
    Render(code) -> [Fragment("{@render", code, "}")]
    RawText(attributes:, ..) -> list.flat_map(attributes, attribute_fragments)
    Element(tag: "textarea", attributes:, children:) ->
      case template.value_of(attributes) {
        // The generated code has the value after the other attributes.
        Ok(#(before, value, after)) ->
          list.append(list.flat_map(before, attribute_fragments), [
            Swapped(
              list.filter_map(value, part_fragment),
              list.flat_map(after, attribute_fragments),
            ),
          ])
        Error(Nil) ->
          list.append(
            list.flat_map(attributes, attribute_fragments),
            list.flat_map(children, node_fragments),
          )
      }
    Element(attributes:, children:, ..) ->
      list.append(
        list.flat_map(attributes, attribute_fragments),
        list.flat_map(children, node_fragments),
      )
    Call(function:, attributes:, children:) -> {
      // The generated code has the slots before the children.
      let #(slots, children) = codegen.split_slots(children)
      list.flatten([
        [Fragment("<", function, "")],
        list.flat_map(attributes, fn(attribute) {
          let fragments = attribute_fragments(attribute)
          case attribute, string.ends_with(function, ".element") {
            Value(name:, ..), False | Flag(name:), False -> [
              Label("", name),
              ..fragments
            ]
            _, _ -> fragments
          }
        }),
        list.flat_map(slots, fn(slot) {
          [Label("{#slot", slot.0), ..slot_fragments(slot.1, slot.2)]
        }),
        list.flat_map(children, node_fragments),
      ])
    }
    Slot(parameters:, body:, ..) -> slot_fragments(parameters, body)
    If(branches:, otherwise:) ->
      branches
      |> list.index_map(fn(branch, index) {
        let before = case index {
          0 -> "{#if"
          _ -> "{:elseif"
        }
        [
          Fragment(before, branch.0, "}"),
          ..list.flat_map(branch.1, node_fragments)
        ]
      })
      |> list.flatten
      |> list.append(list.flat_map(otherwise, node_fragments))
    Each(items:, pattern:, index:, key:, body:, otherwise:) -> {
      // For a pattern that is not a name, the generated code has the index
      // before the pattern. The map then has no position for the index.
      let index = case index, text.is_name(pattern) {
        Some(index), True -> [Fragment(",", index, "")]
        _, _ -> []
      }
      let key = case key {
        Some(key) -> [Fragment("(", key, ")}")]
        None -> []
      }
      list.flatten([
        [Fragment("{#each", items, "as"), Fragment("as", pattern, "")],
        index,
        key,
        list.flat_map(body, node_fragments),
        list.flat_map(otherwise, node_fragments),
      ])
    }
    Case(subject:, clauses:) -> [
      Fragment("{#case", subject, "}"),
      ..list.flat_map(clauses, fn(clause) {
        [
          Fragment("{:is", clause.0, "}"),
          ..list.flat_map(clause.1, node_fragments)
        ]
      })
    ]
  }
}

fn slot_fragments(
  parameters: List(String),
  body: List(Node),
) -> List(Fragment) {
  parameters
  |> list.index_map(fn(parameter, index) {
    case index {
      0 -> Fragment("as", parameter, "")
      _ -> Fragment(",", parameter, "")
    }
  })
  |> list.append(list.flat_map(body, node_fragments))
}

fn attribute_fragments(attribute: Attribute) -> List(Fragment) {
  case attribute {
    Value(parts:, ..) | StyleOf(parts:, ..) ->
      list.filter_map(parts, part_fragment)
    Flag(..) | Event(handler: None, ..) -> []
    Event(handler: Some(code), ..)
    | ClassIf(condition: code, ..)
    | Spread(code) -> [
      Fragment("{", code, "}"),
    ]
  }
}

fn part_fragment(part: Part) -> Result(Fragment, Nil) {
  case part {
    Code(code) -> Ok(Fragment("{", code, "}"))
    Literal(_) -> Error(Nil)
  }
}

// SEARCH ----------------------------------------------------------------------

/// One character that is not white space, with its position. `inside` is True
/// if code from the component file cannot start here: the character is in a
/// string, or it continues a name.
type Mark {
  Mark(char: String, line: Int, column: Int, inside: Bool)
}

/// Finds each fragment in both texts and adds its characters to `found`. The
/// search continues after the previous fragment. If it finds nothing there,
/// it starts again at the start of the text.
fn locate(
  found: Dict(#(Int, Int), #(Int, Int)),
  fragments: List(Fragment),
  generated: List(Mark),
  source: List(Mark),
  all_generated: List(Mark),
  all_source: List(Mark),
) -> Dict(#(Int, Int), #(Int, Int)) {
  case fragments {
    [] -> found
    [Swapped(moved:, others:), ..rest] -> {
      let #(from, generated) =
        find_each(list.append(others, moved), generated, fn(fragment, marks) {
          in_generated(fragment, marks, all_generated)
        })
      let #(to, source) =
        find_each(list.append(moved, others), source, fn(fragment, marks) {
          in_source(fragment, marks, all_source)
        })
      let #(from_others, from_moved) = list.split(from, list.length(others))
      list.zip(list.append(from_moved, from_others), to)
      |> list.fold(found, fn(found, pair) { pair_marks(found, pair.0, pair.1) })
      |> locate(rest, generated, source, all_generated, all_source)
    }
    [fragment, ..rest] -> {
      let places = {
        use from <- result.try(in_generated(fragment, generated, all_generated))
        use to <- result.map(in_source(fragment, source, all_source))
        #(from, to)
      }
      case places {
        Error(Nil) ->
          locate(found, rest, generated, source, all_generated, all_source)
        Ok(#(#(from, generated), #(to, source))) ->
          pair_marks(found, from, to)
          |> locate(rest, generated, source, all_generated, all_source)
      }
    }
  }
}

/// Adds the positions of code that is in both files.
fn pair_marks(
  found: Dict(#(Int, Int), #(Int, Int)),
  from: List(Mark),
  to: List(Mark),
) -> Dict(#(Int, Int), #(Int, Int)) {
  use found, #(from, to) <- list.fold(list.zip(from, to), found)
  dict.insert(found, #(from.line, from.column), #(to.line, to.column))
}

/// Finds the fragments one after the other. A fragment that is not there has
/// no marks.
fn find_each(
  fragments: List(Fragment),
  marks: List(Mark),
  find: fn(Fragment, List(Mark)) -> Result(#(List(Mark), List(Mark)), Nil),
) -> #(List(List(Mark)), List(Mark)) {
  let #(places, marks) =
    list.fold(fragments, #([], marks), fn(state, fragment) {
      case find(fragment, state.1) {
        Ok(#(place, marks)) -> #([place, ..state.0], marks)
        Error(Nil) -> #([[], ..state.0], state.1)
      }
    })
  #(list.reverse(places), marks)
}

fn in_generated(
  fragment: Fragment,
  marks: List(Mark),
  all: List(Mark),
) -> Result(#(List(Mark), List(Mark)), Nil) {
  let find = fn(code, is_label) {
    let code = squeeze(code)
    find_generated(marks, code, is_label)
    |> result.lazy_or(fn() { find_generated(all, code, is_label) })
  }
  case fragment {
    Fragment(code:, ..) -> find(code, False)
    Label(code:, ..) -> find(code, True)
    Swapped(..) -> Error(Nil)
  }
}

fn in_source(
  fragment: Fragment,
  marks: List(Mark),
  all: List(Mark),
) -> Result(#(List(Mark), List(Mark)), Nil) {
  let find = fn(before, code, after, is_label) {
    let before = squeeze(before)
    let code = squeeze(code)
    let after = squeeze(after)
    find_source(marks, before, code, after, is_label)
    |> result.lazy_or(fn() { find_source(all, before, code, after, is_label) })
  }
  case fragment {
    Fragment(before:, code:, after:) -> find(before, code, after, False)
    Label(before:, code:) -> find(before, code, "", True)
    Swapped(..) -> Error(Nil)
  }
}

/// Finds the default of each optional argument. In the generated module, it is
/// the body of its own function.
fn locate_defaults(
  found: Dict(#(Int, Int), #(Int, Int)),
  view: codegen.View,
  generated: List(Mark),
  source: List(Mark),
) -> Dict(#(Int, Int), #(Int, Int)) {
  use found, parameter <- list.fold(text.split_top_level(view.args, ","), found)
  let places = {
    use #(declaration, code) <- result.try(string.split_once(parameter, "="))
    use label <- result.try(codegen.optional_labels(parameter) |> list.first)
    let start = "pub fn " <> codegen.default_function(label) <> "("
    use at_function <- result.try(after(generated, squeeze(start)))
    use at_body <- result.try(after(at_function, ["{"]))
    use #(from, _) <- result.try(take(at_body, squeeze(code), []))
    let before = squeeze(declaration <> "=")
    use #(to, _) <- result.map(find_source(
      source,
      before,
      squeeze(code),
      [],
      False,
    ))
    #(from, to)
  }
  case places {
    Ok(#(from, to)) -> pair_marks(found, from, to)
    Error(Nil) -> found
  }
}

/// The marks after the first place of `wanted`.
fn after(marks: List(Mark), wanted: List(String)) -> Result(List(Mark), Nil) {
  case take(marks, wanted, []), marks {
    Ok(#(_, rest)), _ -> Ok(rest)
    Error(Nil), [_, ..next] -> after(next, wanted)
    Error(Nil), [] -> Error(Nil)
  }
}

/// True if the value of an argument is the default that the code generator
/// adds, for example `button.default_kind()`.
fn is_default(value: List(Mark), label: List(String)) -> Bool {
  let after_module =
    list.drop_while(value, fn(mark) { is_name_char(mark.char) })
  let call =
    list.append(squeeze("." <> codegen.default_function("")), label)
    |> list.append(["(", ")"])
  take(after_module, call, []) != Error(Nil)
}

/// Finds code in the generated module. Returns its marks and the marks after
/// it. A name that has a colon after it is an argument label, and only a
/// `Label` fragment can match it.
fn find_generated(
  marks: List(Mark),
  code: List(String),
  is_label: Bool,
) -> Result(#(List(Mark), List(Mark)), Nil) {
  case marks {
    [] -> Error(Nil)
    [first, ..next] ->
      case first.inside, take(marks, code, []) {
        False, Ok(#(taken, rest)) ->
          case rest {
            [Mark(char: ":", ..), ..value] if is_label ->
              case is_default(value, code) {
                True -> find_generated(next, code, is_label)
                False -> Ok(#(taken, rest))
              }
            [Mark(char: ":", ..), ..] | [Mark(inside: True, ..), ..] ->
              find_generated(next, code, is_label)
            _ if is_label -> find_generated(next, code, is_label)
            _ -> Ok(#(taken, rest))
          }
        _, _ -> find_generated(next, code, is_label)
      }
  }
}

/// Finds `before`, `code`, and `after` in the component file. Returns the
/// marks of the code and the marks after it.
fn find_source(
  marks: List(Mark),
  before: List(String),
  code: List(String),
  after: List(String),
  is_label: Bool,
) -> Result(#(List(Mark), List(Mark)), Nil) {
  case marks {
    [] -> Error(Nil)
    [_, ..next] -> {
      let match = {
        use #(_, at_code) <- result.try(take(marks, before, []))
        use #(taken, rest) <- result.try(take(at_code, code, []))
        use _ <- result.try(take(rest, after, []))
        // An argument name must be a complete name in the source.
        case is_label, taken, rest {
          True, [Mark(inside: True, ..), ..], _ -> Error(Nil)
          True, _, [Mark(inside: True, ..), ..] -> Error(Nil)
          _, _, _ -> Ok(#(taken, rest))
        }
      }
      case match {
        Ok(match) -> Ok(match)
        Error(Nil) -> find_source(next, before, code, after, is_label)
      }
    }
  }
}

/// Takes `wanted` from the start of `marks`.
fn take(
  marks: List(Mark),
  wanted: List(String),
  taken: List(Mark),
) -> Result(#(List(Mark), List(Mark)), Nil) {
  case wanted, marks {
    [], _ -> Ok(#(list.reverse(taken), marks))
    [char, ..wanted], [mark, ..marks] if char == mark.char ->
      take(marks, wanted, [mark, ..taken])
    _, _ -> Error(Nil)
  }
}

fn squeeze(code: String) -> List(String) {
  marks(code, False) |> list.map(fn(mark) { mark.char })
}

/// The characters of a text that are not white space or a trailing comma.
/// `is_gleam` is True for a text that is only Gleam code. There, the marks
/// in a string or in a comment are `inside`.
fn marks(text: String, is_gleam: Bool) -> List(Mark) {
  marks_loop(string.to_graphemes(text), 1, 1, "", Plain, is_gleam, [])
}

type Place {
  Plain
  InString
  InComment
}

/// `previous` is the character before `chars`. The marks in `out` are in
/// reverse order.
fn marks_loop(
  chars: List(String),
  line: Int,
  column: Int,
  previous: String,
  place: Place,
  is_gleam: Bool,
  out: List(Mark),
) -> List(Mark) {
  case chars {
    [] -> list.reverse(out)
    ["\n", ..rest] -> {
      let place = case place {
        InComment -> Plain
        _ -> place
      }
      marks_loop(rest, line + 1, 1, "\n", place, is_gleam, out)
    }
    [" " as char, ..rest] | ["\t" as char, ..rest] | ["\r" as char, ..rest] ->
      marks_loop(rest, line, column + 1, char, place, is_gleam, out)
    [char, ..rest] -> {
      let inside =
        place != Plain
        || is_name_char(char)
        && { previous == "." || is_name_char(previous) }
      let out = case out, char {
        [Mark(char: ",", ..), ..before], ")"
        | [Mark(char: ",", ..), ..before], "]"
        | [Mark(char: ",", ..), ..before], "}"
        -> before
        _, _ -> out
      }
      let next_place = case is_gleam, place, char, rest {
        True, Plain, "\"", _ -> InString
        True, Plain, "/", ["/", ..] -> InComment
        True, InString, "\"", _ if previous != "\\" -> Plain
        _, _, _, _ -> place
      }
      // Two backslashes are one escaped backslash. It escapes nothing.
      let previous = case previous, char {
        "\\", "\\" -> ""
        _, _ -> char
      }
      marks_loop(rest, line, column + 1, previous, next_place, is_gleam, [
        Mark(char:, line:, column:, inside:),
        ..out
      ])
    }
  }
}

fn is_name_char(char: String) -> Bool {
  char != ""
  && string.contains(
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_",
    char,
  )
}

/// Replaces the comments and the content of the `<script>` and `<style>`
/// elements with spaces. The line breaks stay. Thus, a search for markup code
/// does not find the same text there.
fn blank_blocks(source: String) -> String {
  blank_loop(source, [])
}

fn blank_loop(source: String, done: List(String)) -> String {
  let next =
    [#("<!--", "-->"), #("<script", "</script>"), #("<style", "</style>")]
    |> list.filter_map(fn(block) {
      use #(before, rest) <- result.map(string.split_once(source, block.0))
      #(before, block.0, rest, block.1)
    })
    // Both texts start at the same place, so the block that comes first has
    // the text that the other one starts with.
    |> list.sort(fn(a, b) {
      case string.starts_with(b.0, a.0) {
        True -> order.Lt
        False -> order.Gt
      }
    })
    |> list.first
  case next {
    Error(Nil) -> string.concat(list.reverse([source, ..done]))
    Ok(#(before, open, rest, close)) -> {
      let #(tag, content) = case open {
        "<!--" -> #("", rest)
        _ -> split_tag(string.to_graphemes(rest), "", [])
      }
      let #(content, rest) =
        string.split_once(content, close) |> result.unwrap(#(content, ""))
      blank_loop(rest, [close, spaces(content), tag, open, before, ..done])
    }
  }
}

/// Splits the text after `<script` or `<style` at the end of the tag. A `>`
/// in a quoted value does not end the tag.
fn split_tag(
  chars: List(String),
  quote: String,
  taken: List(String),
) -> #(String, String) {
  case chars {
    [] -> #(string.concat(list.reverse(taken)), "")
    [">", ..rest] if quote == "" -> #(
      string.concat(list.reverse([">", ..taken])),
      string.concat(rest),
    )
    [char, ..rest] -> {
      let quote = case char, quote {
        "\"", "" | "'", "" -> char
        _, _ if char == quote -> ""
        _, _ -> quote
      }
      split_tag(rest, quote, [char, ..taken])
    }
  }
}

fn spaces(text: String) -> String {
  text
  |> string.split("\n")
  |> list.map(fn(line) { string.repeat(" ", string.length(line)) })
  |> string.join("\n")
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
          case
            lookup_range(
              module.map,
              generated_line,
              generated_column,
              caret_count(rest),
            )
          {
            Error(Nil) ->
              rewrite_lines(rest, modules, [
                line
                  <> "  (code that gleamfc generated from "
                  <> module.source_path
                  <> ")",
                ..out
              ])
            Ok(#(source_line, source_column, carets)) -> {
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
                  carets,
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

/// Maps a range of `count` columns. Gleam can mark more code than the
/// expression in the component file, for example a list that gleamfc
/// generated around it. The result is the source line, the first source
/// column in the range, and the number of source columns.
fn lookup_range(
  map: SourceMap,
  line: Int,
  column: Int,
  count: Int,
) -> Result(#(Int, Int, Int), Nil) {
  let places =
    list.repeat(Nil, count)
    |> list.index_map(fn(_, index) { lookup(map, line, column + index) })
    |> result.values
  use #(source_line, first) <- result.map(list.first(places))
  let last =
    places
    |> list.filter(fn(place) { place.0 == source_line })
    |> list.fold(first, fn(last, place) { int.max(last, place.1) })
  #(source_line, first, last - first + 1)
}

/// The number of `^` marks in the snippet after a location. The caret line
/// is the third line.
fn caret_count(lines: List(String)) -> Int {
  case lines {
    [_, _, carets, ..] -> int.max(1, list.length(string.split(carets, "^")) - 1)
    _ -> 1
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
  carets: Int,
  width: Int,
) -> #(List(String), List(String)) {
  let number = int.to_string(generated_line)
  case lines {
    [_gutter, code, caret_line, ..rest] ->
      case
        string.starts_with(string.trim_start(code), number <> " │"),
        source_text(module.source, source_line)
      {
        True, Ok(text) -> {
          let label = case string.split(caret_line, "^") |> list.last {
            Ok(label) -> string.trim_end(label)
            Error(Nil) -> ""
          }
          let snippet = [
            pad("", width) <> "│",
            pad(int.to_string(source_line), width - 1) <> " │ " <> text,
            pad("", width)
              <> "│ "
              <> string.repeat(" ", source_column - 1)
              <> string.repeat("^", carets)
              <> label,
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
