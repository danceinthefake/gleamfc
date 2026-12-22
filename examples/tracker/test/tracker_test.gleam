//// Tests of the tracker without a browser: the update function, and the HTML
//// of the pages.

import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleeunit
import lustre/element
import tracker/app
import tracker/issue
import tracker/page/new
import tracker/route
import tracker/state.{type Model, type Msg, Draft, Loaded, Model}

pub fn main() -> Nil {
  gleeunit.main()
}

const data =
  "[
  {\"id\":1,\"title\":\"Slow page\",\"body\":\"\",\"status\":\"done\",\"priority\":\"low\",\"labels\":[],\"comments\":[]},
  {\"id\":2,\"title\":\"A <b> title\",\"body\":\"One.\\n\\nTwo.\",\"status\":\"todo\",\"priority\":\"high\",\"labels\":[\"ui\"],\"comments\":[]}
]"

fn model() -> Model {
  let assert Ok(issues) = json.parse(data, issue.decoder())
  Model(
    route: route.Issues,
    issues: Loaded(issues),
    filter: issue.Filter(search: "", status: Error(Nil)),
    sort: issue.Sort(column: issue.ById, descending: False),
    draft: state.empty_draft,
    comment: "",
    deleting: None,
  )
}

fn send(model: Model, messages: List(Msg)) -> Model {
  use model, message <- list.fold(messages, model)
  state.update(model, message).0
}

fn html(model: Model) -> String {
  element.to_string(app.view(model))
}

pub fn the_list_shows_the_issues_as_text_test() {
  let html = html(model())
  assert string.contains(html, "2 of 2")
  assert string.contains(html, "A &lt;b&gt; title")
}

pub fn search_and_sort_test() {
  let titles = fn(model: Model) {
    let assert Loaded(issues) = model.issues
    issue.select(issues, model.filter, model.sort)
    |> list.map(fn(issue) { issue.id })
  }
  assert titles(send(model(), [state.SearchTyped(" SLOW ")])) == [1]
  assert titles(send(model(), [state.StatusFilterPicked("todo")])) == [2]
  let by_priority = state.ColumnPressed(issue.ByPriority)
  assert titles(send(model(), [by_priority])) == [2, 1]
  assert titles(send(model(), [by_priority, by_priority])) == [1, 2]
  let empty = send(model(), [state.SearchTyped("nothing")])
  assert string.contains(html(empty), "No issue matches the search.")
}

pub fn a_draft_needs_a_title_test() {
  let failed = send(model(), [state.DraftSubmitted])
  assert state.title_error(failed.draft) == Some("Write a title.")
  let saved = send(failed, [state.TitleTyped("New one"), state.DraftSubmitted])
  assert saved.draft == state.empty_draft
  let assert Loaded(issues) = saved.issues
  assert list.map(issues, fn(issue) { issue.title })
    == ["Slow page", "A <b> title", "New one"]
}

/// A page from a server must show the text that the user wrote.
pub fn the_description_is_the_text_of_the_field_test() {
  let html =
    element.to_string(
      new.view(draft: Draft("", "Line 1\nLine 2", issue.High, False, False)),
    )
  assert string.contains(html, ">Line 1\nLine 2</textarea>")
}
