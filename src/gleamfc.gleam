//// gleamfc (Gleam file components) is a community tool for Gleam. This module
//// is the command line interface. Run it with `gleam run -m gleamfc -- build`.

import argv
import filepath
import gleam/bit_array
import gleam/bool
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/compiler
import gleamfc/css
import gleamfc/dev
import gleamfc/diagnostic
import gleamfc/formatter
import gleamfc/language_server
import gleamfc/project
import gleamfc/sourcemap
import gleamfc/stale
import gleamfc/starter.{type Starter}
import gleamfc/text
import simplifile

const usage =
  "gleamfc: Gleam file components, a community tool for Gleam.

Usage:
  gleam run -m gleamfc -- init [root] [--router]
  gleam run -m gleamfc -- dev [root] [--css=PATH]
  gleam run -m gleamfc -- build [root] [--css=PATH]
  gleam run -m gleamfc -- check [root] [--css=PATH]
  gleam run -m gleamfc -- compile [root] [--css=PATH] [--target=TARGET]
  gleam run -m gleamfc -- watch [root] [--css=PATH] [--target=TARGET]
  gleam run -m gleamfc -- format [root] [--check]
  gleam run -m gleamfc -- lsp
  gleam run -m gleamfc -- help

Commands:
  init    Prepare a project from gleam new: add Lustre, Lustre Dev Tools,
          the configuration, a first component, and a test for it. It does
          not change your own code.
  dev     Start the server of Lustre Dev Tools. The browser shows each
          change and each error. Press Ctrl+C to stop.
  build   Compile each .gleamfc file in root/src into a .gleam module.
          Write the CSS of all components to one file.
  check   Compile in memory. Exit with code 1 if a generated file is
          missing or not current. Write no files.
  compile Do build, then run gleam build. Show each error in a generated
          module at its line and column in the .gleamfc file.
  watch   Do compile, then do it again each time a file in root/src
          changes. Press Ctrl+C to stop.
  format  Format the <script> of each .gleamfc file with gleam format, and
          break long arguments. The markup and the styles stay as they are.
  lsp     Start the language server. An editor runs this command.

Options:
  root          The project directory. The default is the current directory.
  --css=PATH    The CSS file, relative to root. The default is css in
                [tools.gleamfc] of gleam.toml, or priv/static/gleamfc.css.
  --target=TARGET
                The target for gleam build: erlang or javascript. The default
                is the target of the project.
  --router      For init: write a first app with two pages, their addresses,
                and a page for a wrong address.
  --check       For format: write no files. Exit with code 1 if a file is
                not formatted.
On the Erlang target, press Ctrl+C two times to stop."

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
    Ok(Run(mode:, root:, css:)) -> run(mode, root, css_path(root, css))
    Ok(Watch(root:, css:, target:)) -> {
      watch(root, css_path(root, css), target)
      True
    }
    Ok(Init(root:, starter:)) -> report(init(root, starter))
    Ok(Dev(root:, css:)) -> report(dev(root, css_path(root, css)))
    Ok(Format(root:, check:)) -> format(root, check)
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

fn report(result: Result(Nil, String)) -> Bool {
  case result {
    Ok(Nil) -> True
    Error(message) -> {
      println_error("error: " <> message)
      False
    }
  }
}

// ARGUMENTS -------------------------------------------------------------------

type Mode {
  Build
  Check
  /// `target` is the target for `gleam build`. `None` is the target of the
  /// project.
  Compile(target: Option(String))
}

type Command {
  Run(mode: Mode, root: String, css: Option(String))
  Watch(root: String, css: Option(String), target: Option(String))
  Init(root: String, starter: Starter)
  Dev(root: String, css: Option(String))
  Format(root: String, check: Bool)
  LanguageServer
  Help
}

