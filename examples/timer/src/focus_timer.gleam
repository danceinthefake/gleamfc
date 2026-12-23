import lustre
import timer/app
import timer/state

pub fn main() -> Nil {
  let app = lustre.application(state.init, state.update, app.view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
