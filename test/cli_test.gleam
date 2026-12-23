//// Tests of the command line on a small project in `build/cli_test`.

import gleam/list
import gleam/string
import gleamfc
import simplifile

const styled = "<p class=\"a\">a</p><style>.a { color: red }</style>"

/// Makes an empty project with the given files and returns its directory.
fn project(name: String, files: List(#(String, String))) -> String {
  let root = "build/cli_test/" <> name
  let _ = simplifile.delete(root)
  let assert Ok(Nil) = simplifile.create_directory_all(root <> "/src")
  write(root, files)
  root
}

fn write(root: String, files: List(#(String, String))) -> Nil {
  use #(file, content) <- list.each(files)
  let assert Ok(Nil) = simplifile.write(root <> "/" <> file, content)
}

fn read(root: String, file: String) -> String {
  let assert Ok(content) = simplifile.read(root <> "/" <> file)
  content
}

pub fn build_and_check_test() {
  let root = project("build", [#("src/a.gleamfc", styled)])
  assert !gleamfc.execute(["check", root])
  assert gleamfc.execute(["build", root])
  assert gleamfc.execute(["check", root])
  assert string.contains(read(root, "src/a.gleam"), "pub fn view()")
  assert string.contains(read(root, "priv/static/gleamfc.css"), ".a.gleamfc-a")
}

pub fn a_module_that_is_not_generated_stays_test() {
  let mine = "pub fn mine() { 1 }"
  let files = [
    #("src/a.gleamfc", styled),
    #("src/a.gleam", mine),
    #("src/b.gleamfc", "<p>b</p>"),
  ]
  let root = project("not_generated", files)
  assert !gleamfc.execute(["build", root])
  assert read(root, "src/a.gleam") == mine
  // The other modules are still written.
  assert string.contains(read(root, "src/b.gleam"), "pub fn view()")
}

pub fn an_error_keeps_the_previous_styles_test() {
  let root = project("error", [#("src/a.gleamfc", styled)])
  assert gleamfc.execute(["build", root])
  let css = read(root, "priv/static/gleamfc.css")
  write(root, [#("src/a.gleamfc", "<p"), #("src/b.gleamfc", styled)])
  assert !gleamfc.execute(["build", root])
  assert read(root, "priv/static/gleamfc.css") == css
}

pub fn the_last_style_goes_away_test() {
  let root = project("no_style", [#("src/a.gleamfc", styled)])
  assert gleamfc.execute(["build", root])
  write(root, [#("src/a.gleamfc", "<p>a</p>")])
  assert gleamfc.execute(["build", root])
  assert read(root, "priv/static/gleamfc.css") == ""
  assert gleamfc.execute(["check", root])
}

pub fn a_module_without_its_component_file_fails_the_check_test() {
  let root = project("orphan", [#("src/a.gleamfc", "<p>a</p>")])
  assert gleamfc.execute(["build", root])
  let assert Ok(Nil) = simplifile.delete(root <> "/src/a.gleamfc")
  assert gleamfc.execute(["build", root])
  assert !gleamfc.execute(["check", root])
  assert string.contains(read(root, "src/a.gleam"), "pub fn view()")
}

pub fn a_file_name_must_be_a_module_name_test() {
  let root = project("name", [#("src/My-Button.gleamfc", "<p>a</p>")])
  assert !gleamfc.execute(["build", root])
  assert simplifile.is_file(root <> "/src/My-Button.gleam") == Ok(False)
}

pub fn help_and_unknown_arguments_test() {
  assert gleamfc.execute(["--help"])
  assert gleamfc.execute(["build", "-h"])
  assert !gleamfc.execute(["buidl"])
}

// FORMAT ----------------------------------------------------------------------

const messy =
  "<b>\n  x</b>

<script args='kind:  String = \"é\"'>
  import gleam/string
  import gleam/int
pub fn n(x:Int){int.to_string(x)<>string.inspect(x)}
</script>
<style>b{color:red}</style>
"

const tidy =
  "<b>\n  x</b>

<script args='kind:  String = \"é\"'>
import gleam/int
import gleam/string

pub fn n(x: Int) {
  int.to_string(x) <> string.inspect(x)
}
</script>
<style>b{color:red}</style>
"

pub fn format_changes_only_the_script_test() {
  let root = project("format", [#("src/a.gleamfc", messy)])
  assert !gleamfc.execute(["format", root, "--check"])
  assert read(root, "src/a.gleamfc") == messy
  assert gleamfc.execute(["format", root])
  assert read(root, "src/a.gleamfc") == tidy
  assert gleamfc.execute(["format", root, "--check"])
}

pub fn format_keeps_the_line_endings_test() {
  let crlf = string.replace(_, "\n", "\r\n")
  let root = project("format_crlf", [#("src/a.gleamfc", crlf(messy))])
  assert gleamfc.execute(["format", root])
  assert read(root, "src/a.gleamfc") == crlf(tidy)
}

pub fn format_keeps_a_file_with_an_error_test() {
  let broken = "<script>\npub fn a( {}\n</script>"
  let no_end = "<script>\nimport  a\n</script><b>"
  let empty = "<script args=\"a:  Int\">\n\n</script>\n<b />"
  let files = [
    #("src/a.gleamfc", broken),
    #("src/b.gleamfc", no_end),
    #("src/c.gleamfc", empty),
    #("src/d.gleamfc", messy),
  ]
  let root = project("format_error", files)
  assert !gleamfc.execute(["format", root])
  assert read(root, "src/a.gleamfc") == broken
  assert read(root, "src/b.gleamfc") == no_end
  assert read(root, "src/c.gleamfc") == empty
  // The other files are still formatted.
  assert read(root, "src/d.gleamfc") == tidy
}

pub fn the_check_option_is_only_for_format_test() {
  assert !gleamfc.execute(["build", "--check"])
}
