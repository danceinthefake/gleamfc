//// Old modules. If a component file has an error, gleamfc does not write its
//// module, and the previous one stays. Gleam then compiles the other modules
//// with the previous one. Their messages are correct only if the public part of
//// the component did not change. This module finds the ones that are not.

import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/compiler
import gleamfc/sfc
import gleamfc/text

/// The public functions that gleamfc makes, not the script. Their result comes
/// from the markup, so only their arguments are compared.
const generated = ["view", "component", "register", "element"]

/// Does the previous module still have the public part of a component file
/// that has an error? `format` is `gleam format`.
pub fn is_current(
  source source: String,
  path path: String,
  module_name module_name: String,
  previous previous: String,
  format format: fn(String) -> Result(String, Nil),
) -> Bool {
  let views =
    list.append(generated, list.map(sfc.views(source), fn(view) { view.0 }))
  let module = {
    use source <- result.try(without_markup(source, previous))
    use output <- result.try(
      compiler.compile(source:, path:, module_name:)
      |> result.replace_error(Nil),
    )
    format(output.module)
  }
  let sorted = fn(module) {
    public_part(module, views) |> list.sort(string.compare)
  }
  result.map(module, sorted) == Ok(sorted(previous))
}

/// The component file with its script, and with empty views. The result is an
/// error if the script has no end.
fn without_markup(source: String, previous: String) -> Result(String, Nil) {
  let source = string.replace(source, "\r\n", "\n")
  let script = sfc.only_block(source, "script") |> option.from_result
  use <- bool.guard(
    script == None && string.contains(source, "<script"),
    Error(Nil),
  )
  let script = case script {
    None -> ""
    Some(block) -> {
      let attributes =
        list.map(block.attributes, fn(attribute) {
          let quote = case string.contains(attribute.1, "\"") {
            True -> "'"
            False -> "\""
          }
          " " <> attribute.0 <> "=" <> quote <> attribute.1 <> quote
        })
      "<script"
      <> string.concat(attributes)
      <> ">"
      <> block.content
      <> "</script>"
    }
  }
  let views =
    list.map(sfc.views(source), fn(view) {
      "\n{#view " <> view.0 <> "(" <> view.1 <> ")}{/view}"
    })
  // A file with only small views has no main view.
  let markup = case string.contains(previous, "\npub fn view(") {
    True -> "\n<p></p>"
    False -> ""
  }
  Ok(script <> markup <> string.concat(views))
}

/// The public types, constants, and functions of a formatted module. If the
/// script gives the result type of a function, its body is not a part of this.
fn public_part(module: String, views: List(String)) -> List(String) {
  use statement <- list.filter_map(statements(module))
  case statement {
    "pub fn " <> function -> {
      let #(name, _) =
        string.split_once(function, "(") |> result.unwrap(#(function, ""))
      let #(header, _) =
        string.split_once(statement, " {\n") |> result.unwrap(#(statement, ""))
      let has_type = string.contains(header, ") -> ")
      case list.contains(views, name) {
        True -> Ok(name <> string.concat(labels(header)))
        False if has_type -> Ok(header)
        False -> Ok(statement)
      }
    }
    "pub " <> _ -> Ok(string.trim_end(statement))
    _ -> Error(Nil)
  }
}

/// The label and the type of each argument of a view. The name in the function
/// is not public, and it can depend on the markup.
fn labels(header: String) -> List(String) {
  let arguments =
    string.split_once(header, "(")
    |> result.map(fn(parts) { string.drop_end(string.trim_end(parts.1), 1) })
    |> result.unwrap("")
  use argument <- list.filter_map(text.split_top_level(arguments, ","))
  // The formatter puts a comma after the last argument.
  use <- bool.guard(string.trim(argument) == "", Error(Nil))
  let #(names, type_) =
    string.split_once(argument, ":") |> result.unwrap(#(argument, ""))
  let #(label, _) =
    string.split_once(string.trim(names), " ") |> result.unwrap(#(names, ""))
  // The formatter breaks a long type into lines.
  [label, type_]
  |> string.join(":")
  |> string.replace("\n", "")
  |> string.replace(" ", "")
  |> string.replace(",)", ")")
  |> Ok
}

/// Divides a formatted module. The first line of a statement has no indent.
fn statements(module: String) -> List(String) {
  string.split(module, "\n")
  |> list.fold([], fn(found, line) {
    let is_start = case line {
      "" | " " <> _ | "}" <> _ | ")" <> _ | "]" <> _ -> False
      _ -> True
    }
    case found {
      [statement, ..rest] if !is_start -> [[line, ..statement], ..rest]
      _ -> [[line], ..found]
    }
  })
  |> list.map(fn(lines) { list.reverse(lines) |> string.join("\n") })
}

/// The modules that import one of `modules`, also through a different module.
/// `project` has the name and the code of each module.
pub fn dependents(
  of modules: List(String),
  in project: List(#(String, String)),
) -> List(String) {
  let imports =
    list.map(project, fn(module) {
      let imports = codegen.imports(module.1) |> list.map(fn(found) { found.0 })
      #(module.0, imports)
    })
  dependents_loop(modules, imports, [])
}

fn dependents_loop(
  modules: List(String),
  project: List(#(String, List(String))),
  found: List(String),
) -> List(String) {
  let #(next, others) =
    list.partition(project, fn(module) {
      list.any(module.1, list.contains(modules, _))
    })
  case next {
    [] -> found
    _ -> {
      let names = list.map(next, fn(module) { module.0 })
      dependents_loop(names, others, list.append(found, names))
    }
  }
}
