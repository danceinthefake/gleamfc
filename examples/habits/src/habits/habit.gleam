//// A habit and the days when the person did it. A day is the number of days
//// since 1 January 1970.

import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/json.{type Json}
import gleam/list
import gleam/set.{type Set}

pub type Habit {
  Habit(id: Int, name: String, days: Set(Int))
}

/// Adds a habit with a new ID to the end of the list.
pub fn add(habits: List(Habit), name: String) -> List(Habit) {
  let last = list.fold(habits, 0, fn(last, habit) { int.max(last, habit.id) })
  list.append(habits, [Habit(id: last + 1, name:, days: set.new())])
}

pub fn change(
  habits: List(Habit),
  id: Int,
  with update: fn(Habit) -> Habit,
) -> List(Habit) {
  list.map(habits, fn(habit) {
    case habit.id == id {
      True -> update(habit)
      False -> habit
    }
  })
}

pub fn toggle(habit: Habit, day: Int) -> Habit {
  let days = case set.contains(habit.days, day) {
    True -> set.delete(habit.days, day)
    False -> set.insert(habit.days, day)
  }
  Habit(..habit, days:)
}

pub fn is_done(habit: Habit, day: Int) -> Bool {
  set.contains(habit.days, day)
}

/// The number of days in a row until today. A habit that is not done today is
/// still in its row until the day ends.
pub fn streak(habit: Habit, today: Int) -> Int {
  case is_done(habit, today) {
    True -> 1 + count_back(habit, today - 1, 0)
    False -> count_back(habit, today - 1, 0)
  }
}

fn count_back(habit: Habit, day: Int, count: Int) -> Int {
  case is_done(habit, day) {
    True -> count_back(habit, day - 1, count + 1)
    False -> count
  }
}

/// Moves the habit `id` to the place of the habit `target`.
pub fn move(habits: List(Habit), id: Int, to target: Int) -> List(Habit) {
  let #(before, after) = list.split_while(habits, fn(h) { h.id != target })
  let is_down = list.any(before, fn(habit) { habit.id == id })
  let #(moved, others) = list.partition(habits, fn(h) { h.id == id })
  case after, id == target {
    [], _ | _, True -> habits
    _, False ->
      list.flat_map(others, fn(habit) {
        case habit.id == target, is_down {
          True, True -> [habit, ..moved]
          True, False -> list.append(moved, [habit])
          False, _ -> [habit]
        }
      })
  }
}

pub fn to_json(habits: List(Habit)) -> Json {
  use habit <- json.array(habits)
  json.object([
    #("id", json.int(habit.id)),
    #("name", json.string(habit.name)),
    #("days", habit.days |> set.to_list |> json.array(json.int)),
  ])
}

pub fn decoder() -> Decoder(List(Habit)) {
  decode.list({
    use id <- decode.field("id", decode.int)
    use name <- decode.field("name", decode.string)
    use days <- decode.field("days", decode.list(decode.int))
    decode.success(Habit(id:, name:, days: set.from_list(days)))
  })
}
