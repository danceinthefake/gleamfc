//// The chat room: one process that has the messages and the people. It tells
//// each person about each change.

import gleam/erlang/process.{type Pid, type Subject}
import gleam/int
import gleam/list
import gleam/otp/actor
import gleam/result

/// What each person sees.
pub type View {
  View(messages: List(Message), people: List(String), typing: List(String))
}

/// A chat message. The room gives each one its own number.
pub type Message {
  Message(id: Int, author: String, text: String, likes: List(String))
}

pub type Command {
  Join(person: Subject(View), name: String)
  Post(author: String, text: String)
  Typing(name: String, is_typing: Bool)
  Like(id: Int, name: String)
  Delete(id: Int, name: String)
  /// The process of a person stopped.
  Left(Pid)
}

type Person {
  Person(subject: Subject(View), pid: Pid, name: String)
}

type State {
  State(
    people: List(Person),
    /// The newest message is first.
    messages: List(Message),
    typing: List(String),
    next_id: Int,
  )
}

const max_messages = 100

pub fn start() -> Subject(Command) {
  let assert Ok(started) =
    actor.new_with_initialiser(1000, fn(subject) {
      let selector =
        process.new_selector()
        |> process.select(subject)
        |> process.select_monitors(fn(down) {
          case down {
            process.ProcessDown(pid:, ..) -> Left(pid)
            process.PortDown(..) -> Left(process.self())
          }
        })
      actor.initialised(State([], [], [], 1))
      |> actor.selecting(selector)
      |> actor.returning(subject)
      |> Ok
    })
    |> actor.on_message(fn(state, command) {
      let state = update(state, command)
      let view = view(state)
      list.each(state.people, fn(person) { process.send(person.subject, view) })
      actor.continue(state)
    })
    |> actor.start
  started.data
}

fn update(state: State, command: Command) -> State {
  case command {
    Join(person:, name:) ->
      case process.subject_owner(person) {
        Ok(pid) -> {
          process.monitor(pid)
          let name = free_name(name, state.people, 2)
          let people = [Person(subject: person, pid:, name:), ..state.people]
          State(..state, people:)
        }
        Error(Nil) -> state
      }
    Post(author:, text:) -> {
      let message = Message(id: state.next_id, author:, text:, likes: [])
      State(
        ..state,
        messages: list.take([message, ..state.messages], max_messages),
        typing: without(state.typing, author),
        next_id: state.next_id + 1,
      )
    }
    Typing(name:, is_typing:) -> {
      let others = without(state.typing, name)
      case is_typing {
        True -> State(..state, typing: [name, ..others])
        False -> State(..state, typing: others)
      }
    }
    Like(id:, name:) -> {
      let messages =
        list.map(state.messages, fn(message) {
          case message.id == id, list.contains(message.likes, name) {
            True, True ->
              Message(..message, likes: without(message.likes, name))
            True, False -> Message(..message, likes: [name, ..message.likes])
            False, _ -> message
          }
        })
      State(..state, messages:)
    }
    Delete(id:, name:) -> {
      let messages =
        list.filter(state.messages, fn(message) {
          message.id != id || message.author != name
        })
      State(..state, messages:)
    }
    Left(pid) -> {
      let #(gone, people) =
        list.partition(state.people, fn(person) { person.pid == pid })
      let typing =
        list.fold(gone, state.typing, fn(typing, person) {
          without(typing, person.name)
        })
      State(..state, people:, typing:)
    }
  }
}

fn view(state: State) -> View {
  let people = list.map(state.people, fn(person) { person.name })
  View(messages: state.messages, people:, typing: state.typing)
}

/// Two people cannot have the same name.
fn free_name(name: String, people: List(Person), number: Int) -> String {
  let is_used = fn(name) {
    list.any(people, fn(person: Person) { person.name == name })
  }
  let next = name <> " " <> int.to_string(number)
  case is_used(name), is_used(next) {
    False, _ -> name
    True, False -> next
    True, True -> free_name(name, people, number + 1)
  }
}

fn without(names: List(String), name: String) -> List(String) {
  list.filter(names, fn(other) { other != name })
}

/// The name that the room gave to the newest person.
pub fn newest_name(view: View) -> String {
  list.first(view.people) |> result.unwrap("")
}
