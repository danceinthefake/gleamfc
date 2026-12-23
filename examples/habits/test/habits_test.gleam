import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/set
import gleam/string
import gleeunit
import habits/app
import habits/habit.{type Habit, Habit}
import habits/state.{type Model, Model}
import lustre/element

pub fn main() -> Nil {
  gleeunit.main()
}

fn new(days: List(Int)) -> Habit {
  Habit(id: 1, name: "Read", days: set.from_list(days))
}

fn send(model: Model, messages: List(state.Msg)) -> Model {
  use model, message <- list.fold(messages, model)
  state.update(model, message).0
}

fn start(names: List(String)) -> Model {
  let habits = list.fold(names, [], habit.add)
  let saved = habit.to_json(habits) |> json.to_string
  state.init(#(20_000, Ok(saved))).0
}

fn names(model: Model) -> String {
  model.habits |> list.map(fn(habit) { habit.name }) |> string.join(" ")
}

pub fn streak_test() {
  assert habit.streak(new([]), 10) == 0
  assert habit.streak(new([10]), 10) == 1
  assert habit.streak(new([7, 9, 10]), 10) == 2
  // Today is not done yet, so the row does not end.
  assert habit.streak(new([8, 9]), 10) == 2
  assert habit.streak(new([7, 8]), 10) == 0
}

pub fn move_test() {
  let model = start(["a", "b", "c", "d"])
  let move = fn(id, target) {
    names(Model(..model, habits: habit.move(model.habits, id, to: target)))
  }
  assert move(1, 3) == "b c a d"
  assert move(4, 2) == "a d b c"
  assert move(2, 2) == "a b c d"
  assert move(2, 9) == "a b c d"
  assert names(send(model, [state.MovePressed(1, -1)])) == "a b c d"
  assert names(send(model, [state.MovePressed(1, 1)])) == "b a c d"
}

pub fn the_saved_text_gives_the_same_habits_test() {
  let habits = [new([3, 5]), Habit(id: 4, name: "\"Run\" ✓", days: set.new())]
  let text = habit.to_json(habits) |> json.to_string
  assert json.parse(text, habit.decoder()) == Ok(habits)
}

pub fn remove_and_undo_test() {
  let model = start(["a", "b"])
  let removed = send(model, [state.RemovePressed(1)])
  assert names(removed) == "b"
  assert names(send(removed, [state.UndoPressed])) == "a b"
}

pub fn an_empty_name_is_not_added_test() {
  let model = start([])
  assert send(model, [state.DraftTyped("  "), state.AddPressed]).habits == []
}

pub fn text_that_is_not_readable_shows_a_problem_test() {
  let model = state.init(#(20_000, Ok("{"))).0
  assert model.problem == Some(state.NotReadable)
  assert app.view(model)
    |> element.to_string
    |> string.contains("cannot read the saved habits")
  assert state.init(#(20_000, Error(Nil))).0.problem == None
}
