//// The compiler pipeline for one component file. It has no side effects:
//// it takes the text of a `.gleamfc` file and returns the text of the
//// generated module and the CSS.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/css
import gleamfc/diagnostic.{type Diagnostic, Diagnostic}
import gleamfc/sfc.{type Block}
import gleamfc/template.{type Node}
import gleamfc/text
import gleamfc/unused

pub type Output {
  /// `module` is the Gleam source of the generated module. `css` is the
  /// style of the component after scoping, if the file has a style block.
  /// `view` and `script` let `gleamfc/sourcemap` map errors back to the file:
  /// `script` is the script content and the line where it starts.
  Output(
    module: String,
    css: Option(String),
    view: Option(codegen.View),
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
  let view = view(component.script, component.markup)
  use Nil <- result.try(check_defaults(component.script, view))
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
  use stateful <- result.try(stateful(component.script, view, style_css))
  let module =
    codegen.module(
      source_path: path,
      script:,
      view:,
      scope_class:,
      stateful:,
      optional: optional_arguments(source, script, components),
    )
  let script_position =
    option.map(component.script, fn(block) { #(block.content, block.line) })
  let warnings = case style, scope_class {
    Some(block), Some(_) ->
      unused.selectors(
        block.content,
        block.line,
        block.column,
        component.markup,
      )
    _, _ -> []
  }
  Ok(Output(module:, css: style_css, view:, script: script_position, warnings:))
}

/// Finds the component calls in the markup and reads the component file of
/// each of them. The result has the arguments that each call can omit.
fn optional_arguments(
  source: String,
  script: String,
  components: fn(String) -> Result(String, Nil),
) -> List(#(String, List(String))) {
  use #(module, alias) <- list.filter_map(codegen.imports(script))
  let function = alias <> ".view"
  use <- bool.guard(!string.contains(source, "<" <> function), Error(Nil))
  use text <- result.try(components(module))
  use args <- result.map(sfc.arguments(text))
  #(function, codegen.optional_labels(args))
}

/// Makes sure that each default can become a function.
fn check_defaults(
  script: Option(Block),
  view: Option(codegen.View),
) -> Result(Nil, Diagnostic) {
  case script, view {
    Some(block), Some(view) -> {
      let error = fn(message) {
        Error(Diagnostic(message, block.line, block.column))
      }
      let parameters = codegen.parse_parameters(view.args)
      use Nil <- result.try(
        list.try_each(parameters, fn(parameter) {
          case parameter.default, parameter.label {
            Some(""), _ ->
              error(
                "The argument "
                <> parameter.names
                <> " has no value after =. Write a Gleam expression.",
              )
            Some(_), Error(Nil) ->
              error(
                "The argument "
                <> parameter.names
                <> " has a default, so it needs a name that does not start with _.",
              )
            _, _ -> Ok(Nil)
          }
        }),
      )
      codegen.optional_labels(view.args)
      |> list.map(codegen.default_function)
      |> check_reserved(block, _)
    }
    _, _ -> Ok(Nil)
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
        "The script language must be gleam, not " <> other <> ".",
        block.line,
        block.column,
      ))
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
  let trimmed = string.trim_start(line)
  list.any(["pub fn ", "fn ", "pub const ", "const "], fn(prefix) {
    let start = prefix <> name
    string.starts_with(trimmed, start <> "(")
    || string.starts_with(trimmed, start <> " ")
    || string.starts_with(trimmed, start <> ":")
  })
}

/// Reads the `component` attribute of the script. For a component with
/// local state, the script must define `init` and `update`, and the view
/// must have exactly one parameter: the model.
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
        _, _, count if count != 1 ->
          error(
            "A component view needs exactly one parameter, the model, for example args=\"model: Model\".",
          )
        _, _, _ ->
          Ok(
            Some(codegen.Stateful(
              tag:,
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
  let chars = string.to_graphemes(name)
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
    _, _ -> Some(codegen.View(args: result.unwrap(args, ""), nodes: markup))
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
        Ok(#(unknown, _)) ->
          Error(Diagnostic(
            "The <"
              <> name
              <> "> block has an unknown attribute: "
              <> unknown
              <> ".",
            block.line,
            block.column,
          ))
      }
  }
}
