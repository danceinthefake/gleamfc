//// Renders the generated view functions to HTML and checks the result.

import components/button
import components/counter
import gleam/option.{Some}
import gleam/string
import gleeunit
import lustre/element

pub fn main() -> Nil {
  gleeunit.main()
}

pub fn button_renders_label_and_scope_class_test() {
  let html = element.to_string(button.view(label: "Save", on_press: Nil))
  assert html
    == "<button class=\"button gleamfc-components-button\">Save</button>"
}

pub fn initial_counter_test() {
  let html = element.to_string(counter.view(counter.init(Nil)))
  assert string.contains(html, "Count: 0")
  assert string.contains(html, "No clicks yet.")
  assert string.contains(html, "No note saved.")
  assert !string.contains(html, "Double digits!")
}

pub fn history_and_badge_test() {
  let model =
    list_repeat(counter.init(Nil), 10, fn(model) {
      counter.update(model, counter.Increment)
    })
  let html = element.to_string(counter.view(model))
  assert string.contains(html, "Count: 10")
  assert string.contains(html, "Double digits!")
  assert string.contains(html, "Step 1: the count was 9")
  assert !string.contains(html, "Step 6:")
}

pub fn saved_note_test() {
  let model =
    counter.init(Nil)
    |> counter.update(counter.DraftChanged("hello"))
    |> counter.update(counter.NoteSaved)
  assert model.note == Some("hello")
  let html = element.to_string(counter.view(model))
  assert string.contains(
    html,
    "Saved note: <strong class=\"gleamfc-components-counter\">hello</strong>",
  )
}

fn list_repeat(value: a, times: Int, step: fn(a) -> a) -> a {
  case times {
    0 -> value
    _ -> list_repeat(step(value), times - 1, step)
  }
}
