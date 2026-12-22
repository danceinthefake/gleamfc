//// The state of one visitor. It is on the server, in its own process.

import chat/room.{type Command, type View}
import gleam/erlang/process.{type Subject}
import gleam/string
import lustre/effect.{type Effect}
import lustre/server_component

pub type Model {
  /// The visitor must give a name first.
  Outside(room: Subject(Command), has_error: Bool)
  /// The visitor is in the room. The name is empty until the room answers.
  Inside(room: Subject(Command), name: String, is_typing: Bool, view: View)
}

pub type Msg {
  JoinPressed(name: String)
  RoomChanged(View)
  TextTyped(String)
  SendPressed(text: String)
  LikePressed(id: Int)
  DeletePressed(id: Int)
}

pub fn init(room: Subject(Command)) -> #(Model, Effect(Msg)) {
  #(Outside(room:, has_error: False), effect.none())
}

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case model, msg {
    Outside(room:, ..), JoinPressed(name:) ->
      case string.trim(name) {
        "" -> #(Outside(room:, has_error: True), effect.none())
        name -> #(
          Inside(room:, name: "", is_typing: False, view: room.View([], [], [])),
          join(room, string.slice(name, 0, 20)),
        )
      }
    // The first answer has the new person at the start of the list.
    Inside(name: "", ..), RoomChanged(view) -> #(
      Inside(..model, view:, name: room.newest_name(view)),
      effect.none(),
    )
    Inside(..), RoomChanged(view) -> #(Inside(..model, view:), effect.none())
    Inside(room:, name:, is_typing: before, ..), TextTyped(text) -> {
      let is_typing = string.trim(text) != ""
      let effect = case before == is_typing {
        True -> effect.none()
        False -> tell(room, room.Typing(name, is_typing))
      }
      #(Inside(..model, is_typing:), effect)
    }
    Inside(room:, name:, ..), SendPressed(text:) ->
      case string.trim(text) {
        "" -> #(model, effect.none())
        text -> #(
          Inside(..model, is_typing: False),
          tell(room, room.Post(author: name, text:)),
        )
      }
    Inside(room:, name:, ..), LikePressed(id:) -> #(
      model,
      tell(room, room.Like(id:, name:)),
    )
    Inside(room:, name:, ..), DeletePressed(id:) -> #(
      model,
      tell(room, room.Delete(id:, name:)),
    )
    _, _ -> #(model, effect.none())
  }
}

fn tell(room: Subject(Command), command: Command) -> Effect(Msg) {
  effect.from(fn(_) { process.send(room, command) })
}

fn join(room: Subject(Command), name: String) -> Effect(Msg) {
  use _, subject <- server_component.select
  process.send(room, room.Join(person: subject, name:))
  process.new_selector() |> process.select_map(subject, RoomChanged)
}
