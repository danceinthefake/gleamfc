// Browser side of the gleamfc runtime helpers: src/gleamfc/hydration.gleam,
// src/gleamfc/component.gleam, src/gleamfc/event.gleam, and
// src/gleamfc/document.gleam. src/gleamfc_ffi.erl has the Erlang side.
import { Result$Ok, Result$Error } from "./gleam.mjs";

export function read_text(id) {
  const node = globalThis.document?.getElementById(id);
  return node ? Result$Ok(node.textContent) : Result$Error(undefined);
}

export function set_title(title) {
  if (globalThis.document) document.title = title;
}

export function identity(value) {
  return value;
}
