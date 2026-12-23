//// gleamfc (Gleam file components) is a community tool for Gleam. This module
//// is the command line interface. Run it with `gleam run -m gleamfc -- build`.

import argv
import filepath
import gleam/bool
import gleam/io
import gleam/list
import gleam/option
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/compiler
import gleamfc/css
import gleamfc/diagnostic
import gleamfc/language_server
import gleamfc/sourcemap
import gleamfc/text
import simplifile

const usage =
  "gleamfc: Gleam file components, a community tool for Gleam.

Usage:
  gleam run -m gleamfc -- build [root] [--css=PATH]
  gleam run -m gleamfc -- check [root] [--css=PATH]
  gleam run -m gleamfc -- compile [root] [--css=PATH]
  gleam run -m gleamfc -- watch [root] [--css=PATH]
  gleam run -m gleamfc -- lsp
  gleam run -m gleamfc -- help

Commands:
  build   Compile each .gleamfc file in root/src into a .gleam module.
          Write the CSS of all components to one file.
  check   Compile in memory. Exit with code 1 if a generated file is
          missing or not current. Write no files.
  compile Do build, then run gleam build. Show each error in a generated
          module at its line and column in the .gleamfc file.
  watch   Do compile, then do it again each time a file in root/src
          changes. Press Ctrl+C to stop.
  lsp     Start the language server. An editor runs this command.

Options:
  root          The project directory. The default is the current directory.
  --css=PATH    The CSS file, relative to root. The default is
                priv/static/gleamfc.css."

const default_css = "priv/static/gleamfc.css"

pub fn main() -> Nil {
  case execute(argv.load().arguments) {
    True -> Nil
    False -> exit(1)
  }
}

/// Runs one command. The result is False if the exit code must be 1.
@internal
pub fn execute(arguments: List(String)) -> Bool {
  case parse_arguments(arguments) {
    Ok(Run(mode:, root:, css:)) -> run(mode, root, css)
    Ok(Watch(root:, css:)) -> {
      watch(root, css)
      True
    }
    Ok(LanguageServer) -> {
      language_server.serve()
      True
    }
    Ok(Help) -> {
      println(usage)
      True
    }
    Error(message) -> {
      println_error("error: " <> message <> "\n\n" <> usage)
      False
    }
  }
}

// ARGUMENTS -------------------------------------------------------------------

type Mode {
  Build
  Check
  Compile
}

type Command {
  Run(mode: Mode, root: String, css: String)
  Watch(root: String, css: String)
  LanguageServer
  Help
}

