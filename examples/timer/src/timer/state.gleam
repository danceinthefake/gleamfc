//// The state of the app: the kind of the session, the lengths, and the
//// sessions that are done. The clock has its own state.

import gleam/int
import gleam/list
import gleam/result
import lustre/effect.{type Effect}
import timer/browser

pub type Kind {
  Focus
  ShortBreak
  LongBreak
}

pub type Session {
  Session(id: Int, task: String, minutes: Int)
}

pub type Model {
  Model(
    kind: Kind,
    /// The number of clocks before this one. A new clock starts at zero.
    round: Int,
    task: String,
    focus: Int,
    short_break: Int,
    long_break: Int,
    volume: Int,
    has_sound: Bool,
    /// The focus sessions that are done, with the last one first.
    done: List(Session),
  )
}

pub type Msg {
  KindPressed(Kind)
  ClockFinished
  TaskTyped(String)
  LengthChanged(Kind, String)
  SoundToggled(Bool)
  VolumeChanged(String)
  RemovePressed(Int)
}

/// After this number of focus sessions, the break is long.
pub const sessions_to_long_break = 4

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  #(
    Model(
      kind: Focus,
      round: 0,
      task: "",
      focus: 25,
      short_break: 5,
      long_break: 15,
      volume: 60,
      has_sound: True,
      done: [],
    ),
    effect.none(),
  )
}

pub fn minutes(model: Model, kind: Kind) -> Int {
  case kind {
    Focus -> model.focus
    ShortBreak -> model.short_break
    LongBreak -> model.long_break
  }
}

pub fn total(model: Model) -> Int {
  list.fold(model.done, 0, fn(total, session) { total + session.minutes })
}

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  let only = fn(model) { #(model, effect.none()) }
  case msg {
    KindPressed(kind) -> only(start(model, kind))
    ClockFinished -> {
      let sound = case model.has_sound {
        True -> browser.play(model.volume)
        False -> effect.none()
      }
      #(finish(model), sound)
    }
    TaskTyped(task) -> only(Model(..model, task:))
    LengthChanged(kind, text) ->
      case int.parse(text) {
        Ok(length) -> only(change_length(model, kind, int.clamp(length, 1, 90)))
        Error(Nil) -> only(model)
      }
    SoundToggled(has_sound) -> only(Model(..model, has_sound:))
    VolumeChanged(text) ->
      only(Model(..model, volume: int.parse(text) |> result.unwrap(60)))
    RemovePressed(id) ->
      only(
        Model(
          ..model,
          done: list.filter(model.done, fn(session) { session.id != id }),
        ),
      )
  }
}

fn start(model: Model, kind: Kind) -> Model {
  Model(..model, kind:, round: model.round + 1)
}

fn finish(model: Model) -> Model {
  case model.kind {
    Focus -> {
      let session =
        Session(id: model.round, task: model.task, minutes: model.focus)
      let done = [session, ..model.done]
      let next = case list.length(done) % sessions_to_long_break {
        0 -> LongBreak
        _ -> ShortBreak
      }
      start(Model(..model, done:), next)
    }
    ShortBreak | LongBreak -> start(model, Focus)
  }
}

fn change_length(model: Model, kind: Kind, length: Int) -> Model {
  case kind {
    Focus -> Model(..model, focus: length)
    ShortBreak -> Model(..model, short_break: length)
    LongBreak -> Model(..model, long_break: length)
  }
}
