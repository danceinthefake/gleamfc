// Browser side of src/gfc/hydration.gleam.
import { Result$Ok, Result$Error } from "./gleam.mjs";

export function read_text(id) {
  const node = globalThis.document?.getElementById(id);
  return node ? Result$Ok(node.textContent) : Result$Error(undefined);
}
