import chat/room.{type View, Message, View}
import chat/session.{type Model, Inside, Outside}
import chat/ui/page
import chat/ui/window
import gleam/erlang/process.{type Subject}
import gleam/list
import gleam/string
import gleeunit
import lustre/element

pub fn main() -> Nil {
  gleeunit.main()
}

/// The last view that the room sent.
fn last_view(person: Subject(View)) -> View {
  let assert Ok(view) = process.receive(person, 500)
  case process.receive(person, 20) {
    Ok(next) -> next
    Error(Nil) -> view
  }
}

fn html(model: Model) -> String {
  window.view(model) |> element.to_string
}

pub fn a_room_gives_a_used_name_a_number_test() {
  let room = room.start()
  let person = process.new_subject()
  process.send(room, room.Join(person, "Ann"))
  assert last_view(person).people == ["Ann"]
  process.send(room, room.Join(process.new_subject(), "Ann"))
  assert last_view(person).people == ["Ann 2", "Ann"]
}

pub fn only_the_author_can_delete_a_message_test() {
  let room = room.start()
  let person = process.new_subject()
  process.send(room, room.Join(person, "Ann"))
  process.send(room, room.Post("Ann", "Hello"))
  assert last_view(person).messages == [Message(1, "Ann", "Hello", [])]
  process.send(room, room.Delete(1, "Ben"))
  assert list.length(last_view(person).messages) == 1
  process.send(room, room.Delete(1, "Ann"))
  assert last_view(person).messages == []
}

pub fn an_empty_name_shows_an_error_test() {
  let #(model, _) = session.init(process.new_subject())
  assert !string.contains(html(model), "Write a name.")
  let #(model, _) = session.update(model, session.JoinPressed("  "))
  let assert Outside(has_error: True, ..) = model
  assert string.contains(html(model), "Write a name.")
}

pub fn a_message_shows_as_text_test() {
  let view = View([Message(1, "Ben", "<b>Hi</b>", ["Ann"])], ["Ben", "Ann"], [])
  let html = html(Inside(process.new_subject(), "Ann", False, view))
  assert string.contains(html, "&lt;b&gt;Hi&lt;/b&gt;")
  assert string.contains(html, "aria-pressed=\"true\"")
  assert !string.contains(html, "Delete")
}

pub fn the_page_connects_to_the_chat_test() {
  let html = page.view() |> element.to_document_string
  assert string.contains(html, "route=\"/chat\"></lustre-server-component>")
}
