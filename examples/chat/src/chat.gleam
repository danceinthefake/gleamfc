//// The chat server. Run it with `gleam run -- 3000`.

import argv
import chat/room.{type Command}
import chat/socket
import chat/ui/page
import gleam/bytes_tree
import gleam/erlang/application
import gleam/erlang/process.{type Subject}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/int
import gleam/io
import gleam/option.{None}
import gleam/result
import lustre/element
import mist.{type Connection, type ResponseData}

pub fn main() -> Nil {
  let port = case argv.load().arguments {
    [port, ..] -> int.parse(port) |> result.unwrap(3000)
    [] -> 3000
  }
  let room = room.start()
  let assert Ok(_) = mist.new(handle(_, room)) |> mist.port(port) |> mist.start
  io.println("Open http://localhost:" <> int.to_string(port))
  process.sleep_forever()
}

fn handle(
  req: Request(Connection),
  room: Subject(Command),
) -> Response(ResponseData) {
  case request.path_segments(req) {
    [] ->
      page.view()
      |> element.to_document_string
      |> bytes_tree.from_string
      |> mist.Bytes
      |> ok("text/html; charset=utf-8")
    ["chat"] -> socket.connect(req, room)
    ["gleamfc.css"] -> file("priv/static/gleamfc.css", "text/css")
    ["lustre-server-component.mjs"] -> {
      let assert Ok(directory) = application.priv_directory("lustre")
      file(
        directory <> "/static/lustre-server-component.min.mjs",
        "text/javascript",
      )
    }
    _ -> not_found()
  }
}

fn ok(body: ResponseData, content_type: String) -> Response(ResponseData) {
  response.new(200)
  |> response.set_header("content-type", content_type)
  |> response.set_body(body)
}

fn file(path: String, content_type: String) -> Response(ResponseData) {
  case mist.send_file(path, offset: 0, limit: None) {
    Ok(body) -> ok(body, content_type)
    Error(_) -> not_found()
  }
}

fn not_found() -> Response(ResponseData) {
  response.new(404)
  |> response.set_body(mist.Bytes(bytes_tree.from_string("Not found")))
}
