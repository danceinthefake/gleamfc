import gleam/option.{None, Some}
import gleam/string
import gleamfc
import gleamfc/compiler
import gleamfc/dev
import gleamfc/project

const new_toml =
  "name = \"my_app\"
version = \"1.0.0\"

[dependencies]
gleam_stdlib = \">= 1.0.0 and < 2.0.0\"

[dev_dependencies]
gleeunit = \">= 1.0.0 and < 2.0.0\"
"

fn parsed(toml: String) -> project.Project {
  let assert Ok(project) = project.parse(toml)
  project
}

// CONFIGURATION ---------------------------------------------------------------

pub fn a_new_project_gets_the_configuration_test() {
  assert project.configure(parsed(new_toml), new_toml, True)
    == "name = \"my_app\"
version = \"1.0.0\"
target = \"javascript\"

[dependencies]
lustre = \">= 5.8.0 and < 6.0.0\"
gleam_stdlib = \">= 1.0.0 and < 2.0.0\"

[dev_dependencies]
lustre_dev_tools = \">= 2.4.0 and < 3.0.0\"
gleeunit = \">= 1.0.0 and < 2.0.0\"

[tools.gleamfc]
css = \"assets/gleamfc.css\"

[tools.lustre.html]
stylesheets = [{ href = \"/gleamfc.css\" }]
"
}

pub fn a_second_configuration_changes_nothing_test() {
  let first = project.configure(parsed(new_toml), new_toml, True)
  assert project.configure(parsed(first), first, True) == first
  assert project.css(parsed(first)) == Ok("assets/gleamfc.css")
  assert project.links_css(parsed(first))
}

pub fn the_configuration_of_the_user_stays_test() {
  let toml =
    new_toml
    <> "lustre_dev_tools = \"2.4.0\"\n\n[dev-dependencies]\nlustre = \"5.8.0\"\n"
    <> "\n[tools.gleamfc]\ncss = \"site.css\"\n\n[tools.lustre.html]\ntitle = \"Shop\"\n"
  assert project.configure(parsed(toml), toml, False) == toml
  assert project.css(parsed(toml)) == Ok("site.css")
  assert !project.links_css(parsed(toml))
}

pub fn the_target_is_in_the_package_without_a_version_test() {
  let toml = "name = \"my_app\"\n[dependencies]\n"
  let configured = project.configure(parsed(toml), toml, True)
  assert string.starts_with(configured, "target = \"javascript\"\nname")
  assert string.contains(configured, "\n[dev_dependencies]\nlustre_dev_tools")
}

pub fn a_file_that_is_not_a_project_is_an_error_test() {
  assert project.parse("name = ") |> is_error
  assert project.parse("version = \"1.0.0\"") |> is_error
}

fn is_error(result: Result(a, b)) -> Bool {
  case result {
    Ok(_) -> False
    Error(_) -> True
  }
}

pub fn both_kinds_of_dependency_count_test() {
  let project = parsed(new_toml)
  assert project.has_dependency(project, "gleam_stdlib")
  assert project.has_dependency(project, "gleeunit")
  assert !project.has_dependency(project, "lustre")
}

// NEW PROJECT -----------------------------------------------------------------

pub fn only_the_main_module_of_gleam_new_is_new_test() {
  let project = parsed(new_toml)
  let new =
    "import gleam/io\n\npub fn main() -> Nil {\n  io.println(\"Hello from my_app!\")\n}\n"
  assert project.is_new_main(project, new)
  assert !project.is_new_main(project, new <> "\nfn helper() {\n  1\n}\n")
  assert !project.is_new_main(project, project.main_module(project))
}

pub fn the_first_component_compiles_without_a_warning_test() {
  let assert Ok(output) =
    compiler.compile(
      source: project.app_component,
      path: "src/my_app/app.gleamfc",
      module_name: "my_app/app",
    )
  assert output.warnings == []
}

// DEV -------------------------------------------------------------------------

pub fn the_build_program_quotes_the_css_path_test() {
  assert string.contains(
    dev.build_program("my site's.css"),
    "compile --target=javascript '--css=my site'\\''s.css' 2>&1",
  )
}

pub fn the_log_starts_after_the_packages_test() {
  assert dev.after_start("  Compiling lustre\nwarning: Old") == None
  assert dev.after_start(
      "  Compiling lustre\n    Running lustre/dev.main\nServer started",
    )
    == Some("Server started")
}

pub fn a_used_port_has_a_short_message_test() {
  assert dev.is_known_stop("{error,{shutdown,{failed,Eaddrinuse}}}")
  assert string.contains(dev.stop_message("Eaddrinuse"), "port = 1235")
  assert !dev.is_known_stop("Something else")
}

// ARGUMENTS -------------------------------------------------------------------

pub fn the_target_is_only_for_commands_that_build_test() {
  assert !gleamfc.execute(["build", "--target=javascript"])
  assert !gleamfc.execute(["compile", "--target=wasm"])
}
