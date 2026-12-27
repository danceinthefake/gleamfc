//// The pages of the app. The page is in the query of the address, so the app
//// works with each static file server.

import gleam/int
import gleam/list
import gleam/option
import gleam/result
import gleam/uri.{type Uri}

pub type Route {
  Issues
  Detail(id: Int)
  New
  Statistics
}

pub fn from_uri(uri: Uri) -> Route {
  let query =
    option.unwrap(uri.query, "") |> uri.parse_query |> result.unwrap([])
  case list.key_find(query, "page"), list.key_find(query, "id") {
    Ok("new"), _ -> New
    Ok("statistics"), _ -> Statistics
    _, Ok(id) -> int.parse(id) |> result.map(Detail) |> result.unwrap(Issues)
    _, _ -> Issues
  }
}

pub fn href(route: Route) -> String {
  case route {
    Issues -> "?page=issues"
    Detail(id) -> "?id=" <> int.to_string(id)
    New -> "?page=new"
    Statistics -> "?page=statistics"
  }
}

/// The title of a page in the tab of the browser.
pub fn title(route: Route) -> String {
  case route {
    Issues -> "Issue tracker"
    Detail(id) -> "Issue " <> int.to_string(id) <> " - Issue tracker"
    New -> "New issue - Issue tracker"
    Statistics -> "Statistics - Issue tracker"
  }
}

pub fn query(route: Route) -> option.Option(String) {
  case href(route) {
    "?" <> query -> option.Some(query)
    _ -> option.None
  }
}
