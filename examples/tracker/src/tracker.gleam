//// The entry point of the issue tracker.

import lustre
import tracker/app
import tracker/state

pub fn main() -> Nil {
  let app = lustre.application(state.init, state.update, app.view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
