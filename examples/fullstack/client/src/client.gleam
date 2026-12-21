//// The browser side for all three modes.
////
//// - CSR: the page has an empty #app and no model, so the app starts at 0.
//// - SSR and SSG: the page has the server HTML and the model as JSON.
////   Lustre takes over the HTML that is already in #app (hydration).
////
//// The clicker is a component with local state. `register` defines its
//// custom element. On SSR and SSG pages, the custom element already has a
//// declarative shadow root, and Lustre hydrates it too.

import gleam/result
import gleamfc/hydration
import lustre
import shared/clicker
import shared/counter
import shared/state

pub fn main() -> Nil {
  let model =
    hydration.read_json_script("model")
    |> result.try(state.from_json)
    |> result.unwrap(state.init(0))
  // Define the custom element of the clicker component first.
  let assert Ok(_) = clicker.register()
  let app = lustre.simple(fn(model) { model }, state.update, counter.view)
  let assert Ok(_) = lustre.start(app, "#app", model)
  Nil
}
