//// Finds the component that a tag calls, with its arguments and its text for
//// people.

import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/language_server/outline
import gleamfc/sfc

/// What the server knows about the project of a component file.
pub type Project {
  Project(
    /// The text of the component file of a module.
    source_of: fn(String) -> Result(String, Nil),
    /// The names of all modules that come from a component file.
    modules: fn() -> List(String),
    /// True if the editor can put the cursor in an inserted text.
    has_snippets: Bool,
  )
}

/// A function of a component file that a tag can call.
pub type View {
  View(
    name: String,
    args: String,
    /// The comment at the start of the file or before the small view.
    documentation: String,
  )
}

/// The views of a component file. A component with local state has the function
/// `element`.
pub fn views(source: String) -> List(View) {
  let script = sfc.only_block(source, "script")
  let attribute = fn(name) {
    result.try(script, fn(block) { list.key_find(block.attributes, name) })
  }
  let documentation = first_comment(source)
  let main = case attribute("component"), attribute("args") {
    Ok(_), _ -> [View("element", "", documentation)]
    _, Ok(args) -> [View("view", args, documentation)]
    _, Error(Nil) -> []
  }
  let small = small_views(source)
  case main, small {
    // A file with only markup has a view with no arguments.
    [], [] -> {
      let has_markup =
        list.any(outline.symbols(source), fn(symbol) { symbol.name == "view" })
      case has_markup {
        True -> [View("view", "", documentation)]
        False -> []
      }
    }
    _, _ -> list.append(main, small)
  }
}

/// The `{#view}` blocks of a component file.
pub fn small_views(source: String) -> List(View) {
  use #(name, args) <- list.map(sfc.views(source))
  let before =
    string.split_once(source, "{#view " <> name <> "(")
    |> result.map(fn(parts) { string.trim_end(parts.0) })
    |> result.unwrap("")
  let documentation = case string.ends_with(before, "-->") {
    True ->
      string.split(before, "<!--")
      |> list.last
      |> result.map(string.drop_end(_, 3))
      |> result.map(paragraph)
      |> result.unwrap("")
    False -> ""
  }
  View(name:, args:, documentation:)
}

fn first_comment(source: String) -> String {
  case string.trim_start(source) {
    "<!--" <> rest ->
      string.split_once(rest, "-->")
      |> result.map(fn(parts) { paragraph(parts.0) })
      |> result.unwrap("")
    _ -> ""
  }
}

/// The text of a comment without the white space at the start of its lines.
fn paragraph(text: String) -> String {
  string.trim(text)
  |> string.split("\n")
  |> list.map(string.trim)
  |> string.join("\n")
}

/// The module and the view that a tag calls. A small view of the same file has
/// an empty module.
pub fn find(
  tag: String,
  source: String,
  script: String,
  project: Project,
) -> Result(#(String, View), Nil) {
  use #(alias, name) <- result.try(string.split_once(tag, "."))
  use #(module, views) <- result.try(case alias {
    "" -> Ok(#("", small_views(source)))
    _ -> {
      use module <- result.try(module(alias, script))
      use source <- result.map(project.source_of(module))
      #(module, views(source))
    }
  })
  use view <- result.map(list.find(views, fn(view) { view.name == name }))
  #(module, view)
}

fn module(alias: String, script: String) -> Result(String, Nil) {
  codegen.imports(script)
  |> list.find(fn(pair) { pair.1 == alias })
  |> result.map(fn(pair) { pair.0 })
}

/// The parameters of the view that a tag calls.
pub fn parameters(
  tag: String,
  source: String,
  script: String,
  project: Project,
) -> List(codegen.Parameter) {
  find(tag, source, script, project)
  |> result.map(fn(found) { codegen.parse_parameters({ found.1 }.args) })
  |> result.unwrap([])
}

/// The type and the default of a parameter.
pub fn signature(parameter: codegen.Parameter) -> String {
  let default = case parameter.default {
    Some(default) -> " = " <> default
    None -> ""
  }
  string.trim(option.unwrap(parameter.annotation, "") <> default)
}

/// The names of the attributes and of the events that a component with local
/// state has. Its script has them in calls of the Lustre functions.
pub fn state_names(
  tag: String,
  script: String,
  project: Project,
) -> #(List(String), List(String)) {
  use <- bool.guard(!string.ends_with(tag, ".element"), #([], []))
  let block = {
    use module <- result.try(module(string.drop_end(tag, 8), script))
    use source <- result.try(project.source_of(module))
    sfc.only_block(source, "script")
  }
  case block {
    Error(Nil) -> #([], [])
    Ok(block) -> #(
      first_strings(block.content, "on_attribute_change"),
      first_strings(block.content, "emit"),
    )
  }
}

/// The string at the start of the arguments in each call of a function.
fn first_strings(code: String, function: String) -> List(String) {
  string.split(code, function <> "(")
  |> list.drop(1)
  |> list.filter_map(fn(text) {
    case string.trim_start(text) {
      "\"" <> text ->
        string.split_once(text, "\"") |> result.map(fn(pair) { pair.0 })
      _ -> Error(Nil)
    }
  })
  |> list.unique
}
