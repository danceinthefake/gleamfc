//// Connects a visitor to the browser with a WebSocket. Each connection has
//// its own Lustre component, which stops when the connection closes.

import chat/room.{type Command}
import chat/session.{type Msg}
import chat/ui/window
import gleam/bytes_tree
import gleam/erlang/process.{type Selector, type Subject}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/json
import gleam/option.{type Option, Some}
import lustre.{type Runtime}
import lustre/server_component.{type ClientMessage}
import mist.{type Connection, type ResponseData}

/// A browser permits a WebSocket from each web site to each server. Thus, the
/// server accepts only its own pages.
pub fn connect(
  req: Request(Connection),
  room: Subject(Command),
) -> Response(ResponseData) {
  let is_same_origin = case
    request.get_header(req, "origin"),
    request.get_header(req, "host")
  {
    Ok(origin), Ok(host) ->
      origin == "http://" <> host || origin == "https://" <> host
    _, _ -> False
  }
  case is_same_origin {
    True ->
      mist.websocket(
        request: req,
        on_init: fn(_) { open(room) },
        handler: handle,
        on_close: fn(runtime) { lustre.send(runtime, lustre.shutdown()) },
      )
    False ->
      response.new(403)
      |> response.set_body(mist.Bytes(bytes_tree.from_string("Forbidden")))
  }
}

fn open(
  room: Subject(Command),
) -> #(Runtime(Msg), Option(Selector(ClientMessage(Msg)))) {
  let app = lustre.application(session.init, session.update, window.view)
  let assert Ok(runtime) = lustre.start_server_component(app, room)
  let client = process.new_subject()
  lustre.send(runtime, server_component.register_subject(client))
  #(runtime, Some(process.new_selector() |> process.select(client)))
}

fn handle(
  runtime: Runtime(Msg),
  message: mist.WebsocketMessage(ClientMessage(Msg)),
  connection: mist.WebsocketConnection,
) -> mist.Next(Runtime(Msg), ClientMessage(Msg)) {
  case message {
    mist.Text(text) -> {
      case json.parse(text, server_component.runtime_message_decoder()) {
        Ok(event) -> lustre.send(runtime, event)
        Error(_) -> Nil
      }
      mist.continue(runtime)
    }
    mist.Custom(change) -> {
      let text =
        server_component.client_message_to_json(change) |> json.to_string
      case mist.send_text_frame(connection, text) {
        Ok(_) -> mist.continue(runtime)
        Error(_) -> mist.stop()
      }
    }
    mist.Binary(_) -> mist.continue(runtime)
    mist.Closed | mist.Shutdown -> mist.stop()
  }
}
