//// The configuration of the project in `gleam.toml`. The functions here only
//// read and make text.

import gleam/dict.{type Dict}
import gleam/list
import gleam/result
import gleam/string
import tom.{type Toml}

/// The parts of `gleam.toml` that gleamfc uses.
pub type Project {
  Project(name: String, toml: Dict(String, Toml))
}

pub fn parse(toml: String) -> Result(Project, String) {
  use parsed <- result.try(
    tom.parse(toml)
    |> result.replace_error("gleam.toml is not a correct TOML file."),
  )
  use name <- result.map(
    tom.get_string(parsed, ["name"])
    |> result.replace_error("gleam.toml has no name."),
  )
  Project(name:, toml: parsed)
}

/// The path of the CSS file: `css` in `[tools.gleamfc]`.
pub fn css(project: Project) -> Result(String, Nil) {
  tom.get_string(project.toml, ["tools", "gleamfc", "css"])
  |> result.replace_error(Nil)
}

/// True if the package is a dependency or a dev dependency.
pub fn has_dependency(project: Project, package: String) -> Bool {
  use section <- list.any([
    "dependencies", "dev_dependencies", "dev-dependencies",
  ])
  tom.get(project.toml, [section, package]) |> result.is_ok
}

const init_css = "assets/gleamfc.css"

const lustre_dev_tools = "lustre_dev_tools = \">= 2.4.0 and < 3.0.0\""

/// Adds the packages and the configuration to the text of `gleam.toml`. It adds
/// only what is missing, so a second call changes nothing. `is_new` is True for
/// a project with no code: the target then becomes JavaScript. `packages` has
/// the name and the versions of each dependency.
///
/// Each `gleam add` asks Hex about all packages again, and Hex permits only 100
/// requests in a minute. Thus, this function writes all packages, and Gleam
/// asks once.
pub fn configure(
  project: Project,
  toml: String,
  is_new: Bool,
  packages: List(#(String, String)),
) -> String {
  let has = fn(path) { tom.get(project.toml, path) |> result.is_ok }
  let toml = case is_new && !has(["target"]) {
    // Before the first section, a line belongs to the package.
    True ->
      case string.split_once(toml, "\nversion = ") {
        Ok(#(before, after)) -> {
          let #(version, rest) =
            string.split_once(after, "\n") |> result.unwrap(#(after, ""))
          before
          <> "\nversion = "
          <> version
          <> "\ntarget = \"javascript\"\n"
          <> rest
        }
        Error(Nil) -> "target = \"javascript\"\n" <> toml
      }
    False -> toml
  }
  let toml = {
    use toml, #(name, versions) <- list.fold(packages, toml)
    case has_dependency(project, name) {
      True -> toml
      False ->
        add_line(toml, "[dependencies]", name <> " = \"" <> versions <> "\"")
    }
  }
  let toml = case
    has_dependency(project, "lustre_dev_tools"),
    has(["dev-dependencies"])
  {
    True, _ -> toml
    False, True -> add_line(toml, "[dev-dependencies]", lustre_dev_tools)
    False, False -> add_line(toml, "[dev_dependencies]", lustre_dev_tools)
  }
  let sections = [
    #(["tools", "gleamfc"], "[tools.gleamfc]\ncss = \"" <> init_css <> "\"\n"),
    #(
      ["tools", "lustre", "html"],
      "[tools.lustre.html]\nstylesheets = [{ href = \"/gleamfc.css\" }]\n",
    ),
  ]
  use toml, #(path, section) <- list.fold(sections, toml)
  case has(path) {
    True -> toml
    False -> string.trim_end(toml) <> "\n\n" <> section
  }
}

/// Adds a line at the start of a section. If the section is missing, this makes
/// it.
fn add_line(toml: String, section: String, line: String) -> String {
  let is_section = fn(text) { string.trim(text) == section }
  case list.split_while(string.split(toml, "\n"), fn(l) { !is_section(l) }) {
    #(before, [header, ..after]) ->
      string.join(list.append(before, [header, line, ..after]), "\n")
    #(_, []) ->
      string.trim_end(toml) <> "\n\n" <> section <> "\n" <> line <> "\n"
  }
}

/// True if the page of Lustre Dev Tools has the CSS file of gleamfc.
pub fn links_css(project: Project) -> Bool {
  tom.get_array(project.toml, ["tools", "lustre", "html", "stylesheets"])
  |> result.unwrap([])
  |> string.inspect
  |> string.contains("gleamfc.css")
}
