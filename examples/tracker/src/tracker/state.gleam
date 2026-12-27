//// The state of the app. It has no markup.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import gleam/uri.{type Uri}
import gleamfc/document
import lustre/effect.{type Effect}
import modem
import rsvp
import tracker/issue.{type Issue, type Status, Comment, Issue}
import tracker/route.{type Route}

pub type Model {
  Model(
    route: Route,
    issues: Load(List(Issue)),
    filter: issue.Filter,
    sort: issue.Sort,
    draft: Draft,
    comment: String,
    deleting: Option(Issue),
  )
}

/// Data from the server.
pub type Load(data) {
  Loading
  Failed
  Loaded(data)
}

/// The form for a new issue.
pub type Draft {
  Draft(
    title: String,
    body: String,
    priority: issue.Priority,
    urgent: Bool,
    submitted: Bool,
  )
}

pub type Msg {
  PageOpened(Uri)
  IssuesLoaded(Result(List(Issue), rsvp.Error(String)))
  RetryPressed
  SearchTyped(String)
  StatusFilterPicked(String)
  ColumnPressed(issue.Column)
  StatusPicked(id: Int, status: Status)
  CommentTyped(String)
  CommentSent(id: Int)
  DeletePressed(Issue)
  DeleteCancelled
  DeleteConfirmed(id: Int)
  TitleTyped(String)
  BodyTyped(String)
  PriorityPicked(String)
  UrgentToggled(Bool)
  DraftSubmitted
}

pub const empty_draft = Draft("", "", issue.Medium, False, False)

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  let route = case modem.initial_uri() {
    Ok(uri) -> route.from_uri(uri)
    Error(Nil) -> route.Issues
  }
  let model =
    Model(
      route:,
      issues: Loading,
      filter: issue.Filter(search: "", status: Error(Nil)),
      sort: issue.Sort(column: issue.ById, descending: False),
      draft: empty_draft,
      comment: "",
      deleting: None,
    )
  #(model, effect.batch([modem.init(PageOpened), show_title(route), load()]))
}

fn show_title(route: Route) -> Effect(Msg) {
  document.set_title(route.title(route))
}

fn load() -> Effect(Msg) {
  rsvp.get("./issues.json", rsvp.expect_json(issue.decoder(), IssuesLoaded))
}

fn go(route: Route) -> Effect(Msg) {
  modem.push("", route.query(route), None)
}

pub fn title_error(draft: Draft) -> Option(String) {
  case draft.submitted, string.length(string.trim(draft.title)) {
    False, _ -> None
    True, 0 -> Some("Write a title.")
    True, length if length < 4 -> Some("Use 4 characters or more.")
    True, _ -> None
  }
}

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    PageOpened(uri) -> {
      let route = route.from_uri(uri)
      #(
        Model(..model, route:, comment: "", deleting: None),
        case route == model.route {
          True -> effect.none()
          False -> effect.batch([show_title(route), document.focus("page")])
        },
      )
    }
    IssuesLoaded(Ok(issues)) -> #(
      Model(..model, issues: Loaded(issues)),
      effect.none(),
    )
    IssuesLoaded(Error(_)) -> #(Model(..model, issues: Failed), effect.none())
    RetryPressed -> #(Model(..model, issues: Loading), load())
    SearchTyped(search) -> #(
      Model(..model, filter: issue.Filter(..model.filter, search:)),
      effect.none(),
    )
    StatusFilterPicked(id) -> {
      let status = case id {
        "" -> Error(Nil)
        id -> Ok(issue.status_from_id(id))
      }
      #(
        Model(..model, filter: issue.Filter(..model.filter, status:)),
        effect.none(),
      )
    }
    ColumnPressed(column) -> {
      let descending = model.sort.column == column && !model.sort.descending
      #(Model(..model, sort: issue.Sort(column:, descending:)), effect.none())
    }
    StatusPicked(id:, status:) -> #(
      change(model, id, fn(issue) { Issue(..issue, status:) }),
      effect.none(),
    )
    CommentTyped(comment) -> #(Model(..model, comment:), effect.none())
    CommentSent(id:) ->
      case string.trim(model.comment) {
        "" -> #(model, effect.none())
        text -> {
          let model =
            change(model, id, fn(issue) {
              let comments =
                list.append(issue.comments, [Comment(author: "You", text:)])
              Issue(..issue, comments:)
            })
          #(Model(..model, comment: ""), effect.none())
        }
      }
    DeletePressed(issue) -> #(
      Model(..model, deleting: Some(issue)),
      effect.none(),
    )
    DeleteCancelled -> #(Model(..model, deleting: None), effect.none())
    DeleteConfirmed(id:) -> #(
      Model(
        ..model,
        deleting: None,
        issues: map(model.issues, list.filter(_, fn(issue) { issue.id != id })),
      ),
      go(route.Issues),
    )
    TitleTyped(title) -> #(
      Model(..model, draft: Draft(..model.draft, title:)),
      effect.none(),
    )
    BodyTyped(body) -> #(
      Model(..model, draft: Draft(..model.draft, body:)),
      effect.none(),
    )
    PriorityPicked(id) -> {
      let priority = issue.priority_from_id(id)
      #(Model(..model, draft: Draft(..model.draft, priority:)), effect.none())
    }
    UrgentToggled(urgent) -> #(
      Model(..model, draft: Draft(..model.draft, urgent:)),
      effect.none(),
    )
    DraftSubmitted -> submit(model)
  }
}

fn submit(model: Model) -> #(Model, Effect(Msg)) {
  let draft = Draft(..model.draft, submitted: True)
  case model.issues, title_error(draft) {
    Loaded(issues), None -> {
      let id = list.fold(issues, 0, fn(top, issue) { max(top, issue.id) }) + 1
      let labels = case draft.urgent {
        True -> ["urgent"]
        False -> []
      }
      let issue =
        Issue(
          id:,
          title: string.trim(draft.title),
          body: draft.body,
          status: issue.Todo,
          priority: draft.priority,
          labels:,
          comments: [],
        )
      #(
        Model(
          ..model,
          issues: Loaded(list.append(issues, [issue])),
          draft: empty_draft,
        ),
        go(route.Detail(id)),
      )
    }
    _, _ -> #(Model(..model, draft:), effect.none())
  }
}

fn max(a: Int, b: Int) -> Int {
  case a > b {
    True -> a
    False -> b
  }
}

fn map(load: Load(a), with change: fn(a) -> a) -> Load(a) {
  case load {
    Loaded(data) -> Loaded(change(data))
    other -> other
  }
}

fn change(model: Model, id: Int, with change: fn(Issue) -> Issue) -> Model {
  let issues =
    map(
      model.issues,
      list.map(_, fn(issue) {
        case issue.id == id {
          True -> change(issue)
          False -> issue
        }
      }),
    )
  Model(..model, issues:)
}
