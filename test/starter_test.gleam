import gleam/list
import gleam/string
import gleamfc/compiler
import gleamfc/starter.{
  type Starter, Blocked, Keep, OnePage, Ready, Router, Write,
}

const main = "src/my_app.gleam"

const app = "src/my_app/app.gleamfc"

const app_test = "test/my_app/app_test.gleam"

const new_main =
  "import gleam/io

pub fn main() -> Nil {
  io.println(\"Hello from my_app!\")
}
"

/// The plan for a project with these files.
fn plan(starter: Starter, files: List(#(String, String))) -> starter.Plan {
  starter.plan("my_app", starter, list.key_find(files, _))
}

fn files(starter: Starter) -> List(#(String, String)) {
  starter.files("my_app", starter)
}

/// Changes one file, as a user does.
fn change(files: List(#(String, String)), path: String) {
  let assert Ok(content) = list.key_find(files, path)
  list.key_set(files, path, content <> "\n")
}

pub fn a_new_project_gets_all_files_test() {
  use starter <- list.each([OnePage, Router])
  assert plan(starter, [#(main, new_main)]) == Write(files(starter))
  assert plan(starter, []) == Write(files(starter))
}

pub fn a_second_init_writes_nothing_test() {
  use starter <- list.each([OnePage, Router])
  assert plan(starter, files(starter)) == Ready
  // The user changed a component.
  assert plan(starter, change(files(starter), app)) == Ready
  // The user deleted the test.
  let assert Ok(#(_, files)) = list.key_pop(files(starter), app_test)
  assert plan(starter, files) == Ready
}

pub fn the_main_module_of_the_user_stays_test() {
  use starter <- list.each([OnePage, Router])
  assert plan(starter, change(files(starter), main)) == Keep(main)
}

pub fn init_continues_after_a_stop_test() {
  use starter <- list.each([OnePage, Router])
  // The first init wrote all files but not the main module.
  let written = list.key_set(files(starter), main, new_main)
  assert plan(starter, written) == Write(files(starter))
}

pub fn one_page_becomes_a_router_test() {
  assert plan(Router, files(OnePage)) == Write(files(Router))
  // Without the option, the router stays.
  assert plan(OnePage, files(Router)) == Ready
}

pub fn the_router_does_not_replace_the_code_of_the_user_test() {
  assert plan(Router, change(files(OnePage), app)) == Blocked([app])
  assert plan(Router, change(files(OnePage), main)) == Blocked([main])
  assert plan(Router, change(files(OnePage), app_test)) == Blocked([app_test])
  assert plan(Router, [#(main, new_main <> "\nfn helper() {\n  1\n}\n")])
    == Blocked([main])
}

pub fn a_component_without_a_main_module_stays_test() {
  let mine = #(app, "<p>Mine</p>")
  // The test of init is not for this component.
  let assert Write([#(path, _)]) = plan(OnePage, [mine])
  assert path == main
}

pub fn a_test_of_the_user_stays_test() {
  let assert Write(files) = plan(OnePage, [#(app_test, "// Mine\n")])
  assert list.map(files, fn(file) { file.0 }) == [app, main]
}

pub fn the_components_compile_without_a_warning_test() {
  use starter <- list.each([OnePage, Router])
  use #(path, source) <- list.each(files(starter))
  case string.ends_with(path, ".gleamfc") {
    False -> Nil
    True -> {
      let assert Ok(output) =
        compiler.compile(source:, path:, module_name: "my_app/app")
      assert output.warnings == []
    }
  }
}

/// `gleam new` adds `gleam format --check` to the project.
pub fn the_imports_are_in_the_order_of_gleam_format_test() {
  use name <- list.each(["a", "gleamy", "lustrous", "my_app", "zoo"])
  use starter <- list.each([OnePage, Router])
  use #(_, source) <- list.each(starter.files(name, starter))
  let imports =
    string.split(source, "\n") |> list.filter(string.starts_with(_, "import "))
  assert list.sort(imports, string.compare) == imports
}
