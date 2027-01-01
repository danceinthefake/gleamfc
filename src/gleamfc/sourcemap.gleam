//// Maps a position in a generated module back to the component file.
////
//// gleamfc copies each Gleam expression of the markup into the generated
//// module, but `gleam format` can change the white space and the trailing
//// commas. Thus, the map finds each expression in both files with these
//// ignored, and maps a position character by character. A position in the
//// script maps by the text of its line, or by its statement if the formatter
//// changed the line breaks.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/template.{
  type Attribute, type Node, type Part, AttributeIf, Call, Case, ClassIf, Code,
  Define, Each, Element, Event, Expression, Flag, If, Key, Let, Literal, RawText,
  Render, Slot, Spread, SpreadList, StyleOf, Text, Value,
}
import gleamfc/text

/// Positions by the `key` of a different position.
pub type Places =
  Dict(Int, #(Int, Int))

pub opaque type SourceMap {
  SourceMap(
    /// The source position of each character of the markup code. The key is
    /// the `key` of its position in the generated module.
    markup: Places,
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
/// - `views` has the views of the file, in the order of the generated module.
pub fn new(
  generated generated: String,
  source source: String,
  script script: Option(#(String, Int)),
  views views: List(codegen.View),
) -> SourceMap {
  let source = string.replace(source, "\r\n", "\n")
  let generated_lines = string.split(generated, "\n")
  let shadowed = codegen.shadowed(views)
  let view_line =
    generated_lines
    |> list.take_while(fn(line) {
      case views {
        [] -> True
        [first, ..] -> function_of(line, [first], shadowed) == Error(Nil)
      }
    })
    |> list.length
    |> int.add(1)
  let markup = case views {
    [] -> dict.new()
    _ -> {
      let code =
        marks(generated, True)
        |> list.drop_while(fn(mark) { mark.line < view_line })
      let source = marks(blank_blocks(source), False)
      let starts = view_starts(generated_lines, view_line, views, shadowed)
      let functions = function_marks(code, starts)
      use found, view <- list.fold(views, dict.new())
      let code = list.key_find(functions, view.name) |> result.unwrap([])
      // The body starts at the first brace. A parameter has none.
      let body = list.drop_while(code, fn(mark) { mark.char != "{" })
      let source = view_source(source, view, views)
      let #(parameters, nodes) = fragments(view, shadowed)
      found
      |> locate_name(view, code, source, shadowed)
      |> locate(parameters, code, source, code, source)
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

/// The view that has its code in the function that starts at a line of the
/// generated module.
fn function_of(
  line: String,
  views: List(codegen.View),
  shadowed: List(String),
) -> Result(String, Nil) {
  use <- guard(
    !string.starts_with(line, "pub fn ") && !string.starts_with(line, "fn "),
    Error(Nil),
  )
  list.map(views, fn(view) { view.name })
  |> list.find(fn(name) {
    let start = "fn " <> codegen.function_name(name, shadowed) <> "("
    string.starts_with(line, start) || string.starts_with(line, "pub " <> start)
  })
}

/// The line of each view function in the generated module, with its name. A
/// different function after them is one more start, with no name.
fn view_starts(
  lines: List(String),
  first: Int,
  views: List(codegen.View),
  shadowed: List(String),
) -> List(#(String, Int)) {
  let #(_, found) =
    list.drop(lines, first - 1)
    |> list.fold(#(first, []), fn(state, line) {
      let #(number, found) = state
      let is_public =
        list.any(views, fn(view) {
          string.starts_with(line, "pub fn " <> view.name <> "(")
        })
      case function_of(line, views, shadowed) {
        Ok(name) -> #(number + 1, [#(name, number), ..found])
        // The public function of a view that has a different name.
        Error(Nil) if is_public -> #(number + 1, [#("", number), ..found])
        Error(Nil) -> #(number + 1, found)
      }
    })
  list.reverse(found)
}

/// The marks of each view in the generated module, with its defaults. `starts`
/// is in the order of the module.
fn function_marks(
  code: List(Mark),
  starts: List(#(String, Int)),
) -> List(#(String, List(Mark))) {
  case starts {
    [] -> []
    [#(name, first), ..rest] -> {
      let code = list.drop_while(code, fn(mark) { mark.line < first })
      case rest {
        [] -> [#(name, code)]
        [#(_, next), ..] -> {
          let #(own, code) =
            list.split_while(code, fn(mark) { mark.line < next })
          [#(name, own), ..function_marks(code, rest)]
        }
      }
    }
  }
}

/// The marks of one view in the component file.
fn view_source(
  source: List(Mark),
  view: codegen.View,
  views: List(codegen.View),
) -> List(Mark) {
  // The marks are in the order of the file.
  let is_before = fn(mark: Mark, place: #(Int, Int)) {
    mark.line < place.0 || mark.line == place.0 && mark.column < place.1
  }
  case view.place {
    Some(#(start, end)) ->
      list.drop_while(source, is_before(_, start))
      |> list.take_while(is_before(_, end))
    None -> {
      let places =
        list.filter_map(views, fn(view) { option.to_result(view.place, Nil) })
      use mark <- list.filter(source)
      !list.any(places, fn(place) {
        !is_before(mark, place.0) && is_before(mark, place.1)
      })
    }
  }
}

/// Finds the name of a `{#view}`, so that an editor can go to it.
fn locate_name(
  found: Places,
  view: codegen.View,
  code: List(Mark),
  source: List(Mark),
  shadowed: List(String),
) -> Places {
  let name = squeeze(view.name)
  let function = codegen.function_name(view.name, shadowed)
  let prefix = string.drop_end(function, string.length(view.name))
  let places = {
    use from <- result.try(after(code, squeeze("fn" <> prefix)))
    use #(from, _) <- result.try(take(from, name, []))
    use to <- result.try(after(source, squeeze("{#view")))
    use #(to, _) <- result.map(take(to, name, []))
    #(from, to)
  }
  case view.place, places {
    Some(_), Ok(#(from, to)) -> pair_marks(found, from, to)
    _, _ -> found
  }
}

/// Maps a line and a column of the generated module to a line and a column
/// of the component file. Lines and columns start at 1.
pub fn lookup(
  map: SourceMap,
  line: Int,
  column: Int,
) -> Result(#(Int, Int), Nil) {
  case line < map.view_line {
    True ->
      lookup_script(map, line, column)
      |> result.lazy_or(fn() { lookup_statement(map, line, column) })
    False -> dict.get(map.markup, key(line, column))
  }
}

/// One number for a line and a column. A large file has thousands of positions,
/// and a `Dict` is much faster with a number than with a tuple. No line has ten
/// million characters.
pub fn key(line: Int, column: Int) -> Int {
  line * 10_000_000 + column
}

/// The line and the column of a `key`.
pub fn from_key(key: Int) -> #(Int, Int) {
  #(key / 10_000_000, key % 10_000_000)
}

/// Each character of the markup code: its place in the generated module and
/// its place in the component file.
pub fn markup_positions(map: SourceMap) -> Places {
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

/// Maps a position in a script statement that has different line breaks in the
/// two files, for example a long import. A statement starts at a line with no
/// indent. The first line of the generated statement finds it in the source.
fn lookup_statement(
  map: SourceMap,
  line: Int,
  column: Int,
) -> Result(#(Int, Int), Nil) {
  let lines = list.take(map.generated_lines, line)
  let inner =
    list.reverse(lines) |> list.take_while(fn(line) { !is_statement(line) })
  let start = line - list.length(inner)
  use first <- result.try(nth(lines, start - 1))
  use <- result.lazy_or(lookup_import(map, start, line, column))
  let generated =
    list.drop(lines, start - 1) |> string.join("\n") |> marks(True)
  use #(source, index) <- result.try(find_statement(
    map.script_lines,
    squeeze(first),
    0,
  ))
  use #(_, to) <- result.map(
    list.strict_zip(generated, list.take(source, list.length(generated)))
    |> result.unwrap([])
    |> list.take_while(fn(pair) { { pair.0 }.char == { pair.1 }.char })
    |> list.find(fn(pair) {
      { pair.0 }.line == line - start + 1 && { pair.0 }.column >= column
    }),
  )
  #(map.script_start_line + index + to.line - 1, to.column)
}

/// Maps a position in the names of an import. The formatter sorts the names, so
/// this compares each name.
fn lookup_import(
  map: SourceMap,
  start: Int,
  line: Int,
  column: Int,
) -> Result(#(Int, Int), Nil) {
  let generated = list.drop(map.generated_lines, start - 1)
  use first <- result.try(list.first(generated))
  use <- guard(!string.starts_with(first, "import "), Error(Nil))
  use #(module, _) <- result.try(string.split_once(first, "{"))
  let place = fn(mark: Mark) {
    mark.line == line - start + 1 && mark.column >= column
  }
  use item <- result.try(
    import_items(generated) |> list.find(list.any(_, place)),
  )
  let index = list.take_while(item, fn(mark) { !place(mark) }) |> list.length
  let chars = list.map(item, fn(mark) { mark.char })
  use #(_, source_index) <- result.try(find_statement(
    map.script_lines,
    squeeze(module <> "{"),
    0,
  ))
  use source <- result.try(
    list.drop(map.script_lines, source_index)
    |> import_items
    |> list.find(fn(item) { list.map(item, fn(mark) { mark.char }) == chars }),
  )
  use mark <- result.map(nth(source, index))
  #(map.script_start_line + source_index + mark.line - 1, mark.column)
}

/// The marks of each name in the braces of the import at the first line.
fn import_items(lines: List(String)) -> List(List(Mark)) {
  let text = string.join(lines, "\n")
  let text = case string.split_once(text, "}") {
    Ok(#(names, _)) -> names
    Error(Nil) -> text
  }
  marks(text, True)
  |> list.drop_while(fn(mark) { mark.char != "{" })
  |> list.drop(1)
  |> list.chunk(fn(mark) { mark.char == "," })
}

fn is_statement(line: String) -> Bool {
  case line {
    "" | " " <> _ | "\t" <> _ | "}" <> _ | ")" <> _ | "]" <> _ -> False
    _ -> True
  }
}

/// The marks of the source from the statement that starts with `first`, and
/// the index of its line.
fn find_statement(
  lines: List(String),
  first: List(String),
  index: Int,
) -> Result(#(List(Mark), Int), Nil) {
  case lines {
    [] -> Error(Nil)
    [line, ..rest] -> {
      let found = {
        // Most lines start differently. Look at the rest only if this one fits.
        let start = list.zip(squeeze(line), first)
        let fits = start != [] && list.all(start, fn(pair) { pair.0 == pair.1 })
        use <- guard(!fits, Error(Nil))
        let source = marks(string.join(lines, "\n"), True)
        take(source, first, []) |> result.replace(source)
      }
      case found {
        Ok(source) -> Ok(#(source, index))
        Error(Nil) -> find_statement(rest, first, index + 1)
      }
    }
  }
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
  /// A call of a `{#view}` in the same file, and the name of the function in
  /// the generated code. That name can have a prefix.
  Function(name: String, function: String)
  /// Fragments that have a different order in the two files. The source has
  /// `moved` and then `others`. The generated code has `others` first.
  Swapped(moved: List(Fragment), others: List(Fragment))
}

/// The parameters of a view and the code of its nodes, in the order that the
/// code generator writes them.
fn fragments(
  view: codegen.View,
  shadowed: List(String),
) -> #(List(Fragment), List(Fragment)) {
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
  #(parameters, list.flat_map(view.nodes, node_fragments(_, shadowed)))
}

fn node_fragments(node: Node, shadowed: List(String)) -> List(Fragment) {
  let inner = node_fragments(_, shadowed)
  case node {
    // `fragments` reads each view of the file.
    Text(_) | Define(..) -> []
    Expression(code) -> [Fragment("{", code, "}")]
    Let(code) -> [Fragment("{@let", code, "}")]
    Render(code) -> [Fragment("{@render", code, "}")]
    RawText(attributes:, ..) -> list.flat_map(attributes, attribute_fragments)
    Element(tag: "textarea", attributes:, children:) ->
      case
        template.value_of(attributes, "value")
        |> result.lazy_or(fn() {
          template.value_of(attributes, "default_value")
        })
      {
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
            list.flat_map(children, inner),
          )
      }
    Element(attributes:, children:, ..) ->
      list.append(
        list.flat_map(attributes, attribute_fragments),
        list.flat_map(children, inner),
      )
    Call(function:, attributes:, children:) -> {
      // The generated code has the slots before the children.
      let #(slots, children) = codegen.split_slots(children)
      list.flatten([
        [call_fragment(function, shadowed)],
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
          [Label("{#slot", slot.0), ..slot_fragments(slot.1, slot.2, shadowed)]
        }),
        list.flat_map(children, inner),
      ])
    }
    Slot(parameters:, body:, ..) -> slot_fragments(parameters, body, shadowed)
    Key(value:, body:) -> [
      Fragment("{#key", value, "}"),
      ..list.flat_map(body, inner)
    ]
    If(branches:, otherwise:) ->
      if_fragments(branches, list.flat_map(_, inner), otherwise)
    Each(items:, pattern:, index:, key:, body:, otherwise:) -> {
      let name = Fragment("as", pattern, "")
      let names = case index {
        None -> [name]
        Some(index) -> {
          let index = Fragment(",", index, "")
          case text.is_name(pattern) {
            True -> [name, index]
            // The generated code has the index before a different pattern.
            False -> [Swapped(moved: [name], others: [index])]
          }
        }
      }
      let key = case key {
        Some(key) -> [Fragment("(", key, ")}")]
        None -> []
      }
      list.flatten([
        [Fragment("{#each", items, "as")],
        names,
        key,
        list.flat_map(body, inner),
        list.flat_map(otherwise, inner),
      ])
    }
    Case(subject:, clauses:) -> [
      Fragment("{#case", subject, "}"),
      ..list.flat_map(clauses, fn(clause) {
        [Fragment("{:is", clause.0, "}"), ..list.flat_map(clause.1, inner)]
      })
    ]
  }
}

/// The fragments of an `{#if}`, in the markup or in a tag.
fn if_fragments(
  branches: List(#(String, a)),
  inner: fn(a) -> List(Fragment),
  otherwise: a,
) -> List(Fragment) {
  branches
  |> list.index_map(fn(branch, index) {
    let before = case index {
      0 -> "{#if"
      _ -> "{:elseif"
    }
    let condition = case template.condition(branch.0) {
      template.IsTrue(code) -> [Fragment(before, code, "}")]
      template.Matches(subject, pattern) -> [
        Fragment(before, subject, "is"),
        Fragment("is", pattern, "}"),
      ]
    }
    list.append(condition, inner(branch.1))
  })
  |> list.flatten
  |> list.append(inner(otherwise))
}

fn call_fragment(function: String, shadowed: List(String)) -> Fragment {
  case function {
    "." <> name -> Function(name, codegen.function_name(name, shadowed))
    _ -> Fragment("<", function, "")
  }
}

fn slot_fragments(
  parameters: List(String),
  body: List(Node),
  shadowed: List(String),
) -> List(Fragment) {
  parameters
  |> list.index_map(fn(parameter, index) {
    case index {
      0 -> Fragment("as", parameter, "")
      _ -> Fragment(",", parameter, "")
    }
  })
  |> list.append(list.flat_map(body, node_fragments(_, shadowed)))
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
    SpreadList(code) -> [Fragment("{..", code, "}")]
    AttributeIf(branches:, otherwise:) ->
      if_fragments(branches, list.flat_map(_, attribute_fragments), otherwise)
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
  found: Places,
  fragments: List(Fragment),
  generated: List(Mark),
  source: List(Mark),
  all_generated: List(Mark),
  all_source: List(Mark),
) -> Places {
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
fn pair_marks(found: Places, from: List(Mark), to: List(Mark)) -> Places {
  use found, #(from, to) <- list.fold(list.zip(from, to), found)
  dict.insert(found, key(from.line, from.column), #(to.line, to.column))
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
    Function(name:, function:) -> {
      let find = find_call(_, squeeze(function <> "("))
      use #(taken, rest) <- result.map(
        find(marks) |> result.lazy_or(fn() { find(all) }),
      )
      let prefix = string.length(function) - string.length(name)
      #(list.drop(taken, prefix) |> list.take(string.length(name)), rest)
    }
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
    Function(name:, ..) -> find("<.", name, "", False)
    Swapped(..) -> Error(Nil)
  }
}

/// Finds the default of each optional argument. In the generated module, it is
/// the body of its own function.
fn locate_defaults(
  found: Places,
  view: codegen.View,
  generated: List(Mark),
  source: List(Mark),
) -> Places {
  use found, parameter <- list.fold(text.split_top_level(view.args, ","), found)
  let places = {
    use #(declaration, code) <- result.try(string.split_once(parameter, "="))
    use label <- result.try(codegen.optional_labels(parameter) |> list.first)
    let start = "pub fn " <> codegen.default_function(view.name, label) <> "("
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
  let name = fn(marks) {
    list.split_while(marks, fn(mark: Mark) { is_name_char(mark.char) })
  }
  let #(first, rest) = name(value)
  // A call in the same file has no module.
  let #(function, rest) = case rest {
    [Mark(char: ".", ..), ..rest] -> name(rest)
    _ -> #(first, rest)
  }
  let function = list.map(function, fn(mark) { mark.char }) |> string.concat
  let default = codegen.default_function("view", string.concat(label))
  let is_function =
    function == default || string.ends_with(function, "_" <> default)
  is_function && take(rest, ["(", ")"], []) != Error(Nil)
}

/// Finds the call of a function that has no module before it.
fn find_call(
  marks: List(Mark),
  call: List(String),
) -> Result(#(List(Mark), List(Mark)), Nil) {
  case marks, call {
    [], _ -> Error(Nil)
    // Most marks have a different first character.
    [first, ..next], [char, ..] if first.char != char -> find_call(next, call)
    [first, ..next], _ ->
      case first.inside, take(marks, call, []) {
        False, Ok(found) -> Ok(found)
        _, _ -> find_call(next, call)
      }
  }
}

/// Finds code in the generated module. Returns its marks and the marks after
/// it. A name that has a colon after it is an argument label, and only a
/// `Label` fragment can match it.
fn find_generated(
  marks: List(Mark),
  code: List(String),
  is_label: Bool,
) -> Result(#(List(Mark), List(Mark)), Nil) {
  case marks, code {
    [], _ -> Error(Nil)
    [first, ..next], [char, ..] if first.char != char ->
      find_generated(next, code, is_label)
    [first, ..next], _ ->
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
  case marks, before, code {
    [], _, _ -> Error(Nil)
    [first, ..next], [char, ..], _
    | [first, ..next], [], [char, ..]
      if first.char != char
    -> find_source(next, before, code, after, is_label)
    [_, ..next], _, _ -> {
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
  marks_loop(text.graphemes(text), 1, 1, "", Plain, is_gleam, [])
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
      // Two backslashes are one escaped backslash. It escapes nothing. A name
      // after two dots is a list, not a field.
      let previous = case previous, char {
        ".", "." -> ".."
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
pub fn blank_blocks(source: String) -> String {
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
        _ -> split_tag(rest, "")
      }
      let #(content, rest) =
        string.split_once(content, close) |> result.unwrap(#(content, ""))
      blank_loop(rest, [close, spaces(content), tag, open, before, ..done])
    }
  }
}

/// Splits the text after `<script` or `<style` at the end of the tag. A `>`
/// in a quoted value does not end the tag.
fn split_tag(content: String, before: String) -> #(String, String) {
  case string.split_once(content, ">") {
    Error(Nil) -> #(before <> content, "")
    Ok(#(part, rest)) -> {
      let tag = before <> part <> ">"
      case open_quote(text.graphemes(tag), "") {
        "" -> #(tag, rest)
        _ -> split_tag(rest, tag)
      }
    }
  }
}

/// The quote that has no end, or an empty text.
fn open_quote(chars: List(String), quote: String) -> String {
  use quote, char <- list.fold(chars, quote)
  case char, quote {
    "\"", "" | "'", "" -> char
    _, _ if char == quote -> ""
    _, _ -> quote
  }
}

fn spaces(content: String) -> String {
  content
  |> string.split("\n")
  |> list.map(fn(line) { string.repeat(" ", text.length(line)) })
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
/// becomes the location in its component file, and the code below it shows
/// the line of the component file.
pub fn rewrite(output: String, modules: List(Module)) -> String {
  output
  |> string.split("\n")
  |> rewrite_lines(modules, [])
  |> split_messages([])
  |> unique_messages([])
  |> list.flat_map(add_hint)
  |> list.map(usual_names)
  |> string.join("\n")
}

/// `codegen.usual_names` for the text of a message, but not for a line of
/// code, because the marks below it depend on its length.
fn usual_names(line: String) -> String {
  case string.contains(line, "│") {
    True -> line
    False -> codegen.usual_names(line)
  }
}

/// Removes the messages about some files from the output of `rewrite`. The
/// result also has the files that had a message.
pub fn hide(output: String, files: List(String)) -> #(String, List(String)) {
  let #(kept, hidden) =
    string.split(output, "\n")
    |> split_messages([])
    |> list.map(fn(message) {
      let file =
        list.find(files, fn(file) { list.any(message, is_at(_, file)) })
      #(message, file)
    })
    |> list.partition(fn(message) { message.1 == Error(Nil) })
  let text = list.flat_map(kept, fn(message) { message.0 }) |> string.join("\n")
  let files = list.filter_map(hidden, fn(message) { message.1 })
  #(text, list.unique(files))
}

/// Does a line of a message give a place in a file?
fn is_at(line: String, file: String) -> Bool {
  case string.split_once(line, "┌─ ") {
    Ok(#(_, place)) ->
      string.starts_with(place, file <> ":")
      || string.contains(place, "/" <> file <> ":")
    Error(Nil) -> False
  }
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
        Ok(#(prefix, module, generated_line, generated_column)) -> {
          let start = #(generated_line, generated_column)
          let snippet = read_snippet(rest, start)
          let end =
            result.map(snippet, fn(snippet) { snippet.end })
            |> result.unwrap(start)
          let found = {
            use <- result.lazy_or(
              lookup_range(module.map, start, end)
              |> result.map(fn(place) { #(place, rest) }),
            )
            use <- result.lazy_or(
              public_view(module.map, start)
              |> result.map(fn(place) {
                #(first_line([place.0, place.1], place.0), rest)
              }),
            )
            use #(from, to) <- result.map(condition(module.map, start))
            #(first_line([from, to], from), first_condition_message(rest))
          }
          case found {
            Error(Nil) ->
              rewrite_lines(rest, modules, [
                line
                  <> "  (code that gleamfc generated from "
                  <> module.source_path
                  <> ")",
                ..out
              ])
            Ok(#(place, rest)) -> {
              let #(source_line, source_column, _) = place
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
              let #(lines, rest) = case
                snippet,
                source_text(module.source, source_line)
              {
                Ok(snippet), Ok(text) -> #(
                  source_snippet(text, place, snippet.label, width),
                  list.drop(rest, snippet.length),
                )
                _, _ -> #([], rest)
              }
              rewrite_lines(
                rest,
                modules,
                list.append(list.reverse(lines), [header, ..out]),
              )
            }
          }
        }
      }
  }
}

/// Maps a range. Gleam can mark more code than the expression in the
/// component file, for example a list that gleamfc generated around it. The
/// result is the source line, the first source column in the range, and the
/// number of source columns on that line.
fn lookup_range(
  map: SourceMap,
  start: #(Int, Int),
  end: #(Int, Int),
) -> Result(#(Int, Int, Int), Nil) {
  // A range of more than one line is usually a block. Its first line has the
  // code that the message is about, for example the value of a `case`.
  let line_end = case end.0 == start.0 {
    True -> end
    False -> #(
      start.0,
      nth(map.generated_lines, start.0 - 1)
        |> result.map(string.length)
        |> result.unwrap(start.1),
    )
  }
  let places = case start.0 < map.view_line {
    True ->
      list.repeat(Nil, line_end.1 - start.1 + 1)
      |> list.index_map(fn(_, index) { lookup(map, start.0, start.1 + index) })
      |> result.values
    False ->
      case places_between(map, start, line_end) {
        [] -> places_between(map, start, end)
        places -> places
      }
  }
  use first <- result.map(list.first(places))
  first_line(places, first)
}

/// The source positions of the markup code between two places of the
/// generated module, in the order of the generated module.
fn places_between(
  map: SourceMap,
  start: #(Int, Int),
  end: #(Int, Int),
) -> List(#(Int, Int)) {
  let start = key(start.0, start.1)
  let end = key(end.0, end.1)
  map.markup
  |> dict.to_list
  |> list.filter(fn(pair) { pair.0 >= start && pair.0 <= end })
  |> list.sort(fn(a, b) { int.compare(a.0, b.0) })
  |> list.map(fn(pair) { pair.1 })
}

fn compare(a: #(Int, Int), b: #(Int, Int)) -> order.Order {
  order.break_tie(int.compare(a.0, b.0), int.compare(a.1, b.1))
}

/// The part of the places that is on the line of `first`: the line, the
/// column of `first`, and the number of columns.
fn first_line(
  places: List(#(Int, Int)),
  first: #(Int, Int),
) -> #(Int, Int, Int) {
  let last =
    places
    |> list.filter(fn(place) { place.0 == first.0 })
    |> list.fold(first.1, fn(last, place) { int.max(last, place.1) })
  #(first.0, first.1, last - first.1 + 1)
}

/// The name of a `{#view}` for its public function, if the function only calls
/// the one that has the code of the view. See `codegen.function_name`. The
/// result is the source position of the first and the last character.
pub fn public_view(
  map: SourceMap,
  at: #(Int, Int),
) -> Result(#(#(Int, Int), #(Int, Int)), Nil) {
  use line <- result.try(nth(map.generated_lines, at.0 - 1))
  use <- guard(!string.starts_with(line, "pub fn "), Error(Nil))
  use #(name, _) <- result.try(string.split_once(text.drop_start(line, 7), "("))
  let start = "fn " <> codegen.function_name(name, [name])
  use #(_, number) <- result.try(
    list.index_map(map.generated_lines, fn(line, index) { #(line, index + 1) })
    |> list.find(fn(line) { string.starts_with(line.0, start <> "(") }),
  )
  let end = string.length(start)
  use from <- result.try(lookup(map, number, end - string.length(name) + 1))
  use to <- result.map(lookup(map, number, end))
  #(from, to)
}

/// Finds the condition of an `{#if}` for the `True` or the `False` that
/// gleamfc generated for it. If a condition is not a `Bool`, Gleam reports
/// these patterns and not the condition. The result is the source position of
/// the first and the last character of the condition.
///
/// Gleam then expects the type of the condition and finds a `Bool`. If the
/// condition has a pattern that matches each value, Gleam reports the `_`
/// after it, and the result is the position of the value. Use
/// `condition_message` to correct the message.
pub fn condition(
  map: SourceMap,
  at: #(Int, Int),
) -> Result(#(#(Int, Int), #(Int, Int)), Nil) {
  use line <- result.try(nth(map.generated_lines, at.0 - 1))
  let code = text.drop_start(line, at.1 - 1)
  // Gleam reports the arrow if the condition before it is not complete.
  let #(at, code) = case code {
    "->" <> _ -> {
      let start = string.length(line) - string.length(string.trim_start(line))
      #(#(at.0, start + 1), string.trim_start(line))
    }
    _ -> #(at, code)
  }
  let is_branch =
    list.any(["True ->", "False ->", "_ ->"], string.starts_with(code, _))
  use <- guard(!is_branch || lookup(map, at.0, at.1) != Error(Nil), Error(Nil))
  let places =
    marks(string.join(map.generated_lines, "\n"), True)
    |> list.take_while(fn(mark) {
      compare(#(mark.line, mark.column), at) == order.Lt
    })
    |> list.reverse
    |> before_open_brace(0)
    |> list.map(fn(mark) { dict.get(map.markup, key(mark.line, mark.column)) })
    |> list.take_while(result.is_ok)
    |> result.values
  use last <- result.try(list.first(places))
  use first <- result.map(list.last(places))
  #(first, last)
}

/// Goes back to the `{` that has no `}` yet. The marks are in reverse order.
fn before_open_brace(marks: List(Mark), depth: Int) -> List(Mark) {
  case marks {
    [] -> []
    [Mark(char: "}", inside: False, ..), ..rest] ->
      before_open_brace(rest, depth + 1)
    [Mark(char: "{", inside: False, ..), ..rest] if depth == 0 -> rest
    [Mark(char: "{", inside: False, ..), ..rest] ->
      before_open_brace(rest, depth - 1)
    [_, ..rest] -> before_open_brace(rest, depth)
  }
}

/// The message for a condition, from the message of Gleam about a pattern that
/// gleamfc generated for it. The expected type and the found type change
/// places.
pub fn condition_message(message: String) -> String {
  let is_always_true = string.contains(message, "pattern cannot be reached")
  use <- bool.guard(is_always_true, always_true(message))
  let is_incomplete = string.contains(message, "Found `->`")
  use <- bool.guard(is_incomplete, incomplete_condition(message))
  string.split(message, "\n")
  |> list.map(fn(line) {
    case line {
      "Expected type:" -> "Found type:"
      "Found type:" -> "Expected type:"
      _ -> line
    }
  })
  |> string.join("\n")
}

/// The text about the arrow is about code that the user did not write.
fn incomplete_condition(message: String) -> String {
  let before =
    string.split(message, "\n")
    |> list.take_while(fn(line) { !string.starts_with(line, "Found `->`") })
  string.join(
    list.append(before, ["This condition is not complete.", ""]),
    "\n",
  )
}

/// Keeps the title and the snippet, and changes the text after them.
fn always_true(message: String) -> String {
  let before =
    string.split(message, "\n")
    |> list.take_while(fn(line) { !string.starts_with(line, "This pattern") })
  let text = [
    "The pattern of this condition matches each value, so the condition is always",
    "true.",
    "",
    "Hint: To give a name to a part of a value, write {@let pattern = value}.",
    "",
  ]
  string.join(list.append(before, text), "\n")
}

/// `condition_message` for the lines before the next message.
fn first_condition_message(lines: List(String)) -> List(String) {
  let #(message, others) =
    list.split_while(lines, fn(line) { !is_message_start(line) })
  string.join(message, "\n")
  |> condition_message
  |> string.split("\n")
  |> list.append(others)
}

/// The hint for a message of Gleam about markup. If an event handler is a
/// function without its arguments, the type of the messages is a function.
/// Gleam then reports the markup around it, not the handler. A view is always
/// public, so it cannot use a private type.
pub fn hint(message: String) -> Result(String, Nil) {
  let private_type = {
    let start = "being used by this public export."
    use #(_, rest) <- result.try(string.split_once(message, start))
    string.trim_start(rest) |> string.split("\n") |> list.first
  }
  let is_function_message =
    string.contains(message, "Element(fn(")
    || string.contains(message, "Attribute(fn(")
  // `{list}` in a tag is one attribute, so Gleam finds a list too many.
  let is_attribute_list = case
    short_type(message, "Expected type:"),
    short_type(message, "Found type:")
  {
    Ok("Attribute(" <> _), Ok("List(Attribute(" <> _)
    | Ok("List(Attribute(" <> _), Ok("List(List(Attribute(" <> _)
    -> True
    _, _ -> False
  }
  let is_element_as_text =
    ["Found type:", "But this argument has this type:"]
    |> list.any(fn(start) {
      case string.split_once(message, start) {
        Ok(#(before, found)) ->
          string.contains(before, "\n\n    String\n")
          && is_element_type(string.trim_start(found))
        Error(Nil) -> False
      }
    })
  // Only the messages of the compiler start with `error: `.
  let is_unknown =
    string.contains(message, "error: Unknown ")
    || string.starts_with(message, "Unknown ")
  let has_no_model = is_unknown && string.contains(message, "name `model`")
  let has_no_option =
    is_unknown
    && list.any(
      ["type `Option`", "constructor `Some`", "constructor `None`"],
      fn(name) { string.contains(message, name) },
    )
  use <- result.lazy_or(value_hint(message))
  case private_type, is_function_message {
    _, _ if has_no_option ->
      Ok(
        "Hint: Add this import to the script:
import gleam/option.{type Option, None, Some}",
      )
    _, _ if is_element_as_text ->
      Ok("Hint: {...} shows text. To show an element, write {@render ...}.")
    _, _ if has_no_model ->
      Ok(
        "Hint: A view gets only its own arguments. For the main markup, write them in
the script tag, for example <script args=\"model: Model\">.",
      )
    _, _ if is_attribute_list ->
      Ok("Hint: To add a list of attributes to a tag, write {..attributes}.")
    Ok(name), _ ->
      Ok(
        "Hint: The views of a component file are public, so this type must be too:
pub type "
        <> string.trim(name),
      )
    _, False -> Error(Nil)
    _, True ->
      Ok(
        "Hint: An event handler in this markup is a function, not a message. Give it
its arguments. If it gets the value of the event, write _ there, for
example on:submit={Sent(_)}.",
      )
  }
}

/// The hint for code that is correct in JavaScript, or for a value that needs
/// a function before it is a text or a condition.
fn value_hint(message: String) -> Result(String, Nil) {
  let types = #(
    short_type(message, "Expected type:"),
    short_type(message, "Found type:"),
  )
  let has = string.contains(message, _)
  let is_unknown = has("nknown variable")
  let is_arrow = has("This parenthesis cannot be understood here") && has("=>")
  let is_emit =
    has("I can't figure out what to do with this character") && has("$emit(")
  let is_null = has("name `null`") || has("name `undefined`")
  let is_bool = has("name `true`") || has("name `false`")
  let has_no_field =
    has("This field does not exist") || has("nknown record field")
  // Only an event with the text of a field expects a function from a String.
  let is_field_event =
    { has("on:change") || has("on:input") }
    && has("Expected type:\n\n    fn(String) -> ")
  let is_bool_message = has("Found type:\n\n    fn(Bool) -> ")
  let hint = case types {
    _ if is_field_event && is_bool_message ->
      "This event gives the text of a field. For a checkbox, write on:check={...},
which gives a Bool."
    #(_, Ok("fn(" <> _)) if is_field_event -> ""
    _ if is_field_event ->
      "This event gives the text of the field to the message, for example
NameChanged(String). For a checkbox, write on:check={...}, which gives a Bool."
    #(Ok("String"), Ok("Int")) ->
      "To make a text from an Int, write int.to_string(value) and import gleam/int.
To join two texts, write <> and not +."
    #(Ok("String"), Ok("Float")) ->
      "To make a text from a Float, write float.to_string(value) and import
gleam/float."
    #(Ok("String"), Ok("Bool")) ->
      "To show something only if a value is True, write {#if value}...{/if}."
    #(Ok("String"), Ok("Option(String)")) ->
      "To use the text only if it is there, write {#if value is Some(text)}{text}{/if}."
    #(Ok("Bool"), Ok("String")) ->
      "A condition must be a Bool. For a text that is not empty, write value != \"\"."
    #(Ok("Bool"), Ok("List(" <> _)) ->
      "A condition must be a Bool. For a list that is not empty, write value != []."
    #(Ok("Bool"), Ok("Option(" <> _)) ->
      "A condition must be a Bool. For a value that is there, write
{#if value is Some(name)}."
    _ if is_arrow ->
      "An event handler is a message, for example on:click={Saved}. A function in
Gleam is fn(value) { ... }."
    _ if is_emit ->
      "Gleam has no $emit. The parent gives its message as an argument, for example
on:click={on_close}."
    _ if is_unknown && is_null ->
      "Gleam has no null. A value that can be absent has the type Option, with
Some(value) or None."
    _ if is_unknown && is_bool -> "In Gleam, write True and False."
    _ ->
      case
        has_no_field
        && has("does not have any fields")
        && !has("object oriented"),
        has("I can't figure out what to do with this character"),
        has("This operator has no value on its right side"),
        has("Found `[`")
      {
        True, _, _, _ ->
          "Gleam has functions, not methods, for example list.length(items) and
string.length(name)."
        _, True, _, _ ->
          "Gleam has no `text ${value}` and no a ? b : c. Join texts with <>, and use
{#if condition} or a case expression."
        _, _, True, _ ->
          "To show markup only if a condition is True, write
{#if condition}...{/if}."
        _, _, _, True ->
          "Gleam has no items[0]. Use {#each items as item}, or list.first(items)."
        _, _, _, _ -> ""
      }
  }
  case hint {
    "" -> Error(Nil)
    _ -> Ok("Hint: " <> hint)
  }
}

/// The type after a title in a message, without the names of modules. For
/// `List(attribute.Attribute(a))`, it is `List(Attribute(a))`.
fn short_type(message: String, title: String) -> Result(String, Nil) {
  use #(_, rest) <- result.try(string.split_once(message, title <> "\n\n"))
  use line <- result.map(string.split(rest, "\n") |> list.first)
  string.trim(line)
  |> string.split("(")
  |> list.map(fn(part) {
    string.split(part, ".") |> list.last |> result.unwrap(part)
  })
  |> string.join("(")
}

/// True for `Element(a)` and `gleamfc_element.Element(a)`, but not for a list.
fn is_element_type(type_: String) -> Bool {
  case string.split_once(type_, "(") {
    Ok(#(name, _)) -> name == "Element" || string.ends_with(name, ".Element")
    Error(Nil) -> False
  }
}

fn add_hint(message: List(String)) -> List(String) {
  let is_markup =
    list.any(message, fn(line) {
      string.contains(line, "┌─ ") && string.contains(line, ".gleamfc")
    })
  case is_markup, hint(string.join(message, "\n")) {
    True, Ok(hint) -> {
      let #(after, text) =
        list.reverse(message)
        |> list.split_while(fn(line) { string.trim(line) == "" })
      list.append(list.reverse(text), ["", ..string.split(hint, "\n")])
      |> list.append(after)
    }
    _, _ -> message
  }
}

fn is_message_start(line: String) -> Bool {
  string.starts_with(line, "error: ") || string.starts_with(line, "warning: ")
}

/// Splits the output into messages. The first one can be other text.
fn split_messages(
  lines: List(String),
  out: List(List(String)),
) -> List(List(String)) {
  case lines {
    [] -> list.reverse(out)
    [first, ..rest] -> {
      let #(message, rest) =
        list.split_while(rest, fn(line) { !is_message_start(line) })
      split_messages(rest, [[first, ..message], ..out])
    }
  }
}

/// Removes a message that is the same as the one before it. A condition that
/// is not a `Bool` has one message for `True` and one for `False`.
fn unique_messages(
  messages: List(List(String)),
  out: List(List(String)),
) -> List(List(String)) {
  case messages, out {
    [], _ -> list.reverse(out)
    [[first, ..] as message, ..rest], [previous, ..before] -> {
      let text = fn(message) { string.trim_end(string.join(message, "\n")) }
      case is_message_start(first) && text(message) == text(previous) {
        // The last message has the last line break of the output.
        True -> unique_messages(rest, [message, ..before])
        False -> unique_messages(rest, [message, ..out])
      }
    }
    [message, ..rest], _ -> unique_messages(rest, [message, ..out])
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

/// The code lines after a location: the number of lines, the last place that
/// Gleam marks, and the text after the marks.
type Snippet {
  Snippet(length: Int, end: #(Int, Int), label: String)
}

/// Reads the lines after a location: an empty line, the numbered code lines,
/// and the marks. Gleam marks one line with `^^^`. For more lines, it draws a
/// line on the left side, which ends in `╰───^`.
fn read_snippet(
  lines: List(String),
  start: #(Int, Int),
) -> Result(Snippet, Nil) {
  case lines {
    [_, code, marks, ..] -> {
      let number = int.to_string(start.0) <> " │"
      let is_code = string.starts_with(string.trim_start(code), number)
      use <- guard(!is_code, Error(Nil))
      let is_long =
        string.starts_with(after_gutter(code), "╭")
        || string.starts_with(after_gutter(marks), "╭")
      case is_long, string.split(marks, "^") {
        True, _ -> read_long_snippet(list.drop(lines, 1), start.0, 1)
        False, [_, _, ..] as parts -> {
          let end = #(start.0, start.1 + list.length(parts) - 2)
          Ok(Snippet(length: 3, end:, label: last_part(parts)))
        }
        False, _ -> Error(Nil)
      }
    }
    _ -> Error(Nil)
  }
}

fn read_long_snippet(
  lines: List(String),
  number: Int,
  length: Int,
) -> Result(Snippet, Nil) {
  case lines {
    [] -> Error(Nil)
    [line, ..rest] -> {
      let text = after_gutter(line)
      case string.starts_with(text, "╰"), string.split(text, "^") {
        True, [before, ..] as parts -> {
          // The line on the left side and a space are before the code.
          let end = #(number, string.length(before) - 1)
          Ok(Snippet(length: length + 1, end:, label: last_part(parts)))
        }
        _, _ -> {
          let number =
            string.split_once(line, "│")
            |> result.try(fn(pair) { int.parse(string.trim(pair.0)) })
            |> result.unwrap(number)
          read_long_snippet(rest, number, length + 1)
        }
      }
    }
  }
}

fn after_gutter(line: String) -> String {
  case string.split_once(line, "│ ") {
    Ok(#(_, text)) -> text
    Error(Nil) -> ""
  }
}

fn last_part(parts: List(String)) -> String {
  list.last(parts) |> result.unwrap("") |> string.trim_end
}

/// The code lines for a place in the component file.
fn source_snippet(
  text: String,
  place: #(Int, Int, Int),
  label: String,
  width: Int,
) -> List(String) {
  let #(line, column, count) = place
  [
    pad("", width) <> "│",
    pad(int.to_string(line), width - 1) <> " │ " <> text,
    pad("", width)
      <> "│ "
      <> string.repeat(" ", column - 1)
      <> string.repeat("^", count)
      <> label,
  ]
}

fn pad(text: String, width: Int) -> String {
  string.pad_start(text, width, " ")
}

fn source_text(source: String, line: Int) -> Result(String, Nil) {
  source |> string.replace("\r\n", "\n") |> string.split("\n") |> nth(line - 1)
}
