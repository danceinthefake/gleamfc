//// The state of the counter app. The server, the client, and the static
//// build share this module. Thus, the server HTML and the first client
//// render come from the same model.

import gleam/dynamic/decode
import gleam/json
import gleam/result

/// `swapped` sets the order of the two clickers in the keyed list.
pub type Model {
  Model(count: Int, swapped: Bool)
}

pub type Msg {
  Increment
  Decrement
  Swap
}

pub fn init(count: Int) -> Model {
  Model(count:, swapped: False)
}

pub fn update(model: Model, msg: Msg) -> Model {
  case msg {
    Increment -> Model(..model, count: model.count + 1)
    Decrement -> Model(..model, count: model.count - 1)
    Swap -> Model(..model, swapped: !model.swapped)
  }
}

/// The names of the clickers in the keyed list, in display order.
pub fn clicker_names(model: Model) -> List(String) {
  case model.swapped {
    False -> ["a", "b"]
    True -> ["b", "a"]
  }
}

/// Encodes the model for the page, so that the client can hydrate.
pub fn to_json(model: Model) -> String {
  json.object([
    #("count", json.int(model.count)),
    #("swapped", json.bool(model.swapped)),
  ])
  |> json.to_string
}

pub fn from_json(text: String) -> Result(Model, Nil) {
  let decoder = {
    use count <- decode.field("count", decode.int)
    use swapped <- decode.optional_field("swapped", False, decode.bool)
    decode.success(Model(count:, swapped:))
  }
  json.parse(text, decoder) |> result.replace_error(Nil)
}
