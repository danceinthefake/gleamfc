//// Server components: the component runs on the server, and a WebSocket
//// connects it to the browser. The component is `shared/clicker.gleamfc`, the
//// same file that the browser runs in the other modes.
////
//// Lustre does not have a WebSocket server. This module connects Lustre to
//// mist: it sends each change of the view to the browser, and it sends each
//// event of the browser to the component.

import gleam/bytes_tree
import gleam/erlang/process.{type Selector, type Subject}
import gleam/http/request.{type Request}
import gleam/http/response.{type Response}
import gleam/json
import gleam/option.{type Option, Some}
import lustre.{type Runtime}
import lustre/server_component.{type ClientMessage}
import mist.{type Connection, type ResponseData}
import shared/clicker

/// The component that a connection uses.
pub type Source {
  /// A new component for each connection. It stops when the connection closes.
  Own
  /// One component for all connections.
  Shared(Runtime(clicker.Msg))
}

type State {
  State(
    source: Source,
    runtime: Runtime(clicker.Msg),
    client: Subject(ClientMessage(clicker.Msg)),
  )
}

/// Starts the component on the server.
pub fn start() -> Runtime(clicker.Msg) {
  let assert Ok(runtime) =
    lustre.start_server_component(clicker.component(), Nil)
  runtime
}

/// Opens the WebSocket. A browser permits a WebSocket from each web site to
/// each server. Thus, the server accepts only its own pages.
pub fn connect(
  req: Request(Connection),
  source: Source,
) -> Response(ResponseData) {
  case is_same_origin(req) {
    True ->
      mist.websocket(
        request: req,
        on_init: fn(_) { open(source) },
        handler: handle,
        on_close: close,
      )
    False ->
      response.new(403)
      |> response.set_body(mist.Bytes(bytes_tree.from_string("Forbidden")))
  }
}

fn is_same_origin(req: Request(Connection)) -> Bool {
  case request.get_header(req, "origin"), request.get_header(req, "host") {
    Ok(origin), Ok(host) ->
      origin == "http://" <> host || origin == "https://" <> host
    _, _ -> False
  }
}

fn open(
  source: Source,
) -> #(State, Option(Selector(ClientMessage(clicker.Msg)))) {
  let runtime = case source {
    Own -> start()
    Shared(runtime) -> runtime
  }
  let client = process.new_subject()
  lustre.send(runtime, server_component.register_subject(client))
  let selector = process.new_selector() |> process.select(client)
  #(State(source:, runtime:, client:), Some(selector))
}

fn handle(
  state: State,
  message: mist.WebsocketMessage(ClientMessage(clicker.Msg)),
  connection: mist.WebsocketConnection,
) -> mist.Next(State, ClientMessage(clicker.Msg)) {
  case message {
    // An event from the browser. A text that is not an event is ignored.
    mist.Text(text) -> {
      case json.parse(text, server_component.runtime_message_decoder()) {
        Ok(event) -> lustre.send(state.runtime, event)
        Error(_) -> Nil
      }
      mist.continue(state)
    }
    // A change of the view from the component.
    mist.Custom(change) -> {
      let text =
        server_component.client_message_to_json(change) |> json.to_string
      case mist.send_text_frame(connection, text) {
        Ok(_) -> mist.continue(state)
        Error(_) -> mist.stop()
      }
    }
    mist.Binary(_) -> mist.continue(state)
    mist.Closed | mist.Shutdown -> mist.stop()
  }
}

fn close(state: State) -> Nil {
  let message = case state.source {
    Own -> lustre.shutdown()
    Shared(_) -> server_component.deregister_subject(state.client)
  }
  lustre.send(state.runtime, message)
}
