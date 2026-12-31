//// Tests of the action that adds a missing message. A test plays
//// `gleam lsp`.

import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleamfc/compiler
import gleamfc/language_server/actions
import gleamfc/language_server/json_value.{type JsonValue}
import gleamfc/language_server/messages.{
  Change, Missing, Module, NewType, Script,
}
import gleamfc/language_server/positions.{Position, Range}

const message_module =
  "import app/issue.{type Issue}
import gleam/option

pub type Tab {
  Home
}

pub type Msg {
  Closed
}

pub fn update(model: Model, msg message: Msg) -> Model {
  let model = clean(model)
  case message {
    Closed -> model
  }
}

fn other(msg: Msg) {
  case msg {
    Closed -> 1
  }
}
"

fn with_script(code: String) -> String {
  "<p>a</p>\n\n<script>\n" <> code <> "\n</script>\n"
}

fn read(name: String) -> Result(String, Nil) {
  case name {
    "app/state" -> Ok(message_module)
    "app/other" -> Ok("pub type Msg {\n  Opened\n}\n")
    "app/issue" -> Ok("pub type Issue {\n  Issue\n}\n")
    _ -> Error(Nil)
  }
}

fn owner(script: String) -> Result(messages.Owner, Nil) {
  messages.owner(with_script(script), read)
}

fn state_module(alias: String) -> messages.Owner {
  Module(name: "app/state", alias:, source: message_module)
}

// THE PLACE OF THE TYPE -------------------------------------------------------

pub fn read_a_missing_message_test() {
  let at = Range(Position(1, 2), Position(1, 7))
  let missing = messages.missing(_, at)
  assert missing(
      "Unknown variable\n\nThe custom type variant constructor `Saved` is not in scope\nhere.",
    )
    == Ok(Missing(name: "Saved", module: None, at:))
  assert missing(
      "Unknown module value\n\nThe module `app/state` does not have a\n`Saved` value.",
    )
    == Ok(Missing(name: "Saved", module: Some("app/state"), at:))
  // This is a function.
  assert missing("The module `app/state` does not have a `saved` value.")
    == Error(Nil)
  assert missing("The type `Saved` is not defined or imported in this module.")
    == Error(Nil)
}

pub fn the_place_of_the_message_type_test() {
  assert messages.owner("<p>a</p>", read) == Ok(NewType)
  assert owner("import app/issue") == Ok(NewType)
  assert owner("pub type Msg {\n  Saved\n}") == Ok(Script)
  assert owner("import app/state.{Closed}") == Ok(state_module("state"))
  assert owner("import app/issue\nimport app/state as s")
    == Ok(state_module("s"))
  // It is not clear which type is correct.
  assert owner("import app/state\nimport app/other") == Error(Nil)
  // A type from a component file or from another package.
  assert owner("import ui/clicker.{type Msg}") == Error(Nil)
  assert owner("pub type Msg =\n  Int") == Error(Nil)
}

// THE QUESTION ----------------------------------------------------------------

/// The trial module for a component, and the text of the missing name in it.
fn trial(owner: messages.Owner, source: String) -> #(String, String) {
  let assert Ok(output) = compiler.compile(source, "a", "a")
  let assert Ok(#(before, _)) = string.split_once(output.module, "Saved")
  let start = positions.after(Position(0, 0), before)
  let at = Range(start, Position(..start, character: start.character + 5))
  let missing = [Missing(name: "Saved", module: None, at:)]
  let trial = messages.trial(owner, output.module, output.views, missing)
  let assert [Missing(at:, ..)] = trial.missing
  let assert Ok(line) =
    string.split(trial.module, "\n") |> list.drop(at.start.line) |> list.first
  #(trial.module, positions.part(line, at))
}

