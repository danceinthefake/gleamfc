//// A helper for event modifiers. gleamfc calls it from the code that it
//// generates for an event with no handler, for example
//// `<form on:submit.prevent_default>`.

import gleam/dynamic/decode
import lustre/attribute.{type Attribute}
import lustre/event

/// Listens for an event and sends no message. Use it with
/// `event.prevent_default` or `event.stop_propagation`.
pub fn only(name: String) -> Attribute(msg) {
  // Lustre applies the modifiers and then runs the decoder. A decoder that
  // fails gives no message, so Lustre does not read `nothing`.
  event.on(name, decode.failure(coerce(Nil), "an event with a message"))
}

@external(erlang, "gleamfc_ffi", "identity")
@external(javascript, "../gleamfc_runtime_ffi.mjs", "identity")
fn coerce(value: a) -> b
