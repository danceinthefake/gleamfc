//// gfc (Gleam file components) is a community tool for Gleam. This module
//// is the command line interface. Run it with `gleam run -m gfc -- build`.

import argv
import filepath
import gfc/codegen
import gfc/compiler
import gfc/diagnostic
import gleam/io
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import simplifile

const usage =
  "gfc: Gleam file components, a community tool for Gleam.

Usage:
  gleam run -m gfc -- build [root] [--css=PATH]
  gleam run -m gfc -- check [root] [--css=PATH]
  gleam run -m gfc -- help

Commands:
  build   Compile each .gleamfc file in root/src into a .gleam module.
          Write the CSS of all components to one file.
  check   Compile in memory. Exit with code 1 if a generated file is
          missing or not current. Write no files.

Options:
  root          The project directory. The default is the current directory.
  --css=PATH    The CSS file, relative to root. The default is
                priv/static/gfc.css."

const default_css = "priv/static/gfc.css"

pub fn main() -> Nil {
  case parse_arguments(argv.load().arguments) {
    Ok(Run(mode:, root:, css:)) -> {
      let succeeded = run(mode, root, css)
      case succeeded {
        True -> Nil
        False -> exit(1)
      }
    }
    Ok(Help) -> io.println(usage)
    Error(message) -> {
      io.println_error("error: " <> message <> "\n\n" <> usage)
      exit(1)
    }
  }
}

// ARGUMENTS -------------------------------------------------------------------

type Mode {
  Build
  Check
}

type Command {
  Run(mode: Mode, root: String, css: String)
  Help
}

fn parse_arguments(arguments: List(String)) -> Result(Command, String) {
  let #(options, positional) =
    list.partition(arguments, string.starts_with(_, "--"))
  use css <- result.try(css_option(options))
  case positional {
    [] | ["help"] -> Ok(Help)
    ["build"] -> Ok(Run(Build, ".", css))
    ["build", root] -> Ok(Run(Build, root, css))
    ["check"] -> Ok(Run(Check, ".", css))
    ["check", root] -> Ok(Run(Check, root, css))
    [command, ..] -> Error("Unknown command or extra argument: " <> command)
  }
}

fn css_option(options: List(String)) -> Result(String, String) {
  case options {
    [] -> Ok(default_css)
    ["--css=" <> path] if path != "" -> Ok(path)
    [option, ..] -> Error("Unknown option: " <> option)
  }
}

// BUILD -----------------------------------------------------------------------

/// The result for one component file.
type Compiled {
  Compiled(source: String, target: String, module: String, css: String)
}

fn run(mode: Mode, root: String, css_path: String) -> Bool {
  let source_dir = case root {
    "." -> "src"
    _ -> filepath.join(root, "src")
  }
  case component_files(source_dir) {
    Error(message) -> {
      io.println_error("error: " <> message)
      False
    }
    Ok([]) -> {
      io.println("gfc: no .gleamfc files in " <> source_dir)
      True
    }
    Ok(files) -> {
      let scratch = scratch_dir(root)
      let results = list.map(files, compile_file(source_dir, scratch, _))
      let compiled = list.filter_map(results, fn(result) { result })
      let failed = list.length(compiled) < list.length(results)
      let modules_ok = list.all(compiled, emit_module(mode, _))
      let css_ok = emit_css(mode, root, css_path, compiled)
      !failed && modules_ok && css_ok
    }
  }
}

fn component_files(source_dir: String) -> Result(List(String), String) {
  simplifile.get_files(source_dir)
  |> result.map_error(fn(error) {
    "Cannot read " <> source_dir <> ": " <> simplifile.describe_error(error)
  })
  |> result.map(fn(files) {
    files
    |> list.filter(string.ends_with(_, ".gleamfc"))
    |> list.sort(string.compare)
  })
}

