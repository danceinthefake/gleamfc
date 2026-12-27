//// The parts of the document that a view cannot set: the title and the focus.
//// These effects work only in a browser. On a server, and in a server
//// component, they do nothing.

import gleam/dynamic.{type Dynamic}
import lustre/effect.{type Effect}

/// Changes the title of the document. The browser shows it in the tab, in the
/// history, and in a bookmark.
///
/// On a server, put the title in the `<head>` of the page.
pub fn set_title(title: String) -> Effect(msg) {
  use _ <- effect.from
  do_set_title(title)
}

@external(javascript, "../gleamfc_runtime_ffi.mjs", "set_title")
fn do_set_title(title: String) -> Nil {
  let _ = title
  Nil
}

/// Moves the keyboard focus to the element with the ID `id`, after the next
/// render. Thus, the element can be a part of the new view. If the effect comes
/// from a component with local state, the function looks in that component
/// first.
///
/// An element such as `<main>` or `<h1>` cannot have the focus by default. This
/// function then permits it until the focus goes to a different element.
///
/// After the app shows a different page, move the focus to that page. A screen
/// reader then tells the user about it, and the Tab key continues there.
pub fn focus(id: String) -> Effect(msg) {
  use _, root <- effect.before_paint
  do_focus(root, id)
}

@external(javascript, "../gleamfc_runtime_ffi.mjs", "focus")
fn do_focus(root: Dynamic, id: String) -> Nil {
  let _ = #(root, id)
  Nil
}
