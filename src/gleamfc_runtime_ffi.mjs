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

export function focus(root, id) {
  // Only a shadow root has this function. The root of an app is an element.
  const node = root?.getElementById?.(id) ?? globalThis.document?.getElementById(id);
  if (!node) return;
  const { top } = node.getBoundingClientRect();
  // A browser scrolls to show all of the element. For an area such as `<main>`,
  // that hides the menu above it. Thus, an area does not scroll if its start
  // is visible.
  const options = { preventScroll: node.tabIndex < 0 && top >= 0 && top < innerHeight };
  const hasFocus = () => node.getRootNode().activeElement === node;
  node.focus(options);
  if (hasFocus() || node.hasAttribute("tabindex")) return;
  const remove = () => node.removeAttribute("tabindex");
  node.setAttribute("tabindex", "-1");
  node.focus(options);
  // Later, a click in the element must not give it the focus.
  if (hasFocus()) node.addEventListener("blur", remove, { once: true });
  else remove();
}

export function identity(value) {
  return value;
}
