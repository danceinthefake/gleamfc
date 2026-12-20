//// The compiler pipeline for one component file. It has no side effects:
//// it takes the text of a `.gleamfc` file and returns the text of the
//// generated module and the CSS.

import gfc/codegen
import gfc/css
import gfc/diagnostic.{type Diagnostic, Diagnostic}
import gfc/sfc.{type Block}
import gfc/template
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Output {
  /// `module` is the Gleam source of the generated module. `css` is the
  /// style of the component after scoping, if the file has a style block.
  Output(module: String, css: Option(String))
}

/// Compiles one component file.
///
/// - `source` is the text of the file.
/// - `path` is the path of the file, for the header of the module.
/// - `module_name` is the Gleam module name, for example `ui/button`.
pub fn compile(
  source source: String,
  path path: String,
  module_name module_name: String,
) -> Result(Output, Diagnostic) {
  use component <- result.try(sfc.parse(source))
  use script <- result.try(script(component.script))
  use view <- result.try(view(component.template))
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
  let module = codegen.module(source_path: path, script:, view:, scope_class:)
  let style_css = case style, scope_class {
    None, _ -> None
    Some(block), None -> Some(css.unscoped(block.content))
    Some(block), Some(class) -> Some(css.scope(block.content, class))
  }
  Ok(Output(module:, css: option.then(style_css, non_empty)))
}

/// The scope class of a module, for example `gfc-ui-button`.
pub fn scope_class(module_name: String) -> String {
  "gfc-" <> string.replace(module_name, "/", "-")
}

fn non_empty(text: String) -> Option(String) {
  case string.trim(text) {
    "" -> None
    _ -> Some(text)
  }
}

fn script(block: Option(Block)) -> Result(String, Diagnostic) {
  use block <- result.try(check_attributes(block, "script", ["lang"]))
  case block {
    None -> Ok("")
    Some(block) -> {
      use Nil <- result.try(check_lang(block))
      use Nil <- result.try(check_no_view(block))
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

fn check_no_view(block: Block) -> Result(Nil, Diagnostic) {
  let found =
    block.content
    |> string.split("\n")
    |> list.index_map(fn(line, index) { #(line, index) })
    |> list.find(fn(pair) {
      let trimmed = string.trim_start(pair.0)
      string.starts_with(trimmed, "pub fn view(")
      || string.starts_with(trimmed, "fn view(")
    })
    |> result.map(fn(pair) {
      let indent =
        string.length(pair.0) - string.length(string.trim_start(pair.0))
      let column = case pair.1 {
        0 -> block.column + indent
        _ -> 1 + indent
      }
      Diagnostic(
        "The script must not define a function named view. gfc makes it from the template.",
        block.line + pair.1,
        column,
      )
    })
  case found {
    Ok(diagnostic) -> Error(diagnostic)
    Error(Nil) -> Ok(Nil)
  }
}

fn view(block: Option(Block)) -> Result(Option(codegen.View), Diagnostic) {
  use block <- result.try(check_attributes(block, "template", ["args"]))
  case block {
    None -> Ok(None)
    Some(block) -> {
      use nodes <- result.try(template.parse(
        block.content,
        block.line,
        block.column,
      ))
      let args = list.key_find(block.attributes, "args") |> result.unwrap("")
      Ok(Some(codegen.View(args:, nodes:)))
    }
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
