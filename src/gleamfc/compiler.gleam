//// The compiler pipeline for one component file. It has no side effects:
//// it takes the text of a `.gleamfc` file and returns the text of the
//// generated module and the CSS.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/css
import gleamfc/diagnostic.{type Diagnostic, Diagnostic}
import gleamfc/misplaced_title
import gleamfc/misspelled
import gleamfc/other_syntax
import gleamfc/sfc.{type Block}
import gleamfc/sourcemap
import gleamfc/template.{type Node}
import gleamfc/text
import gleamfc/unused

pub type Output {
  /// `module` is the Gleam source of the generated module. `css` is the
  /// style of the component after scoping, if the file has a style block.
  /// `views` and `script` let `gleamfc/sourcemap` map errors back to the file:
  /// `script` is the script content and the line where it starts.
  Output(
    module: String,
    css: Option(String),
    views: List(codegen.View),
    script: Option(#(String, Int)),
    /// Problems that do not stop the compiler.
    warnings: List(Diagnostic),
  )
}

/// Compiles one component file with no knowledge of the other files.
pub fn compile(
  source source: String,
  path path: String,
  module_name module_name: String,
) -> Result(Output, Diagnostic) {
  compile_in_project(source:, path:, module_name:, components: fn(_) {
    Error(Nil)
  })
}

/// Compiles one component file.
///
/// - `source` is the text of the file.
/// - `path` is the path of the file, for the header of the module.
/// - `module_name` is the Gleam module name, for example `ui/button`.
/// - `components` gives the text of the component file of a module. The
///   compiler reads there which arguments a component call can omit.
pub fn compile_in_project(
  source source: String,
  path path: String,
  module_name module_name: String,
  components components: fn(String) -> Result(String, Nil),
) -> Result(Output, Diagnostic) {
  use component <- result.try(sfc.parse(source))
  use script <- result.try(script(component.script))
  let #(blocks, markup) = list.partition(component.markup, template.is_view)
  let view = view(component.script, markup)
  let views =
    list.append(option.values([view]), list.filter_map(blocks, block_view))
  use Nil <- result.try(check_views(component.script, views))
  use style <- result.try(
    check_attributes(component.style, "style", ["global"]),
  )
  let scope_class = case style {
    Some(block) if block.content != "" ->
      case list.key_find(block.attributes, "global") {
        Ok(_) -> None
        Error(Nil) -> Some(scope_class(module_name))
      }
    _ -> None
  }
  let style_css =
    case style, scope_class {
      None, _ -> None
      Some(block), None -> Some(css.unscoped(block.content))
      Some(block), Some(class) -> Some(css.scope(block.content, class))
    }
    |> option.then(non_empty)
  // If the style has only rules for `:host` or global rules, then no rule
  // needs the scope class, and the elements do not get it.
  let used_class =
    option.then(scope_class, fn(class) {
      case string.contains(option.unwrap(style_css, ""), "." <> class) {
        True -> Some(class)
        False -> None
      }
    })
  use stateful <- result.try(stateful(component.script, view, style_css))
  let module =
    codegen.module(
      source_path: path,
      script:,
      views:,
      scope_class: used_class,
      stateful:,
      optional: optional_arguments(source, script, components),
    )
  let script_position =
    option.map(component.script, fn(block) { #(block.content, block.line) })
  let warnings = case style, scope_class {
    // A misspelled class is often the cause of a rule with no element.
    Some(block), Some(_) ->
      list.append(
        misspelled.classes(source, block.content, component.markup),
        unused.styles(block.content, block.line, block.column, component.markup),
      )
    _, _ -> []
  }
  let modules =
    list.map(codegen.imports(script), fn(module) { module.1 })
    |> list.filter(fn(name) { string.contains(source, "<" <> name) })
  let calls = case modules {
    [] -> []
    _ -> other_syntax.components(sourcemap.blank_blocks(source), modules)
  }
  let warnings =
    list.flatten([
      component.warnings,
      calls,
      warnings,
      misplaced_title.titles(source, component.markup),
    ])
  Ok(Output(module:, css: style_css, views:, script: script_position, warnings:))
}

/// Finds all errors of a component file. `first` is the error that `compile`
/// gives for the same text. The result is in the order of the file.
pub fn errors(
  source source: String,
  first first: Diagnostic,
) -> List(Diagnostic) {
  messages(source:, first:).0
}

/// The same as `errors`, with the warnings of the parser. The other warnings
/// need a file with no error.
pub fn messages(
  source source: String,
  first first: Diagnostic,
) -> #(List(Diagnostic), List(Diagnostic)) {
  let #(syntax, component) = sfc.errors(source, first)
  let #(blocks, markup) = list.partition(component.markup, template.is_view)
  let view = view(component.script, markup)
  let views =
    list.append(option.values([view]), list.filter_map(blocks, block_view))
  let errors =
    [
      failed(script(component.script)),
      failed(check_views(component.script, views)),
      failed(check_attributes(component.style, "style", ["global"])),
      failed(stateful(component.script, view, None)),
    ]
    |> list.flatten
    |> list.append(syntax, _)
    |> list.unique
    |> list.sort(fn(a, b) {
      int.compare(a.line, b.line)
      |> order.break_tie(int.compare(a.column, b.column))
    })
  #(errors, component.warnings)
}

fn failed(check: Result(a, Diagnostic)) -> List(Diagnostic) {
  case check {
    Ok(_) -> []
    Error(error) -> [error]
  }
}

/// The function of a `{#view}` block. A block with a wrong header has no name.
fn block_view(node: Node) -> Result(codegen.View, Nil) {
  case node {
    template.Define(name:, args:, body:, start:, end:) if name != "" ->
      Ok(codegen.View(name:, args:, nodes: body, place: Some(#(start, end))))
    _ -> Error(Nil)
  }
}

/// Finds the component calls in the markup and reads the component file of
/// each of them. The result has the arguments that each call can omit.
pub fn optional_arguments(
  source: String,
  script: String,
  components: fn(String) -> Result(String, Nil),
) -> List(#(String, List(String))) {
  use #(module, alias) <- list.flat_map(codegen.imports(script))
  let function = fn(name) { alias <> "." <> name }
  use <- bool.guard(!string.contains(source, "<" <> function("")), [])
  let text = components(module) |> result.unwrap("")
  let main = sfc.arguments(text) |> result.map(fn(args) { [#("view", args)] })
  use #(name, args) <- list.map(list.append(
    result.unwrap(main, []),
    sfc.views(text),
  ))
  #(function(name), codegen.optional_labels(args))
}

/// Makes sure that each view and each default can become a function with its
/// own name.
fn check_views(
  script: Option(Block),
  views: List(codegen.View),
) -> Result(Nil, Diagnostic) {
  let is_component = case script {
    Some(block) -> list.key_find(block.attributes, "component") != Error(Nil)
    None -> False
  }
  let used = case is_component {
    True -> component_names
    False -> []
  }
  use names <- result.try(
    list.try_fold(views, used, fn(used, view) {
      let diagnostic = fn(message) {
        let #(line, column) = case view.place, script {
          Some(#(start, _)), _ -> start
          None, Some(block) -> #(block.line, block.column)
          None, None -> #(1, 1)
        }
        Diagnostic(message, line, column)
      }
      let parameters = codegen.parse_parameters(view.args)
      use Nil <- result.try(case list.find_map(parameters, parameter_error) {
        Ok(message) -> Error(diagnostic(message))
        Error(Nil) -> Ok(Nil)
      })
      let names = [
        view.name,
        ..list.map(codegen.optional_labels(view.args), codegen.default_function(
          view.name,
          _,
        ))
      ]
      case list.find(names, list.contains(used, _)) {
        Ok(name) ->
          Error(diagnostic(
            "This file has the name "
            <> name
            <> " two times. Give this {#view} a different name.",
          ))
        Error(Nil) -> Ok(list.append(names, used))
      }
    }),
  )
  case script {
    Some(block) ->
      check_reserved(
        block,
        list.filter(names, fn(name) { !list.contains(used, name) }),
      )
    None -> Ok(Nil)
  }
}

fn parameter_error(parameter: codegen.Parameter) -> Result(String, Nil) {
  let name = result.unwrap(parameter.label, parameter.names)
  case parameter.default, parameter.label {
    Some(""), _ ->
      Ok(
        "The argument "
        <> name
        <> " has no value after =. Write a Gleam expression.",
      )
    Some(_), Error(Nil) ->
      Ok(
        "The argument "
        <> parameter.names
        <> " has a default, so it needs a name that does not start with _.",
      )
    _, _ -> Error(Nil)
  }
}

/// The scope class of a module, for example `gleamfc-ui-button`.
pub fn scope_class(module_name: String) -> String {
  "gleamfc-" <> string.replace(module_name, "/", "-")
}

fn non_empty(text: String) -> Option(String) {
  case string.trim(text) {
    "" -> None
    _ -> Some(text)
  }
}

fn script(block: Option(Block)) -> Result(String, Diagnostic) {
  use block <- result.try(
    check_attributes(block, "script", ["lang", "args", "component"]),
  )
  case block {
    None -> Ok("")
    Some(block) -> {
      use Nil <- result.try(check_lang(block))
      use Nil <- result.try(check_code(block))
      let reserved = case list.key_find(block.attributes, "component") {
        Ok(_) -> ["view", ..component_names]
        Error(Nil) -> ["view"]
      }
      use Nil <- result.try(check_reserved(block, reserved))
      Ok(block.content)
    }
  }
}

fn check_lang(block: Block) -> Result(Nil, Diagnostic) {
  case list.key_find(block.attributes, "lang") {
    Error(Nil) | Ok("gleam") -> Ok(Nil)
    Ok(other) ->
      Error(Diagnostic(
        other_syntax.block_attribute("script", "lang", other),
        block.tag.0,
        block.tag.1,
      ))
  }
}

fn check_code(block: Block) -> Result(Nil, Diagnostic) {
  case other_syntax.script(block.content) {
    Error(Nil) -> Ok(Nil)
    Ok(#(message, 0)) -> Error(Diagnostic(message, block.line, block.column))
    Ok(#(message, lines)) -> Error(Diagnostic(message, block.line + lines, 1))
  }
}

/// The public names that gleamfc adds for a component with local state.
const component_names = ["tag_name", "component", "register", "element"]

/// Makes sure that the script does not define a name that gleamfc generates.
fn check_reserved(
  block: Block,
  names: List(String),
) -> Result(Nil, Diagnostic) {
  let found =
    block.content
    |> string.split("\n")
    |> list.index_map(fn(line, index) { #(line, index) })
    |> list.find_map(fn(pair) {
      // Most lines are not a definition.
      let is_definition =
        string.contains(pair.0, "fn ") || string.contains(pair.0, "const ")
      use <- bool.guard(!is_definition, Error(Nil))
      list.find(names, defines(pair.0, _))
      |> result.map(fn(name) { #(name, pair.0, pair.1) })
    })
  case found {
    Error(Nil) -> Ok(Nil)
    Ok(#(name, line, index)) -> {
      let indent = string.length(line) - string.length(string.trim_start(line))
      let column = case index {
        0 -> block.column + indent
        _ -> 1 + indent
      }
      Error(Diagnostic(
        "The script must not define "
          <> name
          <> ". gleamfc generates it for this file.",
        block.line + index,
        column,
      ))
    }
  }
}

/// True if a line of the script starts a function or a constant `name`.
fn defines(line: String, name: String) -> Bool {
  case string.trim_start(line) {
    "pub fn " <> rest
    | "fn " <> rest
    | "pub const " <> rest
    | "const " <> rest ->
      string.starts_with(rest, name <> "(")
      || string.starts_with(rest, name <> " ")
      || string.starts_with(rest, name <> ":")
    _ -> False
  }
}

/// Reads the `component` attribute of the script. For a component with
/// local state, the script must define `init` and `update`, and the view
/// can have only one parameter: the model.
fn stateful(
  script: Option(Block),
  view: Option(codegen.View),
  css: Option(String),
) -> Result(Option(codegen.Stateful), Diagnostic) {
  let tag = case script {
    Some(block) -> list.key_find(block.attributes, "component")
    None -> Error(Nil)
  }
  case script, tag {
    Some(block), Ok(tag) -> {
      let error = fn(message) {
        Error(Diagnostic(message, block.line, block.column))
      }
      let lines = string.split(block.content, "\n")
      let has = fn(name) { list.any(lines, defines(_, name)) }
      let parameters = case view {
        Some(view) ->
          text.split_top_level(view.args, ",")
          |> list.filter(fn(part) { string.trim(part) != "" })
          |> list.length
        None -> 0
      }
      case
        is_custom_element_name(tag),
        has("init") && has("update"),
        parameters
      {
        False, _, _ ->
          error(
            "The component name must be lowercase, start with a letter, and contain a hyphen, for example my-counter.",
          )
        _, False, _ ->
          error(
            "A component needs the functions init and update in the script.",
          )
        _, _, count if count > 1 ->
          error(
            "A component view can have only one parameter, the model, for example args=\"model: Model\".",
          )
        _, _, _ ->
          Ok(
            Some(codegen.Stateful(
              tag:,
              has_model: parameters == 1,
              has_options: has("options"),
              css: option.unwrap(css, ""),
            )),
          )
      }
    }
    _, _ -> Ok(None)
  }
}

fn is_custom_element_name(name: String) -> Bool {
  let chars = text.graphemes(name)
  let allowed = "abcdefghijklmnopqrstuvwxyz0123456789-._"
  case chars {
    [first, ..] ->
      string.contains("abcdefghijklmnopqrstuvwxyz", first)
      && string.contains(name, "-")
      && list.all(chars, fn(c) { string.contains(allowed, c) })
    [] -> False
  }
}

/// The view function exists if the file has markup or if the script has an
/// `args` attribute.
fn view(script: Option(Block), markup: List(Node)) -> Option(codegen.View) {
  let args = case script {
    Some(block) -> list.key_find(block.attributes, "args")
    None -> Error(Nil)
  }
  case args, markup {
    Error(Nil), [] -> None
    _, _ -> Some(codegen.main_view(result.unwrap(args, ""), markup))
  }
}

fn check_attributes(
  block: Option(Block),
  name: String,
  allowed: List(String),
) -> Result(Option(Block), Diagnostic) {
  case block {
    None -> Ok(None)
    Some(block) ->
      case
        list.find(block.attributes, fn(pair) { !list.contains(allowed, pair.0) })
      {
        Error(Nil) -> Ok(Some(block))
        Ok(#(unknown, value)) ->
          Error(Diagnostic(
            other_syntax.block_attribute(name, unknown, value),
            block.tag.0,
            block.tag.1,
          ))
      }
  }
}
