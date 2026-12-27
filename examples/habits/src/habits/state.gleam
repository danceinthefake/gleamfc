//// The state of the app. It has no markup.

import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/document
import habits/browser
import habits/habit.{type Habit, Habit}
import lustre/effect.{type Effect}

pub type Model {
  Model(
    today: Int,
    /// The number of weeks before this one.
    weeks_back: Int,
    habits: List(Habit),
    /// The name in the field for a new habit.
    draft: String,
    is_editing: Bool,
    /// The habit that the person drags.
    dragged: Option(Int),
    /// The list before the last habit was removed, and the name of the habit.
    removed: Option(#(String, List(Habit))),
    has_help: Bool,
    problem: Option(Problem),
  )
}

pub type Problem {
  NotSaved
  /// The saved text is not a list of habits. A copy of it stays.
  NotReadable
}

pub type Msg {
  DayPressed(id: Int, day: Int)
  DraftTyped(String)
  AddPressed
  EditPressed
  NameTyped(id: Int, name: String)
  MovePressed(id: Int, step: Int)
  DragStarted(id: Int)
  DraggedOver(id: Int)
  DragEnded
  RemovePressed(id: Int)
  UndoPressed
  WeekPressed(step: Int)
  HelpToggled(Bool)
  KeyPressed(String)
  DayChanged(Int)
  OtherTabSaved(String)
  Saved(Bool)
}

const storage_key = "gleamfc-habits"

const number_keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9"]

/// `today` is the day now, and `saved` is the text from the storage.
pub fn init(flags: #(Int, Result(String, Nil))) -> #(Model, Effect(Msg)) {
  let #(today, saved) = flags
  let #(habits, problem, copy) = case saved {
    Error(Nil) -> #([], None, effect.none())
    Ok(text) ->
      case json.parse(text, habit.decoder()) {
        Ok(habits) -> #(habits, None, effect.none())
        Error(_) -> #(
          [],
          Some(NotReadable),
          browser.save(storage_key <> "-copy", text, Saved),
        )
      }
  }
  let model =
    Model(
      today:,
      weeks_back: 0,
      habits:,
      draft: "",
      is_editing: False,
      dragged: None,
      removed: None,
      has_help: False,
      problem:,
    )
  let keys = ["n", "e", "u", "?", "ArrowLeft", "ArrowRight", ..number_keys]
  let effects = [
    copy,
    browser.on_new_day(DayChanged),
    browser.on_key(keys, KeyPressed),
    browser.on_save(storage_key, OtherTabSaved),
  ]
  #(model, effect.batch(effects))
}

pub fn load() -> Result(String, Nil) {
  browser.load(storage_key)
}

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    DayPressed(id:, day:) ->
      model.habits |> habit.change(id, habit.toggle(_, day)) |> save(model, _)

    DraftTyped(draft) -> #(Model(..model, draft:), effect.none())
    AddPressed ->
      case string.trim(model.draft) {
        "" -> #(Model(..model, draft: ""), document.focus("new-habit"))
        name -> Model(..model, draft: "") |> save(habit.add(model.habits, name))
      }

    EditPressed -> {
      let model = Model(..model, is_editing: !model.is_editing, removed: None)
      // An empty name is possible only while the person types.
      model.habits
      |> list.map(fn(habit) {
        case string.trim(habit.name) {
          "" -> Habit(..habit, name: "No name")
          name -> Habit(..habit, name:)
        }
      })
      |> save(model, _)
    }
    NameTyped(id:, name:) ->
      model.habits
      |> habit.change(id, fn(habit) { Habit(..habit, name:) })
      |> save(model, _)
    MovePressed(id:, step:) ->
      case neighbor(model.habits, id, step) {
        Ok(target) -> save(model, habit.move(model.habits, id, to: target))
        Error(Nil) -> #(model, effect.none())
      }
    DragStarted(id:) -> #(Model(..model, dragged: Some(id)), effect.none())
    DraggedOver(id: target) ->
      case model.dragged {
        Some(id) if id != target ->
          save(model, habit.move(model.habits, id, to: target))
        _ -> #(model, effect.none())
      }
    DragEnded -> #(Model(..model, dragged: None), effect.none())

    RemovePressed(id:) -> {
      let #(removed, habits) =
        list.partition(model.habits, fn(h) { h.id == id })
      let name = list.first(removed) |> result.map(fn(h) { h.name })
      Model(..model, removed: Some(#(result.unwrap(name, ""), model.habits)))
      |> save(habits)
    }
    UndoPressed ->
      case model.removed {
        Some(#(_, habits)) -> Model(..model, removed: None) |> save(habits)
        None -> #(model, effect.none())
      }

    WeekPressed(step:) -> {
      let weeks_back = int.max(model.weeks_back + step, 0)
      #(Model(..model, weeks_back:), effect.none())
    }
    HelpToggled(has_help) -> #(Model(..model, has_help:), effect.none())
    KeyPressed(key) -> press(model, key)
    DayChanged(today) -> #(Model(..model, today:), effect.none())
    OtherTabSaved(text) ->
      case json.parse(text, habit.decoder()) {
        Ok(habits) -> #(Model(..model, habits:), effect.none())
        Error(_) -> #(model, effect.none())
      }
    Saved(True) -> #(model, effect.none())
    Saved(False) -> #(Model(..model, problem: Some(NotSaved)), effect.none())
  }
}

fn press(model: Model, key: String) -> #(Model, Effect(Msg)) {
  case key {
    "n" -> #(model, document.focus("new-habit"))
    "e" -> update(model, EditPressed)
    "u" -> update(model, UndoPressed)
    "?" -> #(Model(..model, has_help: !model.has_help), effect.none())
    "ArrowLeft" -> update(model, WeekPressed(1))
    "ArrowRight" -> update(model, WeekPressed(-1))
    _ -> {
      let habit = {
        use number <- result.try(int.parse(key))
        model.habits |> list.drop(number - 1) |> list.first
      }
      case habit {
        Ok(habit) -> update(model, DayPressed(habit.id, model.today))
        Error(Nil) -> #(model, effect.none())
      }
    }
  }
}

fn save(model: Model, habits: List(Habit)) -> #(Model, Effect(Msg)) {
  let text = habit.to_json(habits) |> json.to_string
  #(Model(..model, habits:), browser.save(storage_key, text, Saved))
}

/// The habit that is `step` places after the habit `id`.
fn neighbor(habits: List(Habit), id: Int, step: Int) -> Result(Int, Nil) {
  let ids = list.map(habits, fn(habit) { habit.id })
  let ids = case step > 0 {
    True -> ids
    False -> list.reverse(ids)
  }
  case list.drop_while(ids, fn(other) { other != id }) {
    [_, next, ..] -> Ok(next)
    _ -> Error(Nil)
  }
}

/// The seven days that the page shows, with the last day at the end.
pub fn days(model: Model) -> List(Int) {
  let last = model.today - 7 * model.weeks_back
  list.map([6, 5, 4, 3, 2, 1, 0], fn(before) { last - before })
}
