//// The entry point of the example. The counter view comes from
//// `src/components/counter.gleamfc`.

import components/counter
import lustre

pub fn main() -> Nil {
  let app = lustre.simple(counter.init, counter.update, counter.view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
