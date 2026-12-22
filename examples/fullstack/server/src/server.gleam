//// The SSR server. Run it with `gleam run -- 3000`.
////
//// - `/` renders the counter on the server. `/?start=5` starts at 5.
//// - `/spa` sends the same page with an empty #app (CSR).
//// - `/live` sends a page with server components. `/live/own` and
////   `/live/shared` are their WebSocket connections.
//// - `/gleamfc.css` and `/js/...` are the CSS and the compiled client.
//// - `/lustre-server-component.mjs` is the browser part of a server component.

import argv
import gleam/bytes_tree
import gleam/erlang/application
import gleam/erlang/process
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string
import live
import lustre.{type Runtime}
import mist.{type Connection, type ResponseData}
import page
import shared/clicker
import shared/state

pub const client_js = "../client/build/dev/javascript"

pub const css_file = "../shared/priv/static/gleamfc.css"

pub fn main() -> Nil {
  let port = case argv.load().arguments {
    [port, ..] -> int.parse(port) |> result.unwrap(3000)
    [] -> 3000
  }
  let shared = live.start()
  let assert Ok(_) =
    mist.new(handle(_, shared)) |> mist.port(port) |> mist.start
  io.println("Listening on http://localhost:" <> int.to_string(port))
  process.sleep_forever()
}

fn handle(
  req: Request(Connection),
  shared: Runtime(clicker.Msg),
) -> Response(ResponseData) {
  case request.path_segments(req) {
    [] -> html(page.render(state.init(start_count(req)), page.Ssr))
    ["spa"] -> html(page.render(state.init(0), page.Csr))
    ["live"] -> html(page.render_live())
    ["live", "own"] -> live.connect(req, live.Own)
    ["live", "shared"] -> live.connect(req, live.Shared(shared))
    ["lustre-server-component.mjs"] -> lustre_client()
    ["gleamfc.css"] -> static_file(css_file)
    ["js", ..path] ->
      case list.contains(path, "..") {
        True -> not_found()
        False -> static_file(client_js <> "/" <> string.join(path, "/"))
      }
    _ -> not_found()
  }
}

fn start_count(req: Request(Connection)) -> Int {
  request.get_query(req)
  |> result.try(list.key_find(_, "start"))
  |> result.try(int.parse)
  |> result.unwrap(0)
}

/// The script comes with the lustre package.
fn lustre_client() -> Response(ResponseData) {
  case application.priv_directory("lustre") {
    Ok(directory) ->
      static_file(directory <> "/static/lustre-server-component.min.mjs")
    Error(Nil) -> not_found()
  }
}

fn html(body: String) -> Response(ResponseData) {
  response.new(200)
  |> response.set_header("content-type", "text/html; charset=utf-8")
  |> response.set_body(mist.Bytes(bytes_tree.from_string(body)))
}

fn static_file(path: String) -> Response(ResponseData) {
  case mist.send_file(path, offset: 0, limit: None) {
    Ok(body) ->
      response.new(200)
      |> response.set_header("content-type", content_type(path))
      |> response.set_body(body)
    Error(_) -> not_found()
  }
}

pub fn content_type(path: String) -> String {
  case string.ends_with(path, ".css"), string.ends_with(path, ".mjs") {
    True, _ -> "text/css"
    _, True -> "text/javascript"
    _, _ -> "application/octet-stream"
  }
}

fn not_found() -> Response(ResponseData) {
  response.new(404)
  |> response.set_body(mist.Bytes(bytes_tree.from_string("Not found")))
}
