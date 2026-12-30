//// The files of a new project that `gleamfc init` writes. The functions here
//// only read and make text.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string

pub type Starter {
  /// One page with a counter.
  OnePage
  /// Two pages with their own addresses, and a page for a wrong address.
  Router
}

/// What `init` must do with the files.
pub type Plan {
  /// The project is new. Write each path with its content, in this order.
  Write(files: List(#(String, String)))
  /// The project has the files already.
  Ready
  /// The main module has the code of the user, so the files are not necessary.
  Keep(main: String)
  /// The files of the router cannot go into this project, because the files in
  /// `paths` have the code of the user.
  Blocked(paths: List(String))
}

/// Finds what to do in the project `name`. `read` gives the text of a file.
pub fn plan(
  name: String,
  starter: Starter,
  read: fn(String) -> Result(String, Nil),
) -> Plan {
  let main = main_path(name)
  let starts = fn(starter) { read(main) == Ok(main_module(name, starter)) }
  use <- bool.guard(starts(Router) || starts(starter), Ready)
  // A project with one page can become a project with a router, as long as the
  // user did not change its files.
  let ours = list.append(files(name, OnePage), files(name, starter))
  let is_free = fn(path) {
    case read(path) {
      Error(Nil) -> True
      Ok(source) if path == main ->
        is_new_main(name, source) || list.contains(ours, #(path, source))
      Ok(source) -> list.contains(ours, #(path, source))
    }
  }
  let #(free, used) =
    list.partition(files(name, starter), fn(file) { is_free(file.0) })
  let has_router = read(route_path(name)) |> result.is_ok
  case starter, is_free(main), used {
    _, True, [] -> Write(free)
    // The test is for the first component, not for the one of the user.
    OnePage, True, _ ->
      Write(list.filter(free, fn(file) { file.0 != test_path(name) }))
    OnePage, False, _ -> Keep(main)
    Router, False, _ if has_router -> Keep(main)
    Router, _, _ -> Blocked(list.map(used, fn(file) { file.0 }))
  }
}

/// The name and the versions of each package that the files need.
pub fn packages(starter: Starter) -> List(#(String, String)) {
  let lustre = #("lustre", ">= 5.8.0 and < 6.0.0")
  case starter {
    OnePage -> [lustre]
    Router -> [lustre, #("modem", ">= 2.1.3 and < 3.0.0")]
  }
}

/// The path and the content of each file. The main module is the last one, so a
/// second `init` can continue if the first one stops too early.
pub fn files(name: String, starter: Starter) -> List(#(String, String)) {
  let main = #(main_path(name), main_module(name, starter))
  let in = fn(path) { "src/" <> name <> "/" <> path }
  case starter {
    OnePage -> [
      #(in("app.gleamfc"), counter),
      #(test_path(name), counter_test(name)),
      main,
    ]
    Router -> [
      #(route_path(name), route(name)),
      #(in("pages/home.gleamfc"), home),
      #(in("pages/about.gleamfc"), about(name)),
      #(in("app.gleamfc"), app(name)),
      #(test_path(name), app_test(name)),
      main,
    ]
  }
}

fn main_path(name: String) -> String {
  "src/" <> name <> ".gleam"
}

fn route_path(name: String) -> String {
  "src/" <> name <> "/route.gleam"
}

fn test_path(name: String) -> String {
  "test/" <> name <> "/app_test.gleam"
}

/// True for the main module that `gleam new` writes.
fn is_new_main(name: String, source: String) -> Bool {
  let lines =
    string.split(source, "\n")
    |> list.map(string.trim)
    |> list.filter(fn(line) { line != "" })
  let hello = "io.println(\"Hello from " <> name <> "!\")"
  list.length(lines) <= 4 && list.contains(lines, hello)
}

fn main_module(name: String, starter: Starter) -> String {
  let start = case starter {
    OnePage -> "simple"
    Router -> "application"
  }
  imports([name <> "/app", "lustre"]) <> "
pub fn main() -> Nil {
  let app = lustre." <> start <> "(app.init, app.update, app.view)
  let assert Ok(_) = lustre.start(app, \"#app\", Nil)
  Nil
}
"
}

/// The imports in the order of `gleam format`. It depends on the name of the
/// project.
fn imports(modules: List(String)) -> String {
  list.sort(modules, string.compare)
  |> list.map(fn(module) { "import " <> module <> "\n" })
  |> string.concat
}

/// The component of the project with one page.
const counter =
  "<!-- The first component. Change it, and the browser shows the change. -->
<script args=\"count: Int\">
import gleam/int

pub type Msg {
  Pressed
  ResetPressed
}

pub fn init(_flags: Nil) -> Int {
  0
}

pub fn update(count: Int, msg: Msg) -> Int {
  case msg {
    Pressed -> count + 1
    ResetPressed -> 0
  }
}
</script>

<main>
  <h1>Hello from gleamfc</h1>
  <button on:click={Pressed}>Count: {int.to_string(count)}</button>
  {#if count > 0}
    <button class=\"quiet\" on:click={ResetPressed}>Reset</button>
  {/if}
</main>

<style>
main {
  max-width: 480px;
  margin: 64px auto;
  padding: 0 16px;
  font: 16px/1.5 system-ui, sans-serif;
  text-align: center;
}

button {
  min-height: 44px;
  margin: 4px;
  padding: 0 24px;
  border: 1px solid #176b43;
  border-radius: 8px;
  background: #176b43;
  color: white;
  font: inherit;
  cursor: pointer;
}

.quiet { background: white; color: #176b43; }
</style>
"

/// The test of the first component. `gleam build` also compiles the tests, so
/// this one uses only the parts of the app that the main module uses. Then a
/// change of the app gives no type error here.
fn counter_test(name: String) -> String {
  test_imports([name <> "/app"]) <> "
/// Runs with `gleam test`. If you change the app, change this test too.
pub fn the_button_counts_test() {
  let button = query.element(matching: query.tag(\"button\"))
  lustre.simple(app.init, app.update, app.view)
  |> simulate.start(Nil)
  |> see(\"Count: 0\")
  |> simulate.click(on: button)
  |> see(\"Count: 1\")
}
" <> see
}

fn test_imports(modules: List(String)) -> String {
  imports([
    "lustre",
    "lustre/dev/query",
    "lustre/dev/simulate.{type Simulation}",
    ..modules
  ])
}

const see =
  "
/// Makes sure that an element of the page has exactly this text.
fn see(page: Simulation(model, msg), text: String) -> Simulation(model, msg) {
  let is_visible =
    query.has(in: simulate.view(page), matching: query.text(text))
  assert is_visible as { \"The page does not show: \" <> text }
  page
}
"

/// The pages and their addresses, in the project with a router.
fn route(name: String) -> String {
  "//// The pages of the app and their addresses.

import gleam/uri.{type Uri}

/// To add a page, add it here and in the three functions. Then Gleam tells you
/// to add it to `app.gleamfc`.
pub type Page {
  Home
  About
  NotFound
}

/// The page at an address.
pub fn from_uri(address: Uri) -> Page {
  case uri.path_segments(address.path) {
    [] -> Home
    [\"about\"] -> About
    _ -> NotFound
  }
}

/// The address of a page.
pub fn href(page: Page) -> String {
  case page {
    Home -> \"/\"
    About -> \"/about\"
    NotFound -> \"/not-found\"
  }
}

/// The title of a page in the tab of the browser.
pub fn title(page: Page) -> String {
  case page {
    Home -> \"" <> name <> "\"
    About -> \"About - " <> name <> "\"
    NotFound -> \"Page not found - " <> name <> "\"
  }
}
"
}

const home =
  "<!-- The app keeps the count, so the number stays when you open a different page. -->
<script args=\"count: Int, on_press: msg\">
import gleam/int
</script>

<h1>Hello from gleamfc</h1>
<button on:click={on_press}>Count: {int.to_string(count)}</button>

<style>
button {
  min-height: 44px;
  padding: 0 24px;
  border: 0;
  border-radius: 8px;
  background: #176b43;
  color: white;
  font: inherit;
  cursor: pointer;
}
</style>
"

fn about(name: String) -> String {
  "<h1>About</h1>
<p>The text of this page is in <code>src/" <> name <> "/pages/about.gleamfc</code>.</p>
"
}

fn app(name: String) -> String {
  "<!-- The parts that all pages share, and the choice of the page. -->
<script args=\"model: Model\">
" <> imports([
    "gleam/result",
    "gleamfc/document",
    "lustre/effect.{type Effect}",
    "modem",
    name <> "/pages/about",
    name <> "/pages/home",
    name <> "/route.{type Page, About, Home, NotFound}",
  ]) <> "
pub type Model {
  Model(page: Page, count: Int)
}

pub type Msg {
  PageOpened(Page)
  Pressed
}

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  let page =
    modem.initial_uri() |> result.map(route.from_uri) |> result.unwrap(Home)
  // A click on a link sends a message, and the browser does not load the page
  // again.
  let links = modem.init(fn(address) { PageOpened(route.from_uri(address)) })
  #(Model(page:, count: 0), effect.batch([links, show_title(page)]))
}

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    // A link to a part of the same page.
    PageOpened(page) if page == model.page -> #(model, effect.none())
    PageOpened(page) -> #(
      Model(..model, page:),
      // The focus tells a screen reader about the new page, and the Tab key
      // continues there.
      effect.batch([show_title(page), document.focus(\"page\")]),
    )
    Pressed -> #(Model(..model, count: model.count + 1), effect.none())
  }
}

fn show_title(page: Page) -> Effect(Msg) {
  document.set_title(route.title(page))
}
</script>

<div class=\"site\">
  <nav aria-label=\"Main\">
    <.link to={Home} current={model.page} text=\"Home\" />
    <.link to={About} current={model.page} text=\"About\" />
  </nav>
  <main id=\"page\" aria-label={route.title(model.page)}>
    {#case model.page}
      {:is Home}
        <home.view count={model.count} on_press={Pressed} />
      {:is About}
        <about.view />
      {:is NotFound}
        <h1>Page not found</h1>
        <p><a href={route.href(Home)}>Go to the home page</a></p>
    {/case}
  </main>
</div>

{#view link(to: Page, current: Page, text: String)}
  <a href={route.href(to)} {#if to == current}aria-current=\"page\"{/if}>{text}</a>
{/view}

<style>
.site {
  max-width: 480px;
  margin: 0 auto;
  padding: 16px;
  font: 16px/1.5 system-ui, sans-serif;
}

nav {
  display: flex;
  gap: 8px;
  margin-bottom: 48px;
}

nav a {
  padding: 12px;
  border-radius: 8px;
  color: #176b43;
}

nav a[aria-current] { background: #e3f1e9; text-decoration: none; }

main { text-align: center; }

main:focus { outline: none; }
</style>
"
}

fn app_test(name: String) -> String {
  test_imports([name <> "/app", name <> "/route"]) <> "
/// Runs with `gleam test`. If you change the app, change this test too.
pub fn the_count_stays_on_a_different_page_test() {
  let button = query.element(matching: query.tag(\"button\"))
  lustre.application(app.init, app.update, app.view)
  |> simulate.start(Nil)
  |> see(\"Count: 0\")
  |> simulate.click(on: button)
  // A simulation has no addresses, so the test sends the message of a link.
  |> simulate.message(app.PageOpened(route.NotFound))
  |> see(\"Page not found\")
  |> simulate.message(app.PageOpened(route.Home))
  |> see(\"Count: 1\")
}
" <> see
}
