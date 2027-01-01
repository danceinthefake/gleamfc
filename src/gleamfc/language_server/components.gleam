//// Finds the component that a tag calls, with its arguments and its text for
//// people.

import gleam/bool
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/compiler
import gleamfc/language_server/outline
import gleamfc/sfc
import gleamfc/text

/// What the server knows about the project of a component file.
pub type Project {
  Project(
    /// The text of a module of the project or of a dependency.
    source_of: fn(String) -> Result(Source, Nil),
    /// All modules that the component file can import.
    modules: fn() -> List(#(String, Source)),
    /// True if the editor can put the cursor in an inserted text.
    has_snippets: Bool,
  )
}

/// The text of a module.
pub type Source {
  ComponentFile(text: String)
  GleamModule(text: String)
}

/// A function that a tag can call.
pub type View {
  View(
    name: String,
    args: String,
    /// The comment at the start of the file, before the small view, or before
    /// the Gleam function.
    documentation: String,
  )
}

/// The functions of a module that a tag can call.
pub fn module_views(module: String, source: Source) -> List(View) {
  case source, module {
    ComponentFile(text), _ -> views(text)
    // Its only function without arguments is `none`, which shows nothing.
    GleamModule(_), "lustre/element" -> []
    GleamModule(text), _ -> gleam_views(text)
  }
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
  let functions =
    result.map(script, fn(block) { gleam_views(block.content) })
    |> result.unwrap([])
  let views = case main, small {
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
  list.append(views, functions)
}

/// The public functions of Gleam code that a tag can call: the result is an
/// element, and each argument has a label.
///
/// This runs for each imported module while a person types. Thus, it reads only
/// the start of each function, in the form that `gleam format` writes.
fn gleam_views(code: String) -> List(View) {
  use <- bool.guard(!string.contains(code, "Element("), [])
  let code = "\n" <> string.replace(code, "\r\n", "\n")
  let parts = string.split(code, "\npub fn ")
  use #(before, function) <- list.filter_map(list.window_by_2(parts))
  let header = first_part(first_part(function, "{\n"), "\n\n")
  use <- bool.guard(!string.contains(header, "Element("), Error(Nil))
  use #(name, rest) <- result.try(string.split_once(header, "("))
  use #(args, returned) <- result.try(result(without_comments(rest)))
  let is_element =
    string.starts_with(returned, "Element(")
    || string.contains(first_part(returned, "("), ".Element")
  use <- bool.guard(!is_element, Error(Nil))
  use args <- result.map(
    text.split_top_level(args, ",")
    |> list.filter(fn(arg) { string.trim(arg) != "" })
    |> list.try_map(labeled),
  )
  View(name:, args: string.join(args, ", "), documentation: last_doc(before))
}

/// Splits the text after the name of a function and its `(` into the arguments
/// and the type of the result. An argument can also have a `) ->` in its type.
fn result(rest: String) -> Result(#(String, String), Nil) {
  case list.reverse(string.split(rest, ") ->")) {
    [returned, first, ..more] -> {
      let count = fn(sign) { list.length(string.split(returned, sign)) }
      // With no type for the result, the last `) ->` is in an argument.
      use <- bool.guard(count("(") != count(")"), Error(Nil))
      let args = string.join(list.reverse([first, ..more]), ") ->")
      Ok(#(args, string.trim(returned)))
    }
    _ -> Error(Nil)
  }
}

/// An argument of a Gleam function in the form that `args` has. In Gleam, an
/// argument with only one name has no label, and a tag cannot give it.
fn labeled(arg: String) -> Result(String, Nil) {
  let #(names, annotation) = case string.split_once(arg, ":") {
    Ok(#(names, annotation)) -> #(names, ": " <> string.trim(annotation))
    Error(Nil) -> #(arg, "")
  }
  use #(label, _) <- result.map(string.split_once(string.trim(names), " "))
  label <> annotation
}

fn first_part(text: String, separator: String) -> String {
  string.split_once(text, separator)
  |> result.map(fn(parts) { parts.0 })
  |> result.unwrap(text)
}

fn without_comments(code: String) -> String {
  string.split(code, "\n")
  |> list.map(string.trim)
  |> list.filter(fn(line) { !string.starts_with(line, "//") })
  |> string.join(" ")
}

/// The `///` comment at the end of the code before a function.
fn last_doc(code: String) -> String {
  string.split(code, "\n")
  |> list.reverse
  |> list.drop_while(string.starts_with(_, "@"))
  |> list.take_while(string.starts_with(_, "///"))
  |> list.reverse
  |> list.map(fn(line) {
    case text.drop_start(line, 3) {
      " " <> line | line -> line
    }
  })
  |> string.join("\n")
}

/// The `{#view}` blocks of a component file.
pub fn small_views(source: String) -> List(View) {
  use #(name, args) <- list.map(sfc.views(source))
  let documentation =
    string.split_once(source, "{#view " <> name <> "(")
    |> result.map(fn(parts) { comment_at_end(parts.0) })
    |> result.unwrap("")
  View(name:, args:, documentation:)
}

/// The comment at the end of a text. Only white space can be after it.
fn comment_at_end(text: String) -> String {
  case list.reverse(string.split(text, "-->")) {
    [after, before, ..] ->
      case string.trim_start(after), string.split(before, "<!--") {
        "", [_, _, ..] as parts ->
          list.last(parts) |> result.map(paragraph) |> result.unwrap("")
        _, _ -> ""
      }
    _ -> ""
  }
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
      #(module, module_views(module, source))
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

/// True if the markup calls a component, for example `<button.view />`.
pub fn has_call(source: String) -> Bool {
  use part <- list.any(string.split(source, "<") |> list.drop(1))
  case string.split_once(part, ".") {
    Ok(#(name, view)) -> {
      let starts_name =
        string.first(view) |> result.map(text.is_name) |> result.unwrap(False)
      starts_name && { name == "" || text.is_name(name) }
    }
    Error(Nil) -> False
  }
}

/// A component file with the same views, in which each argument is optional. In
/// a call that is not complete, an omitted argument then does not hide the
/// types of the others. The defaults are not real, so use it only for a trial.
pub fn with_optional_arguments(module: String, source: Source) -> String {
  let views = {
    use view <- list.map(module_views(module, source))
    let args =
      list.filter_map(codegen.parse_parameters(view.args), fn(parameter) {
        result.map(parameter.label, string.append(_, " = todo"))
      })
    "{#view " <> view.name <> "(" <> string.join(args, ", ") <> ")}{/view}"
  }
  string.concat(views)
}

/// True if a component call in the markup omits an argument that has no default.
/// `views` has the views of `source`.
pub fn omits_argument(
  source: String,
  views: List(codegen.View),
  source_of: fn(String) -> Result(Source, Nil),
) -> Bool {
  // This check is fast, and many files call no component.
  use <- bool.guard(!has_call(source), False)
  let script =
    sfc.only_block(source, "script")
    |> result.map(fn(block) { block.content })
    |> result.unwrap("")
  let optional = fn(components) {
    compiler.optional_arguments(source, script, components)
  }
  let all =
    optional(fn(module) {
      source_of(module) |> result.map(with_optional_arguments(module, _))
    })
  let with_default =
    optional(fn(module) {
      case source_of(module) {
        Ok(ComponentFile(text)) -> Ok(text)
        _ -> Error(Nil)
      }
    })
  let needed = {
    use #(function, labels) <- list.map(all)
    let has_default = list.key_find(with_default, function) |> result.unwrap([])
    #(
      function,
      list.filter(labels, fn(label) { !list.contains(has_default, label) }),
    )
  }
  codegen.omits_argument(views, needed)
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
    sfc.only_block(source.text, "script")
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