pub fn the_trial_module_has_the_type_of_the_messages_test() {
  let source = "<button on:click={Saved}>a</button>"
  let #(module, name) = trial(Script, source)
  assert string.contains(module, "() -> gleamfc_trial.Element(Msg) {")
  assert !string.contains(module, "type Msg")
  assert name == "Saved"
  let #(module, name) = trial(NewType, source)
  assert string.contains(module, "pub type Msg {")
  assert name == "Saved"
  let #(module, _) = trial(state_module("s"), source)
  assert string.contains(module, "-> gleamfc_trial.Element(s.Msg) {")
}

pub fn a_view_with_its_own_message_type_stays_test() {
  let source =
    "<b on:click={Saved}>a</b>\n{#view part(on_a: msg)}<b on:click={on_a}>a</b>{/view}"
  let #(module, _) = trial(Script, source)
  assert list.length(string.split(module, "gleamfc_trial.Element(Msg)")) == 2
}

// THE ANSWER ------------------------------------------------------------------

/// The actions of Gleam with some edits.
fn answer(type_: String, texts: List(String)) -> JsonValue {
  let edits =
    list.map(texts, fn(text) {
      json_value.Object([#("newText", json_value.String(text))])
    })
  let changes = json_value.Object([#("file:///a", json_value.Array(edits))])
  json_value.Array([
    json_value.Object([#("title", json_value.String("Convert to pipe"))]),
    json_value.Object([
      #("title", json_value.String("Generate `" <> type_ <> "` variant")),
      #("edit", json_value.Object([#("changes", changes)])),
    ]),
  ])
}

pub fn read_the_new_message_test() {
  let read = fn(text) {
    messages.variant(Script, "", "Saved", answer("Msg", [text]))
  }
  assert read("  Saved\n") == Ok("Saved")
  assert read("  Saved(id: Int, fn(String) -> option.Option(Tab))\n")
    == Ok("Saved(id: Int, fn(String) -> option.Option(Tab))")
  // Gleam does not know the type.
  assert read("  Saved(a)\n") == Error(Nil)
  assert read("  Saved(List(a))\n") == Error(Nil)
  // The name is for another type.
  assert messages.variant(Script, "", "Saved", answer("Tab", ["  Saved\n"]))
    == Error(Nil)
  assert messages.variant(Script, "", "Saved", json_value.Null) == Error(Nil)
}

pub fn the_types_of_a_message_in_another_module_test() {
  let source =
    with_script(
      "import app/issue.{type Issue, type Column} as i\nimport app/state.{type Tab} as s\nimport app/more.{type More}\nimport gleam/option.{type Option}",
    )
  let read = fn(text) {
    let answer = answer("s.Msg", [".{Saved}", "  Saved(" <> text <> ")\n"])
    messages.variant(state_module("s"), source, "Saved", answer)
  }
  assert read("Int, List(String)") == Ok("Saved(Int, List(String))")
  // The type is in the module of the message.
  assert read("Tab, s.Tab") == Ok("Saved(Tab, Tab)")
  // The module imports `type Issue`, but not `type Column`.
  assert read("i.Issue, Column") == Ok("Saved(Issue, issue.Column)")
  assert read("Option(Int)") == Ok("Saved(option.Option(Int))")
  // The module does not import `app/more`.
  assert read("More") == Error(Nil)
}

// THE CHANGE ------------------------------------------------------------------

/// The text of the component file and of the module after the change.
fn changed(
  owner: messages.Owner,
  source: String,
  variants: List(String),
  imported: List(String),
) -> Result(#(String, String), Nil) {
  use Change(component:, module:) <- result.map(messages.change(
    owner,
    source,
    variants,
    imported,
  ))
  #(actions.applied(source, component), actions.applied(message_module, module))
}

fn in_script(code: String, variants: List(String)) -> String {
  let assert Ok(#(text, _)) = changed(Script, with_script(code), variants, [])
  let assert Ok(#(_, text)) = string.split_once(text, "<script>\n")
  let assert Ok(#(text, _)) = string.split_once(text, "\n</script>")
  text
}

pub fn add_messages_to_the_script_test() {
  let code =
    "pub type Msg {
  // A comment with a }.
  Closed
}

pub fn update(model: Int, msg: Msg) -> Int {
  case msg {
    Closed -> 0
  }
}"
  assert in_script(code, ["Saved(String, fn(Int, Int) -> Int)", "Opened"])
    == "pub type Msg {
  // A comment with a }.
  Closed
  Saved(String, fn(Int, Int) -> Int)
  Opened
}

pub fn update(model: Int, msg: Msg) -> Int {
  case msg {
    Closed -> 0
    Saved(_, _) -> todo
    Opened -> todo
  }
}"
}

/// The new branches of an `update` with a `Model`.
fn new_branches(
  model: String,
  signature: String,
  variants: List(String),
) -> String {
  let code =
    model
    <> "\n\npub type Msg {\n  Closed\n}\n\npub fn update("
    <> signature
    <> " {\n  case msg {\n    Closed -> todo\n"
  let text = in_script(code <> "  }\n}", variants)
  let assert Ok(#(_, new)) = string.split_once(text, "    Closed -> todo\n")
  let assert Ok(#(new, _)) = string.split_once(new, "  }\n}")
  new
}

const model =
  "pub type Model {
  // The state (all of it).
  Model(
    draft: String,
    is_open: Bool,
    tags: List( String ),
    pair: #(Int, Int),
    model: String,
  )
}"

pub fn write_the_branch_for_a_new_value_test() {
  let new = new_branches(model, "model: Model, msg: Msg) -> Model", _)
  assert new(["DraftChanged(String)"])
    == "    DraftChanged(draft) -> Model(..model, draft:)\n"
  assert new(["DraftTyped(text: String)", "OpenToggled(Bool)"])
    == "    DraftTyped(draft) -> Model(..model, draft:)
    OpenToggled(is_open) -> Model(..model, is_open:)\n"
  assert new(["TagsPicked(List(String))", "PairChanged(#(Int, Int))"])
    == "    TagsPicked(tags) -> Model(..model, tags:)
    PairChanged(pair) -> Model(..model, pair:)\n"
}

pub fn a_branch_that_the_person_must_write_test() {
  let new = new_branches(model, "model: Model, msg: Msg) -> Model", _)
  // The type or the name is different.
  assert new(["DraftChanged(Int)"]) == "    DraftChanged(_) -> todo\n"
  assert new(["TitleChanged(String)"]) == "    TitleChanged(_) -> todo\n"
  // The verb tells about something else than a new value.
  assert new(["DraftRemoved(String)"]) == "    DraftRemoved(_) -> todo\n"
  assert new(["Changed(String)"]) == "    Changed(_) -> todo\n"
  assert new(["DraftChanged"]) == "    DraftChanged -> todo\n"
  assert new(["DraftChanged(Int, String)"])
    == "    DraftChanged(_, _) -> todo\n"
  // The name hides the model.
  assert new(["ModelChanged(String)"]) == "    ModelChanged(_) -> todo\n"
  // It is not clear which constructor the model has.
  let two =
    "pub type Model {\n  Loading(draft: String)\n  Ready(draft: String)\n}"
  let new = new_branches(two, "model: Model, msg: Msg) -> Model", _)
  assert new(["DraftChanged(String)"]) == "    DraftChanged(_) -> todo\n"
  let new = new_branches(
    "import a.{type Model}",
    "model: Model, msg: Msg) -> Model",
    _,
  )
  assert new(["DraftChanged(String)"]) == "    DraftChanged(_) -> todo\n"
}

pub fn a_new_value_and_an_effect_test() {
  let new = fn(import_, result) {
    new_branches(
      import_ <> "\n" <> model,
      "with state: Model, msg: Msg) -> " <> result,
      ["DraftChanged(String)"],
    )
  }
  let with_effect =
    "    DraftChanged(draft) -> #(Model(..state, draft:), effect.none())\n"
  assert new("import lustre/effect.{type Effect}", "#(Model, Effect(Msg))")
    == with_effect
  assert new("import lustre/effect", "#(\n  Model,\n  effect.Effect(Msg),\n)")
    == with_effect
  assert new("import lustre/effect", "#(Model, Int)")
    == "    DraftChanged(_) -> todo\n"
  assert new("", "#(Model, Effect(Msg))") == "    DraftChanged(_) -> todo\n"
}

pub fn a_long_branch_test() {
  let name = "description_of_the_first_task"
  let model = "pub type Model {\n  Model(" <> name <> ": String)\n}"
  assert new_branches(model, "model: Model, msg: Msg) -> Model", [
      "DescriptionOfTheFirstTaskChanged(String)",
    ])
    == "    DescriptionOfTheFirstTaskChanged("
    <> name
    <> ") ->\n      Model(..model, "
    <> name
    <> ":)\n"
}

pub fn an_update_that_needs_no_new_branch_test() {
  let only_type = fn(update) {
    let code = "pub type Msg {\n  Closed\n}\n" <> update
    in_script(code, ["Saved"])
    == "pub type Msg {\n  Closed\n  Saved\n}\n" <> update
  }
  assert only_type("")
  let update = fn(body) {
    "pub fn update(model: Int, msg: Msg) -> Int {\n" <> body <> "\n}"
  }
  // Gleam never uses a branch after these.
  assert only_type(update("  case msg {\n    _ -> model\n  }"))
  assert only_type(update("  case msg {\n    other -> f(other)\n  }"))
  // The branch is there already.
  assert only_type(update("  case msg {\n    Saved -> model\n  }"))
  assert only_type(update("  case msg {\n    Saved | Closed -> model\n  }"))
  // Another function has the `case`.
  assert only_type(
    update("  f(model, msg)")
    <> "\n\nfn f(model: Int, msg: Msg) -> Int {\n  case msg {\n    Closed -> 0\n  }\n}",
  )
}

pub fn a_type_in_one_line_test() {
  assert in_script("pub type Msg { Closed }", ["Saved"])
    == "pub type Msg { Closed \n  Saved\n}"
}

pub fn add_the_message_type_test() {
  assert changed(NewType, "<b>a</b>", ["Saved", "Named(String)"], ["Saved"])
    |> result.map(fn(texts) { texts.0 })
    == Ok(
      "<script>\npub type Msg {\n  Saved\n  Named(String)\n}\n</script>\n\n<b>a</b>",
    )
}

pub fn add_the_message_type_and_update_test() {
  let new = fn(script) {
    let assert Ok(#(text, _)) =
      changed(
        NewType,
        with_script(script),
        ["DraftChanged(String)", "Added"],
        [],
      )
    let assert Ok(#(_, new)) = string.split_once(text, script)
    string.replace(new, "\n</script>\n", "")
  }
  let new_type = "\n\npub type Msg {\n  DraftChanged(String)\n  Added\n}"
  let model = "pub type Model {\n  Model(draft: String)\n}"
  assert new(model) == new_type <> "

pub fn update(model: Model, msg: Msg) -> Model {
  case msg {
    DraftChanged(draft) -> Model(..model, draft:)
    Added -> todo
  }
}"
  assert new("const a = 1") == new_type
  assert new(model <> "\n\nfn update() {\n  1\n}") == new_type
}

pub fn add_messages_to_another_module_test() {
  let source = with_script("import app/state.{Closed}")
  let assert Ok(#(component, module)) =
    changed(state_module("state"), source, ["Saved(Tab)", "Opened"], ["Saved"])
  assert component == with_script("import app/state.{Closed, Saved}")
  assert string.contains(module, "  Closed\n  Saved(Tab)\n  Opened\n}")
  // Only `update` gets the branches.
  assert string.contains(
    module,
    "    Closed -> model\n    Saved(_) -> todo\n    Opened -> todo\n  }",
  )
  assert string.contains(module, "    Closed -> 1\n  }")
  // The markup uses `state.Opened`.
  let assert Ok(#(component, _)) =
    changed(state_module("state"), source, ["Opened"], [])
  assert component == source
}
