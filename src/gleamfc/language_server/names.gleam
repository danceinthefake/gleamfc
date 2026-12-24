//// The names in a generated module that belong together.
////
//// A name in a component file can be more than one name in the generated
//// module. For example, the argument `title` is a label and a parameter, and
//// it can have a function for its default. Gleam knows them as different
//// names, so a rename must ask for each one.

import gleam/list
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/language_server/positions.{
  type Position, type Positions, type Range, Position,
}
import gleamfc/text

pub type Names {
  Names(
    /// Each group has the places of one name of the component file.
    groups: List(List(Place)),
    /// The first and the last line of each function that has only copies of
    /// code from other places. gleamfc writes these functions again.
    copies: List(#(Int, Int)),
    /// The names of the imported modules.
    modules: List(String),
  )
}

/// The place where the generated module defines a name.
pub type Place {
  Name(at: Position)
  /// The function that gives a default. `rename` makes its new name from the
  /// new name of the group.
  Default(at: Position, rename: fn(String) -> String)
}

pub fn new(positions: Positions) -> Names {
  let lines = positions.generated_text(positions)
  let views = positions.views(positions)
  let shadowed = codegen.shadowed(views)
  let modules =
    positions.generated_code(positions)
    |> codegen.imports
    |> list.map(fn(module) { module.1 })
  let found = list.map(views, view_names(_, positions, lines, shadowed))
  Names(
    groups: list.flat_map(found, fn(names) { names.groups })
      |> list.filter(fn(group) { group != [] }),
    copies: list.flat_map(found, fn(names) { names.copies }),
    modules:,
  )
}

/// The other places of the name that has a definition at `at`.
pub fn linked(names: Names, at: Position) -> List(Place) {
  names.groups
  |> list.filter(list.any(_, fn(place) { place == Name(at) }))
  |> list.flatten
  |> list.filter(fn(place) { place != Name(at) })
}

/// True if gleamfc writes the code at `range` again from other code of the
/// component file. A rename does not have to change it.
pub fn is_copy(names: Names, positions: Positions, range: Range) -> Bool {
  let line = range.start.line
  let name = positions.generated_name_at(positions, range)
  let after = positions.generated_after(positions, range.end)
  list.any(names.copies, fn(copy) { line >= copy.0 && line <= copy.1 })
  || list.any(names.groups, list.any(_, fn(place) { place.at == range.start }))
  // A call that gleamfc adds uses the name that the script gives a module.
  || string.starts_with(after, ".")
  && list.contains(names.modules, name)
  || is_added_label(after)
}

/// True if a text comes after the label of an argument that gleamfc adds to a
/// call, for example `kind: button.default_kind()`.
fn is_added_label(after: String) -> Bool {
  case after {
    ": " <> value ->
      case string.split_once(value, "()") {
        Error(Nil) -> False
        Ok(#(function, _)) -> {
          let name =
            string.split(function, ".") |> list.last |> result.unwrap("")
          let is_name = list.all(string.to_graphemes(name), text.is_name_char)
          let is_default =
            string.starts_with(name, "default_")
            || string.contains(name, "_default_")
          is_name && is_default
        }
      }
    _ -> False
  }
}

fn view_names(
  view: codegen.View,
  positions: Positions,
  lines: List(#(Int, String)),
  shadowed: List(String),
) -> Names {
  let parameters = codegen.parse_parameters(view.args)
  let public = find(lines, "pub fn ", view.name)
  let private = case codegen.function_name(view.name, shadowed) {
    name if name == view.name -> Error(Nil)
    name -> find(lines, "fn ", name)
  }
  let functions = list.filter_map([public, private], fn(function) { function })
  let defaults =
    list.map(parameters, fn(parameter) {
      use label <- result.try(parameter.label)
      use function <- result.map(find(
        lines,
        "pub fn ",
        codegen.default_function(view.name, label),
      ))
      #(label, function)
    })
  let view_group = case view.name {
    // gleamfc needs this name.
    "view" -> []
    _ ->
      list.append(
        list.map(functions, fn(function) { Name(function.0) }),
        list.filter_map(defaults, fn(default) {
          use #(label, function) <- result.map(default)
          Default(function.0, codegen.default_function(_, label))
        }),
      )
  }
  let headers =
    list.map(functions, fn(function) { header(function.1, function.0) })
  let arguments =
    list.index_map(defaults, fn(default, index) {
      let names =
        list.filter_map(headers, fn(header) {
          list.drop(header, index) |> list.first
        })
      let places = list.flat_map(names, argument_places(_, positions))
      case default {
        Ok(#(_, function)) -> [
          Default(function.0, codegen.default_function(view.name, _)),
          ..places
        ]
        Error(Nil) -> places
      }
    })
  let copies = case private {
    Ok(_) -> [public, ..list.map(defaults, result.map(_, fn(pair) { pair.1 }))]
    Error(Nil) -> list.map(defaults, result.map(_, fn(pair) { pair.1 }))
  }
  Names(
    groups: [view_group, ..arguments],
    copies: list.filter_map(copies, result.map(_, function_lines)),
    modules: [],
  )
}

/// The definition of a function: the place of its name, and the module from
/// its first line.
type Function =
  #(Position, List(#(Int, String)))

fn find(
  lines: List(#(Int, String)),
  prefix: String,
  name: String,
) -> Result(Function, Nil) {
  let start = prefix <> name <> "("
  case list.drop_while(lines, fn(line) { !string.starts_with(line.1, start) }) {
    [#(line, _), ..] as rest ->
      Ok(#(Position(line, string.length(prefix)), rest))
    [] -> Error(Nil)
  }
}

fn function_lines(function: Function) -> #(Int, Int) {
  let #(Position(line:, ..), lines) = function
  let last =
    list.find(lines, fn(line) { line.1 == "}" })
    |> result.map(fn(line) { line.0 })
    |> result.unwrap(line)
  #(line, last)
}

/// The places of one argument in one function. The label is a part only if the
/// component file does not have it: `title` there is `title title` here.
fn argument_places(names: List(Position), positions: Positions) -> List(Place) {
  case names {
    [label, name] ->
      case
        positions.has_source(positions, label),
        positions.has_source(positions, name)
      {
        False, True -> [Name(label), Name(name)]
        // The public function of a view that has its code in another one.
        False, False -> [Name(label)]
        True, _ -> []
      }
    _ -> []
  }
}

/// The places of the names of each parameter, from the head of a function. A
/// parameter has a name, or a label and a name.
fn header(lines: List(#(Int, String)), name: Position) -> List(List(Position)) {
  let text =
    list.take_while(lines, fn(line) { line.1 != "}" })
    |> list.map(fn(line) { line.1 })
    |> string.join("\n")
  let before = case string.split_once(text, "(") {
    Ok(#(before, _)) -> string.length(before) + 1
    Error(Nil) -> 0
  }
  text.drop_start(text, before)
  |> string.to_graphemes
  |> header_loop(Position(name.line, before), 0, InNames, [], [])
}

type Part {
  InNames
  InName
  InType
  InComment(before: Part)
}

fn header_loop(
  chars: List(String),
  at: Position,
  depth: Int,
  place: Part,
  names: List(Position),
  done: List(List(Position)),
) -> List(List(Position)) {
  let finish = fn() {
    case names {
      [] -> done
      _ -> [list.reverse(names), ..done]
    }
  }
  let right = Position(at.line, at.character + 1)
  case chars, place {
    [], _ -> list.reverse(finish())
    ["\n", ..rest], _ -> {
      let place = case place {
        InComment(before) -> before
        InName -> InNames
        _ -> place
      }
      header_loop(rest, Position(at.line + 1, 0), depth, place, names, done)
    }
    [_, ..rest], InComment(_) ->
      header_loop(rest, right, depth, place, names, done)
    ["/", "/", ..], _ ->
      header_loop(chars, at, depth, InComment(place), names, done)
    [")", ..], _ if depth == 0 -> list.reverse(finish())
    [",", ..rest], _ if depth == 0 ->
      header_loop(rest, right, depth, InNames, [], finish())
    [":", ..rest], _ -> header_loop(rest, right, depth, InType, names, done)
    ["(", ..rest], _ -> header_loop(rest, right, depth + 1, place, names, done)
    [")", ..rest], _ -> header_loop(rest, right, depth - 1, place, names, done)
    [" ", ..rest], InName ->
      header_loop(rest, right, depth, InNames, names, done)
    [" ", ..rest], _ | [_, ..rest], InType | [_, ..rest], InName ->
      header_loop(rest, right, depth, place, names, done)
    [_, ..rest], InNames ->
      header_loop(rest, right, depth, InName, [at, ..names], done)
  }
}
