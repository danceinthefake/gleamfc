//// The document of the browser, outside the element that the app controls.

import lustre/effect.{type Effect}

/// Changes the title of the document. The browser shows it in the tab, in the
/// history, and in a bookmark.
///
/// It works only in a browser. On a server, and in a server component, it has
/// no effect: there, put the title in the `<head>` of the page.
pub fn set_title(title: String) -> Effect(msg) {
  use _ <- effect.from
  do_set_title(title)
}

@external(javascript, "../gleamfc_runtime_ffi.mjs", "set_title")
fn do_set_title(title: String) -> Nil {
  let _ = title
  Nil
}