fn parse_arguments(arguments: List(String)) -> Result(Command, String) {
  let is_help = fn(argument) { argument == "--help" || argument == "-h" }
  use <- bool.guard(list.any(arguments, is_help), Ok(Help))
  let #(options, positional) =
    list.partition(arguments, string.starts_with(_, "--"))
  use Options(css:, target:, check:, starter:) <- result.try(list.try_fold(
    options,
    Options(css: None, target: None, check: False, starter: starter.OnePage),
    add_option,
  ))
  let takes_target = case positional {
    ["compile", ..] | ["watch", ..] -> True
    _ -> False
  }
  use <- bool.guard(
    target != None && !takes_target,
    Error("--target is only for compile and watch."),
  )
  use <- bool.guard(
    check && list.first(positional) != Ok("format"),
    Error("--check is only for format. To examine the modules, run check."),
  )
  use <- bool.guard(
    starter == starter.Router && list.first(positional) != Ok("init"),
    Error("--router is only for init."),
  )
  case positional {
    [] | ["help"] -> Ok(Help)
    ["build"] -> Ok(Run(Build, ".", css))
    ["build", root] -> Ok(Run(Build, root, css))
    ["check"] -> Ok(Run(Check, ".", css))
    ["check", root] -> Ok(Run(Check, root, css))
    ["compile"] -> Ok(Run(Compile(target), ".", css))
    ["compile", root] -> Ok(Run(Compile(target), root, css))
    ["dev"] -> Ok(Dev(".", css))
    ["dev", root] -> Ok(Dev(root, css))
    ["format"] -> Ok(Format(".", check))
    ["format", root] -> Ok(Format(root, check))
    ["init"] -> Ok(Init(".", starter))
    ["init", root] -> Ok(Init(root, starter))
    ["lsp"] -> Ok(LanguageServer)
    ["watch"] -> Ok(Watch(".", css, target))
    ["watch", root] -> Ok(Watch(root, css, target))
    [command, ..] -> Error("Unknown command or extra argument: " <> command)
  }
}

type Options {
  Options(
    css: Option(String),
    target: Option(String),
    check: Bool,
    starter: Starter,
  )
}

fn add_option(options: Options, option: String) -> Result(Options, String) {
  case option {
    "--css=" <> path if path != "" -> Ok(Options(..options, css: Some(path)))
    "--check" -> Ok(Options(..options, check: True))
    "--router" -> Ok(Options(..options, starter: starter.Router))
    "--target=erlang" -> Ok(Options(..options, target: Some("erlang")))
    "--target=javascript" -> Ok(Options(..options, target: Some("javascript")))
    _ -> Error("Unknown option: " <> option)
  }
}

/// The path of the CSS file from root: the option, the configuration of the
/// project, or the default.
fn css_path(root: String, option: Option(String)) -> String {
  use <- option.lazy_unwrap(option)
  read_project(root)
  |> result.replace_error(Nil)
  |> result.try(fn(read) { project.css(read.0) })
  |> result.unwrap(default_css)
}

/// The project in root and the text of its `gleam.toml`.
fn read_project(root: String) -> Result(#(project.Project, String), String) {
  use toml <- result.try(
    simplifile.read(in_root(root, "gleam.toml"))
    |> result.replace_error(
      "There is no gleam.toml here. Make a project first with gleam new, and go to its directory.",
    ),
  )
  use project <- result.map(project.parse(toml))
  #(project, toml)
}