fn compile_file(
  source_dir: String,
  scratch: String,
  file: String,
) -> Result(Compiled, Nil) {
  let relative = relative_to(file, source_dir)
  let module_name = string.drop_end(relative, string.length(".gleamfc"))
  let display = "src/" <> relative
  case simplifile.read(file) {
    Error(error) -> {
      io.println_error(
        display <> ": error: " <> simplifile.describe_error(error),
      )
      Error(Nil)
    }
    Ok(source) ->
      case compiler.compile(source:, path: display, module_name:) {
        Error(diagnostic) -> {
          io.println_error(diagnostic.to_string(diagnostic, display, source))
          Error(Nil)
        }
        Ok(output) -> {
          let module =
            format(output.module, scratch) |> result.unwrap(output.module)
          let css = case output.css {
            Some(css) -> "/* " <> display <> " */\n" <> css <> "\n"
            None -> ""
          }
          let target = filepath.join(source_dir, module_name <> ".gleam")
          Ok(Compiled(source: display, target:, module:, css:))
        }
      }
  }
}

fn relative_to(file: String, dir: String) -> String {
  case string.starts_with(file, dir <> "/") {
    True -> string.drop_start(file, string.length(dir) + 1)
    False -> file
  }
}

fn emit_module(mode: Mode, compiled: Compiled) -> Bool {
  let existing = simplifile.read(compiled.target)
  let generated_by_gfc = case existing {
    Ok(content) -> string.starts_with(content, codegen.header_prefix)
    Error(_) -> True
  }
  case generated_by_gfc, mode, existing {
    False, _, _ -> {
      io.println_error(
        compiled.target
        <> ": error: This file was not generated by gfc. gfc does not overwrite it. Move or delete it, then run gfc again.",
      )
      False
    }
    True, Check, Ok(content) if content == compiled.module -> True
    True, Check, _ -> {
      io.println_error(compiled.target <> ": not current. Run gfc build.")
      False
    }
    True, Build, Ok(content) if content == compiled.module -> True
    True, Build, _ -> write(compiled.target, compiled.module, compiled.source)
  }
}

fn emit_css(
  mode: Mode,
  root: String,
  css_path: String,
  compiled: List(Compiled),
) -> Bool {
  let css = compiled |> list.map(fn(c) { c.css }) |> string.concat
  let target = case root {
    "." -> css_path
    _ -> filepath.join(root, css_path)
  }
  let existing = simplifile.read(target)
  case css, mode, existing {
    "", _, _ -> True
    _, _, Ok(content) if content == css -> True
    _, Check, _ -> {
      io.println_error(target <> ": not current. Run gfc build.")
      False
    }
    _, Build, _ -> {
      let _ = simplifile.create_directory_all(filepath.directory_name(target))
      write(target, css, "styles")
    }
  }
}

fn write(target: String, content: String, label: String) -> Bool {
  case simplifile.write(target, content) {
    Ok(Nil) -> {
      io.println("  Compiled " <> label <> " -> " <> target)
      True
    }
    Error(error) -> {
      io.println_error(
        target <> ": error: " <> simplifile.describe_error(error),
      )
      False
    }
  }
}

// FORMAT ----------------------------------------------------------------------

/// The directory for the scratch file of the formatter.
fn scratch_dir(root: String) -> String {
  case root {
    "." -> "build/gfc"
    _ -> filepath.join(root, "build/gfc")
  }
}

/// Formats Gleam source with `gleam format`. The source goes through a
/// scratch file, so the same code works on JavaScript and on Erlang. If the
/// formatter fails, the result is an error and the caller keeps the source.
fn format(source: String, scratch: String) -> Result(String, Nil) {
  let path = filepath.join(scratch, "format.gleam")
  let formatted = {
    use _ <- result.try(
      simplifile.create_directory_all(scratch) |> result.replace_error(Nil),
    )
    use _ <- result.try(
      simplifile.write(path, source) |> result.replace_error(Nil),
    )
    use _ <- result.try(
      run_command("gleam", ["format", path]) |> result.replace_error(Nil),
    )
    simplifile.read(path) |> result.replace_error(Nil)
  }
  let _ = simplifile.delete(path)
  formatted
}

// FFI -------------------------------------------------------------------------

/// Runs a program and waits for it. The result holds the output. It is an
/// error if the program is not found or exits with a code that is not 0.
@external(erlang, "gfc_ffi", "run_command")
@external(javascript, "./gfc_ffi.mjs", "run_command")
fn run_command(
  executable: String,
  arguments: List(String),
) -> Result(String, String)

@external(erlang, "gfc_ffi", "exit")
@external(javascript, "./gfc_ffi.mjs", "exit")
fn exit(code: Int) -> Nil
