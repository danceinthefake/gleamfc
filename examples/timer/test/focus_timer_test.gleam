import gleam/list
import gleam/string
import gleeunit
import lustre/dev/query
import lustre/dev/simulate
import lustre/element
import timer/app
import timer/clock
import timer/state.{
  type Model, ClockFinished, Focus, KindPressed, LengthChanged, LongBreak,
  RemovePressed, ShortBreak, TaskTyped,
}

pub fn main() -> Nil {
  gleeunit.main()
}

fn send(messages: List(state.Msg)) -> Model {
  use model, message <- list.fold(messages, state.init(Nil).0)
  state.update(model, message).0
}

pub fn the_fourth_break_is_long_test() {
  let round = [ClockFinished, ClockFinished]
  assert send([ClockFinished]).kind == ShortBreak
  assert send(round).kind == Focus
  let three = list.flatten([round, round, round])
  assert send(list.append(three, [ClockFinished])).kind == LongBreak
}

pub fn a_finished_break_is_not_in_the_list_test() {
  let model = send([TaskTyped("Read"), ClockFinished, ClockFinished])
  assert list.map(model.done, fn(session) { session.task }) == ["Read"]
  assert state.total(model) == 25
  let assert [session] = model.done
  assert state.update(model, RemovePressed(session.id)).0.done == []
}

pub fn each_new_clock_has_a_new_round_test() {
  assert send([KindPressed(Focus), KindPressed(Focus)]).round == 2
}

pub fn a_length_is_a_number_of_minutes_test() {
  let length = fn(text) { send([LengthChanged(Focus, text)]).focus }
  assert length("40") == 40
  assert length("0") == 1
  assert length("900") == 90
  assert length("") == 25
}

pub fn time_text_test() {
  assert clock.time_text(0) == "00:00"
  // A part of a second counts as a second, so the clock ends at 00:00.
  assert clock.time_text(1) == "00:01"
  assert clock.time_text(1_500_000) == "25:00"
}

pub fn the_clock_runs_test() {
  let page =
    simulate.start(clock.component(), Nil)
    |> simulate.message(clock.MinutesChanged(25))
    |> simulate.message(clock.Started(now: 0))
    |> simulate.message(clock.Ticked(end: 1_500_000, now: 60_000))
  assert query.has(in: simulate.view(page), matching: query.text("24:00"))
}

pub fn a_page_from_a_server_shows_the_clock_test() {
  let html = element.to_string(app.view(state.init(Nil).0))
  assert string.contains(html, "<template shadowrootmode=\"open\">")
  assert string.contains(html, "Start")
}