fn in_root(root: String, path: String) -> String {
  case root {
    "." -> path
    _ -> filepath.join(root, path)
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
      // Without the styles of a component that failed, the CSS file is not
      // complete. Keep the previous one.
      //
      // Write the styles before the modules. If more than one file changes, the
      // server of `dev` looks only at the last one. After a style sheet, it
      // does not load the page again.
      let css_ok = failed || emit_css(mode, root, css_path, compiled)
      // Handle each module, also if there is an error in one of them.
      let #(written, not_written) =
        list.partition(compiled, emit_module(mode, _))
      let orphans_ok = report_orphans(mode, source_dir, files)
      let gleamfc_ok = !failed && not_written == [] && css_ok && orphans_ok
      case mode {
        Compile(target) -> {
          let current = list.map(written, fn(compiled) { compiled.source })
          let old =
            list.map(files, fn(file) { relative_to(file, source_dir) })
            |> list.filter(fn(file) { !list.contains(current, "src/" <> file) })
          // Also if there is an error, so that all errors show at once.
          gleam_build(root, target, written, old) && gleamfc_ok
        }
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
        Error(first) -> {
          let #(errors, warnings) = compiler.messages(source:, first:)
          list.each(errors, fn(error) {
            println_error(diagnostic.to_string(error, display, source))
          })
          list.each(warnings, fn(warning) {
            println_error(diagnostic.warning_to_string(warning, display, source))
          })
          Error(Nil)
        }
        Ok(output) -> {
          let module =
            formatter.gleam(
              output.module,
              filepath.join(scratch, "format.gleam"),
              display,
            )
            |> result.unwrap(output.module)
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
                views: output.views,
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
    True -> text.drop_start(file, string.length(dir) + 1)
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
/// generated module is shown at its place in the component file. `old` has the
/// component files in root/src that have an error, so their modules are old.
fn gleam_build(
  root: String,
  target: Option(String),
  compiled: List(Compiled),
  old: List(String),
) -> Bool {
  let arguments = case target {
    Some(target) -> ["build", "--target", target]
    None -> ["build"]
  }
  let #(status, output) = run_capture("gleam", arguments, root)
  let modules =
    compiled
    |> list.filter(fn(c) { string.contains(output, c.generated_path) })
    |> list.map(fn(c) { c.map() })
  let #(output, _) =
    sourcemap.rewrite(output, modules)
    |> sourcemap.hide(
      list.flat_map(old, fn(file) { files_of(module_of(file)) }),
    )
  let #(output, hidden) = sourcemap.hide(output, wrong_files(root, old))
  let output = case hidden {
    [] -> output
    // The last message can be gone, and its line break too.
    _ -> string.trim_end(output) <> "\n\n"
  }
  case status {
    0 -> print(output)
    _ -> print_error(output)
  }
  case hidden {
    [] -> Nil
    _ ->
      println_error(
        "gleamfc: These files use a component that has an error. Correct that component first, and then gleamfc shows their messages from Gleam: "
        <> string.join(hidden, ", "),
      )
  }
  status == 0
}

/// The files that can have a wrong message from Gleam, because they use an old
/// module, and the public part of its component is different now.
fn wrong_files(root: String, old: List(String)) -> List(String) {
  let source_dir = source_dir(root)
  let changed =
    list.map(old, module_of)
    |> list.filter(fn(module) {
      let file = filepath.join(source_dir, module)
      let is_current = {
        use source <- result.try(simplifile.read(file <> ".gleamfc"))
        use previous <- result.map(simplifile.read(file <> ".gleam"))
        stale.is_current(
          source:,
          path: "src/" <> module <> ".gleamfc",
          module_name: module,
          previous:,
          format: fn(code) {
            let scratch = filepath.join(scratch_dir(root), "format.gleam")
            formatter.gleam(code, scratch, module) |> result.replace_error(Nil)
          },
        )
      }
      is_current != Ok(True)
    })
  use <- bool.guard(changed == [], [])
  let project = {
    use folder <- list.flat_map(["src", "test", "dev"])
    let directory = in_root(root, folder)
    use file <- list.filter_map(
      simplifile.get_files(directory) |> result.unwrap([]),
    )
    use <- bool.guard(!string.ends_with(file, ".gleam"), Error(Nil))
    use code <- result.map(simplifile.read(file) |> result.replace_error(Nil))
    #(module_of(relative_to(file, directory)), code)
  }
  stale.dependents(of: changed, in: project) |> list.flat_map(files_of)
}

/// The module of a file, for example `ui/button` for `ui/button.gleamfc`.
fn module_of(file: String) -> String {
  filepath.strip_extension(file)
}

/// The files that a message can name for a module.
fn files_of(module: String) -> List(String) {
  use folder <- list.flat_map(["src", "test", "dev"])
  [
    folder <> "/" <> module <> ".gleamfc",
    folder <> "/" <> module <> ".gleam",
  ]
}

// FORMAT ----------------------------------------------------------------------

/// Formats the script of each component file. The result is False if a file has
/// an error, or if `check` is True and a script is not formatted.
fn format(root: String, check: Bool) -> Bool {
  let source_dir = source_dir(root)
  // A different process of gleamfc can use `format.gleam` at the same time.
  let scratch = filepath.join(scratch_dir(root), "format_script.gleam")
  case component_files(source_dir) {
    Error(message) -> report(Error(message))
    Ok(files) ->
      files
      |> list.map(format_file(source_dir, scratch, check, _))
      |> list.all(fn(ok) { ok })
  }
}

fn format_file(
  source_dir: String,
  scratch: String,
  check: Bool,
  file: String,
) -> Bool {
  let display = "src/" <> relative_to(file, source_dir)
  let formatted = {
    use source <- result.try(
      simplifile.read(file)
      |> result.map_error(fn(error) {
        display <> ": error: " <> simplifile.describe_error(error)
      }),
    )
    formatter.component(source, display, formatter.gleam(_, scratch, display))
    |> result.map(fn(text) { #(source, text) })
  }
  case formatted {
    Error(message) -> {
      println_error(message)
      False
    }
    Ok(#(source, text)) if source == text -> True
    Ok(_) if check -> {
      println_error(display <> ": not formatted. Run gleamfc format.")
      False
    }
    Ok(#(_, text)) ->
      case simplifile.write(file, text) {
        Ok(Nil) -> {
          println("  Formatted " <> display)
          True
        }
        Error(error) -> {
          println_error(
            display <> ": error: " <> simplifile.describe_error(error),
          )
          False
        }
      }
  }
}

// WATCH -----------------------------------------------------------------------

/// The time between two looks at the source files, in milliseconds.
const poll_interval = 300

/// An editor reads this line to know that a run is done.
const waiting = "gleamfc: waiting for changes."

/// Compiles, then compiles again each time a file in root/src changes. The
/// files are compared by content, so a change in the same second is found.
fn watch(root: String, css_path: String, target: Option(String)) -> Nil {
  println("gleamfc: watching " <> source_dir(root) <> ". " <> how_to_stop())
  watch_loop(root, css_path, target, None, UntilStopped)
}

type Watching {
  UntilStopped
  /// Until the first run with no error.
  UntilCorrect
}

/// `previous` has the files of the last run. It is `None` before the first
/// one.
fn watch_loop(
  root: String,
  css_path: String,
  target: Option(String),
  previous: Option(List(#(String, String))),
  watching: Watching,
) -> Nil {
  case previous {
    Some(files) -> {
      sleep(poll_interval)
      case snapshot(root) == files {
        True -> watch_loop(root, css_path, target, previous, watching)
        False -> {
          println("\ngleamfc: a file changed. Compiling again.")
          watch_loop(root, css_path, target, None, watching)
        }
      }
    }
    None ->
      case run(Compile(target), root, css_path), watching {
        True, UntilCorrect -> Nil
        _, _ -> {
          println(waiting)
          // Take the snapshot after the run, so the files that gleamfc wrote
          // do not start one more run.
          watch_loop(root, css_path, target, Some(snapshot(root)), watching)
        }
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

// DEV -------------------------------------------------------------------------

/// The time between two looks at the log of the server, in milliseconds.
const log_interval = 100

fn dev(root: String, css_path: String) -> Result(Nil, String) {
  use #(project, _) <- result.try(read_project(root))
  use <- bool.guard(
    !project.has_dependency(project, "lustre_dev_tools"),
    Error(
      "dev needs Lustre Dev Tools. Run gleam add --dev lustre_dev_tools, or run gleamfc init.",
    ),
  )
  use <- bool.guard(
    is_windows(),
    Error(
      "dev does not work on Windows, but it works in WSL. Without WSL, run these commands in two terminals:

  gleam run -m gleamfc -- watch
  gleam run -m lustre/dev start",
    ),
  )
  println("gleamfc: compiling. " <> how_to_stop())
  // The server stops if its first build has an error.
  watch_loop(root, css_path, Some("javascript"), None, UntilCorrect)
  use log <- result.try(start_server(root, css_path))
  println(
    "gleamfc: starting the server. The first start compiles and downloads packages, so it takes more time.",
  )
  follow_server(root, log, 0, False)
}

/// Starts the server and gives the path of its log.
fn start_server(root: String, css_path: String) -> Result(String, String) {
  let directory = scratch_dir(root)
  let file = filepath.join(directory, _)
  let program = file("bin/gleam")
  let log = file("server.log")
  let written = {
    use _ <- result.try(simplifile.create_directory_all(file("bin")))
    use _ <- result.try(
      simplifile.delete_all([file("server.stopped"), file("server.last")]),
    )
    use _ <- result.try(simplifile.write(log, ""))
    use _ <- result.try(simplifile.write(file("server.sh"), dev.server_script))
    use _ <- result.try(simplifile.write(program, dev.build_program(css_path)))
    simplifile.set_permissions_octal(program, 0o755)
  }
  use _ <- result.map(
    result.map_error(written, fn(error) {
      "Cannot write in "
      <> directory
      <> ": "
      <> simplifile.describe_error(error)
    }),
  )
  start_program("sh", ["build/gleamfc/server.sh"], root)
  log
}

/// Shows the new text in the log until the server stops. `shown` is the number
/// of bytes that the user saw.
fn follow_server(
  root: String,
  log: String,
  shown: Int,
  is_running: Bool,
) -> Result(Nil, String) {
  sleep(log_interval)
  // Look for the end first, so the text before it is in the log.
  let is_stopped =
    simplifile.is_file(filepath.join(scratch_dir(root), "server.stopped"))
    == Ok(True)
  let size =
    simplifile.file_info(log)
    |> result.map(fn(info) { info.size })
    |> result.unwrap(shown)
  use <- bool.lazy_guard(size == shown && !is_stopped, fn() {
    follow_server(root, log, shown, is_running)
  })
  let new = read_from(log, shown)
  case new {
    // The server is in the middle of a character.
    Error(Nil) if !is_stopped -> follow_server(root, log, shown, is_running)
    _ -> {
      let #(new, size) = result.unwrap(new, #("", 0))
      let text = case is_running {
        True -> Some(new)
        False -> dev.after_start(new)
      }
      case is_stopped, text {
        True, _ -> {
          // The user can have seen the text with the reason.
          let all =
            read_from(log, 0)
            |> result.map(fn(read) { read.0 })
            |> result.unwrap(new)
          case dev.is_known_stop(all) {
            True -> Nil
            False -> print_error(option.unwrap(text, new))
          }
          Error(dev.stop_message(all))
        }
        // The server stops soon, and then there is a short message.
        False, Some(text) if text != "" -> {
          case dev.is_known_stop(text) {
            True -> follow_server(root, log, shown, True)
            False -> {
              print(text)
              follow_server(root, log, shown + size, True)
            }
          }
        }
        False, Some(text) -> {
          print(text)
          follow_server(root, log, shown + size, True)
        }
        False, None -> follow_server(root, log, shown, False)
      }
    }
  }
}

/// The text of a file after a number of bytes, and its size in bytes.
fn read_from(path: String, start: Int) -> Result(#(String, Int), Nil) {
  use bits <- result.try(
    simplifile.read_bits(path) |> result.replace_error(Nil),
  )
  let size = bit_array.byte_size(bits) - start
  use new <- result.try(bit_array.slice(bits, start, size))
  use text <- result.map(bit_array.to_string(new))
  #(text, size)
}

// INIT ------------------------------------------------------------------------

/// Prepares a project from `gleam new`. It writes only files that are missing
/// and files that nobody changed.
fn init(root: String, starter: Starter) -> Result(Nil, String) {
  use #(project, toml) <- result.try(read_project(root))
  let read = fn(path) {
    simplifile.read(in_root(root, path)) |> result.replace_error(Nil)
  }
  use files <- result.try(case starter.plan(project.name, starter, read) {
    starter.Write(files) -> Ok(files)
    starter.Ready -> Ok([])
    starter.Keep(main) -> {
      println("  Kept " <> in_root(root, main) <> ", because it has your code")
      Ok([])
    }
    starter.Blocked(paths) ->
      Error(
        "--router is for a new project, but your code is in "
        <> string.join(paths, " and ")
        <> ". gleamfc changed nothing. To add pages to your app, see docs/pages.md of gleamfc.",
      )
  })
  let toml =
    project.configure(project, toml, files != [], starter.packages(starter))
  use Nil <- result.try(update(in_root(root, "gleam.toml"), toml))
  use Nil <- result.try(
    list.try_each(files, fn(file) { update(in_root(root, file.0), file.1) }),
  )
  use #(project, _) <- result.try(read_project(root))
  use <- bool.guard(
    !run(Compile(None), root, css_path(root, None)),
    Error(
      "The project does not compile. Correct the error above, and run init again. If the error is the rate limit of Hex, wait one minute first.",
    ),
  )
  case project.links_css(project) {
    True -> Nil
    False ->
      println(
        "
Your gleam.toml has [tools.lustre.html] already. Add this style sheet to it:

  stylesheets = [{ href = \"/gleamfc.css\" }]",
      )
  }
  println(
    "
The project is ready. Start it:

  gleam run -m gleamfc -- dev

Then open http://localhost:1234 and change a .gleamfc file in src.",
  )
  Ok(Nil)
}

/// Writes a file if its content is different.
fn update(path: String, content: String) -> Result(Nil, String) {
  use <- bool.guard(simplifile.read(path) == Ok(content), Ok(Nil))
  let _ = simplifile.create_directory_all(filepath.directory_name(path))
  println("  Writing " <> path)
  simplifile.write(path, content)
  |> result.map_error(fn(error) {
    path <> ": " <> simplifile.describe_error(error)
  })
}

// FORMAT ----------------------------------------------------------------------

/// The directory for the scratch files of the formatter.
fn scratch_dir(root: String) -> String {
  case root {
    "." -> "build/gleamfc"
    _ -> filepath.join(root, "build/gleamfc")
  }
}

// FFI -------------------------------------------------------------------------

/// Runs a program in a directory and waits for it. The result holds the exit
/// code and all of the output, also when the exit code is not 0.
@external(erlang, "gleamfc_ffi", "run_capture")
@external(javascript, "./gleamfc_ffi.mjs", "run_capture")
fn run_capture(
  executable: String,
  arguments: List(String),
  directory: String,
) -> #(Int, String)

/// Starts a program in a directory and does not wait for it. The standard
/// input of the program closes when gleamfc stops. Its output is not shown.
@external(erlang, "gleamfc_ffi", "start_program")
@external(javascript, "./gleamfc_ffi.mjs", "start_program")
fn start_program(
  executable: String,
  arguments: List(String),
  directory: String,
) -> Nil

@external(erlang, "gleamfc_ffi", "is_windows")
@external(javascript, "./gleamfc_ffi.mjs", "is_windows")
fn is_windows() -> Bool

@external(erlang, "gleamfc_ffi", "sleep")
@external(javascript, "./gleamfc_ffi.mjs", "sleep")
fn sleep(milliseconds: Int) -> Nil

/// Erlang opens a menu after the first Ctrl+C.
@external(javascript, "./gleamfc_ffi.mjs", "how_to_stop")
fn how_to_stop() -> String {
  "Press Ctrl+C two times to stop."
}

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
