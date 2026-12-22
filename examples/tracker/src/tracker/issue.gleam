//// Issues: the types, the JSON format, and the operations on a list.

import gleam/dynamic/decode.{type Decoder}
import gleam/int
import gleam/list
import gleam/order.{type Order}
import gleam/string

pub type Issue {
  Issue(
    id: Int,
    title: String,
    body: String,
    status: Status,
    priority: Priority,
    labels: List(String),
    comments: List(Comment),
  )
}

pub type Comment {
  Comment(author: String, text: String)
}

pub type Status {
  Todo
  Doing
  Done
}

pub type Priority {
  High
  Medium
  Low
}

pub const statuses = [Todo, Doing, Done]

pub const priorities = [High, Medium, Low]

pub fn status_name(status: Status) -> String {
  case status {
    Todo -> "To do"
    Doing -> "In progress"
    Done -> "Done"
  }
}

pub fn status_id(status: Status) -> String {
  case status {
    Todo -> "todo"
    Doing -> "doing"
    Done -> "done"
  }
}

pub fn status_from_id(id: String) -> Status {
  case id {
    "doing" -> Doing
    "done" -> Done
    _ -> Todo
  }
}

pub fn priority_id(priority: Priority) -> String {
  case priority {
    High -> "high"
    Medium -> "medium"
    Low -> "low"
  }
}

pub fn priority_from_id(id: String) -> Priority {
  case id {
    "high" -> High
    "low" -> Low
    _ -> Medium
  }
}

pub type Column {
  ById
  ByTitle
  ByStatus
  ByPriority
}

pub type Sort {
  Sort(column: Column, descending: Bool)
}

pub type Filter {
  Filter(search: String, status: Result(Status, Nil))
}

/// The issues that match the filter, in the order of the sort.
pub fn select(issues: List(Issue), filter: Filter, sort: Sort) -> List(Issue) {
  let search = string.lowercase(string.trim(filter.search))
  let sorted =
    issues
    |> list.filter(fn(issue) {
      let text = string.lowercase(issue.title <> " " <> issue.body)
      string.contains(text, search)
      && { filter.status == Error(Nil) || filter.status == Ok(issue.status) }
    })
    |> list.sort(fn(a, b) { compare(sort.column, a, b) })
  case sort.descending {
    True -> list.reverse(sorted)
    False -> sorted
  }
}

fn compare(column: Column, a: Issue, b: Issue) -> Order {
  let by = case column {
    ById -> order.Eq
    ByTitle ->
      string.compare(string.lowercase(a.title), string.lowercase(b.title))
    ByStatus -> int.compare(rank(statuses, a.status), rank(statuses, b.status))
    ByPriority ->
      int.compare(rank(priorities, a.priority), rank(priorities, b.priority))
  }
  order.break_tie(by, int.compare(a.id, b.id))
}

fn rank(values: List(a), value: a) -> Int {
  list.take_while(values, fn(other) { other != value }) |> list.length
}

pub fn count(issues: List(Issue), status: Status) -> Int {
  list.count(issues, fn(issue) { issue.status == status })
}

pub fn decoder() -> Decoder(List(Issue)) {
  decode.list({
    use id <- decode.field("id", decode.int)
    use title <- decode.field("title", decode.string)
    use body <- decode.field("body", decode.string)
    use status <- decode.field("status", decode.string)
    use priority <- decode.field("priority", decode.string)
    use labels <- decode.field("labels", decode.list(decode.string))
    use comments <- decode.field("comments", decode.list(comment_decoder()))
    decode.success(Issue(
      id:,
      title:,
      body:,
      status: status_from_id(status),
      priority: priority_from_id(priority),
      labels:,
      comments:,
    ))
  })
}

fn comment_decoder() -> Decoder(Comment) {
  use author <- decode.field("author", decode.string)
  use text <- decode.field("text", decode.string)
  decode.success(Comment(author:, text:))
}
