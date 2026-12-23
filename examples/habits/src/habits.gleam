import habits/app
import habits/browser
import habits/state
import lustre

pub fn main() -> Nil {
  let app = lustre.application(state.init, state.update, app.view)
  let assert Ok(_) = lustre.start(app, "#app", #(browser.today(), state.load()))
  Nil
}
