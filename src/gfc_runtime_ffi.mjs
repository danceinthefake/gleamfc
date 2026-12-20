// Browser side of the gfc runtime helpers: src/gfc/hydration.gleam and
// src/gfc/component.gleam. src/gfc_ffi.erl has the Erlang side.
import { Result$Ok, Result$Error } from "./gleam.mjs";

export function read_text(id) {
  const node = globalThis.document?.getElementById(id);
  return node ? Result$Ok(node.textContent) : Result$Error(undefined);
}

export function identity(value) {
  return value;
}
