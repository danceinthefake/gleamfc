//// The state of the counter app. The server, the client, and the static
//// build share this module. Thus, the server HTML and the first client
//// render come from the same model.

import gleam/dynamic/decode
import gleam/json
import gleam/result

pub type Model {
  Model(count: Int)
}

pub type Msg {
  Increment
  Decrement
}

pub fn init(count: Int) -> Model {
  Model(count:)
}

pub fn update(model: Model, msg: Msg) -> Model {
  case msg {
    Increment -> Model(count: model.count + 1)
    Decrement -> Model(count: model.count - 1)
  }
}

/// Encodes the model for the page, so that the client can hydrate.
pub fn to_json(model: Model) -> String {
  json.object([#("count", json.int(model.count))]) |> json.to_string
}

pub fn from_json(text: String) -> Result(Model, Nil) {
  let decoder = {
    use count <- decode.field("count", decode.int)
    decode.success(Model(count:))
  }
  json.parse(text, decoder) |> result.replace_error(Nil)
}