fn parse_arguments(arguments: List(String)) -> Result(Command, String) {
  let is_help = fn(argument) { argument == "--help" || argument == "-h" }
  use <- bool.guard(list.any(arguments, is_help), Ok(Help))
  let #(options, positional) =
    list.partition(arguments, string.starts_with(_, "--"))
  use css <- result.try(css_option(options))
  case positional {
    [] | ["help"] -> Ok(Help)
    ["build"] -> Ok(Run(Build, ".", css))
    ["build", root] -> Ok(Run(Build, root, css))
    ["check"] -> Ok(Run(Check, ".", css))
    ["check", root] -> Ok(Run(Check, root, css))
    ["compile"] -> Ok(Run(Compile, ".", css))
    ["compile", root] -> Ok(Run(Compile, root, css))
    ["lsp"] -> Ok(LanguageServer)
    ["watch"] -> Ok(Watch(".", css))
    ["watch", root] -> Ok(Watch(root, css))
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
  Compiled(
    source: String,
    target: String,
    /// The path of the module from the project directory.
    generated_path: String,
    module: String,
    css: String,
    /// Makes the source map. It takes time, so gleamfc calls it only if
    /// Gleam reports something in this module.
    map: fn() -> sourcemap.Module,
  )
}

fn run(mode: Mode, root: String, css_path: String) -> Bool {
  let source_dir = source_dir(root)
  case component_files(source_dir) {
    Error(message) -> {
      println_error("error: " <> message)
      False
    }
    Ok(files) -> {
      case files {
        [] -> println("gleamfc: no .gleamfc files in " <> source_dir)
        _ -> Nil
      }
      let scratch = scratch_dir(root)
      let results = list.map(files, compile_file(source_dir, scratch, _))
      let compiled = result.values(results)
      let failed = list.length(compiled) < list.length(results)
      // Handle each module, also if there is an error in one of them.
      let modules_ok =
        compiled |> list.map(emit_module(mode, _)) |> list.all(fn(ok) { ok })
      // Without the styles of a component that failed, the CSS file is not
      // complete. Keep the previous one.
      let css_ok = failed || emit_css(mode, root, css_path, compiled)
      let orphans_ok = report_orphans(mode, source_dir, files)
      let gleamfc_ok = !failed && modules_ok && css_ok && orphans_ok
      case mode {
        Compile if gleamfc_ok -> gleam_build(root, compiled)
        _ -> gleamfc_ok
      }
    }
  }
}

/// Reports each generated module that has no component file, for example
/// after a rename. gleamfc does not delete it. It is an error only for
/// `check`.
fn report_orphans(
  mode: Mode,
  source_dir: String,
  components: List(String),
) -> Bool {
  let orphans =
    simplifile.get_files(source_dir)
    |> result.unwrap([])
    |> list.filter(fn(file) {
      string.ends_with(file, ".gleam")
      && !list.contains(components, file <> "fc")
      && case simplifile.read(file) {
        Ok(content) -> string.starts_with(content, codegen.header_prefix)
        Error(_) -> False
      }
    })
    |> list.sort(string.compare)
  list.each(orphans, fn(file) {
    println_error(
      file
      <> ": warning: The component file of this generated module does not exist. Delete the module. To keep it, remove its first line.",
    )
  })
  mode != Check || orphans == []
}

fn source_dir(root: String) -> String {
  case root {
    "." -> "src"
    _ -> filepath.join(root, "src")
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
  let is_module_name =
    list.all(string.split(module_name, "/"), text.is_module_segment)
  case simplifile.read(file) {
    _ if !is_module_name -> {
      println_error(
        display
        <> ": error: The file name must be a Gleam module name: lowercase letters, digits, and _, for example my_button.gleamfc.",
      )
      Error(Nil)
    }
    Error(error) -> {
      println_error(display <> ": error: " <> simplifile.describe_error(error))
      Error(Nil)
    }
    Ok(source) ->
      case
        compiler.compile_in_project(
          source:,
          path: display,
          module_name:,
          components: fn(module) {
            simplifile.read(filepath.join(source_dir, module <> ".gleamfc"))
            |> result.replace_error(Nil)
          },
        )
      {
        Error(diagnostic) -> {
          println_error(diagnostic.to_string(diagnostic, display, source))
          Error(Nil)
        }
        Ok(output) -> {
          let module =
            format(output.module, scratch) |> result.unwrap(output.module)
          list.each(output.warnings, fn(warning) {
            println_error(diagnostic.warning_to_string(warning, display, source))
          })
          let css = option.unwrap(output.css, "")
          let target = filepath.join(source_dir, module_name <> ".gleam")
          let generated_path = "src/" <> module_name <> ".gleam"
          let map = fn() {
            sourcemap.Module(
              generated_path:,
              source_path: display,
              source:,
              map: sourcemap.new(
                generated: module,
                source:,
                script: output.script,
                view: output.view,
              ),
            )
          }
          Ok(Compiled(
            source: display,
            target:,
            generated_path:,
            module:,
            css:,
            map:,
          ))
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
  let generated_by_gleamfc = case existing {
    Ok(content) -> string.starts_with(content, codegen.header_prefix)
    Error(_) -> True
  }
  case generated_by_gleamfc, mode, existing {
    False, _, _ -> {
      println_error(
        compiled.target
        <> ": error: This file was not generated by gleamfc. gleamfc does not overwrite it. Move or delete it, then run gleamfc again.",
      )
      False
    }
    True, Check, Ok(content) if content == compiled.module -> True
    True, Check, _ -> {
      println_error(compiled.target <> ": not current. Run gleamfc build.")
      False
    }
    True, _, Ok(content) if content == compiled.module -> True
    True, _, _ -> write(compiled.target, compiled.module, compiled.source)
  }
}

fn emit_css(
  mode: Mode,
  root: String,
  css_path: String,
  compiled: List(Compiled),
) -> Bool {
  let css = compiled |> list.map(fn(c) { #(c.source, c.css) }) |> css.bundle
  let target = case root {
    "." -> css_path
    _ -> filepath.join(root, css_path)
  }
  let existing = simplifile.read(target)
  let has_old_css = case existing {
    Ok(content) -> string.starts_with(content, "/* src/")
    Error(_) -> False
  }
  case css, mode, existing {
    "", _, _ if !has_old_css -> True
    _, _, Ok(content) if content == css -> True
    _, Check, _ -> {
      println_error(target <> ": not current. Run gleamfc build.")
      False
    }
    _, _, _ -> {
      let _ = simplifile.create_directory_all(filepath.directory_name(target))
      write(target, css, "styles")
    }
  }
}

fn write(target: String, content: String, label: String) -> Bool {
  case simplifile.write(target, content) {
    Ok(Nil) -> {
      println("  Compiled " <> label <> " -> " <> target)
      True
    }
    Error(error) -> {
      println_error(target <> ": error: " <> simplifile.describe_error(error))
      False
    }
  }
}

// COMPILE ---------------------------------------------------------------------

/// Runs `gleam build` in root and prints its output. Each location in a
/// generated module is shown at its place in the component file.
fn gleam_build(root: String, compiled: List(Compiled)) -> Bool {
  let #(status, output) = run_capture("gleam", ["build"], root)
  let modules =
    compiled
    |> list.filter(fn(c) { string.contains(output, c.generated_path) })
    |> list.map(fn(c) { c.map() })
  let output = sourcemap.rewrite(output, modules)
  case status {
    0 -> print(output)
    _ -> print_error(output)
  }
  status == 0
}

// WATCH -----------------------------------------------------------------------

/// The time between two looks at the source files, in milliseconds.
const poll_interval = 300

/// An editor reads this line to know that a run is done.
const waiting = "gleamfc: waiting for changes."

/// Compiles, then compiles again each time a file in root/src changes. The
/// files are compared by content, so a change in the same second is found.
fn watch(root: String, css_path: String) -> Nil {
  println("gleamfc: watching " <> source_dir(root) <> ". Press Ctrl+C to stop.")
  let _ = run(Compile, root, css_path)
  println(waiting)
  watch_loop(root, css_path, snapshot(root))
}

fn watch_loop(
  root: String,
  css_path: String,
  previous: List(#(String, String)),
) -> Nil {
  sleep(poll_interval)
  let current = snapshot(root)
  case current == previous {
    True -> watch_loop(root, css_path, previous)
    False -> {
      println("\ngleamfc: a file changed. Compiling again.")
      let _ = run(Compile, root, css_path)
      println(waiting)
      // Take the snapshot after the run, so the files that gleamfc wrote do
      // not start one more run.
      watch_loop(root, css_path, snapshot(root))
    }
  }
}

/// Each file in root/src with its content, sorted by path.
fn snapshot(root: String) -> List(#(String, String)) {
  simplifile.get_files(source_dir(root))
  |> result.unwrap([])
  |> list.sort(string.compare)
  |> list.map(fn(path) { #(path, simplifile.read(path) |> result.unwrap("")) })
}

// FORMAT ----------------------------------------------------------------------

/// The directory for the scratch file of the formatter.
fn scratch_dir(root: String) -> String {
  case root {
    "." -> "build/gleamfc"
    _ -> filepath.join(root, "build/gleamfc")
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
@external(erlang, "gleamfc_ffi", "run_command")
@external(javascript, "./gleamfc_ffi.mjs", "run_command")
fn run_command(
  executable: String,
  arguments: List(String),
) -> Result(String, String)

/// Runs a program in a directory and waits for it. The result holds the exit
/// code and all of the output, also when the exit code is not 0.
@external(erlang, "gleamfc_ffi", "run_capture")
@external(javascript, "./gleamfc_ffi.mjs", "run_capture")
fn run_capture(
  executable: String,
  arguments: List(String),
  directory: String,
) -> #(Int, String)

@external(erlang, "gleamfc_ffi", "sleep")
@external(javascript, "./gleamfc_ffi.mjs", "sleep")
fn sleep(milliseconds: Int) -> Nil

fn println(text: String) -> Nil {
  print(text <> "\n")
}

fn println_error(text: String) -> Nil {
  print_error(text <> "\n")
}

/// `io.print` of Node.js does not wait for a slow pipe. The end of a long
/// output is then lost when the program stops, and the errors are at the end.
@external(javascript, "./gleamfc_ffi.mjs", "print")
fn print(text: String) -> Nil {
  io.print(text)
}

@external(javascript, "./gleamfc_ffi.mjs", "print_error")
fn print_error(text: String) -> Nil {
  io.print_error(text)
}

@external(erlang, "gleamfc_ffi", "exit")
@external(javascript, "./gleamfc_ffi.mjs", "exit")
fn exit(code: Int) -> Nil
