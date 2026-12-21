//// Helpers that pass data from the server render to the client.
////
//// For server-side rendering (SSR) and static site generation (SSG), the
//// client must start with the same model as the server, so that Lustre can
//// take over the server HTML. Put the model in the page as JSON with
//// `json_script`. In the browser, read it with `read_json_script`, then
//// decode it in `init`.

import gleam/string
import lustre/attribute
import lustre/element.{type Element}

/// Makes `<script type="application/json" id="...">` with `json` as its
/// content. The function escapes `<`, `>`, and `&`, so a string in the JSON
/// cannot close the script element.
pub fn json_script(id id: String, json json: String) -> Element(msg) {
  element.unsafe_raw_html(
    "",
    "script",
    [attribute.type_("application/json"), attribute.id(id)],
    escape_json(json),
  )
}

/// Escapes the characters that can end a script element or confuse an HTML
/// parser. The result is still the same JSON value.
pub fn escape_json(json: String) -> String {
  json
  |> string.replace("&", "\\u0026")
  |> string.replace("<", "\\u003c")
  |> string.replace(">", "\\u003e")
  |> string.replace("\u{2028}", "\\u2028")
  |> string.replace("\u{2029}", "\\u2029")
}

/// Reads the text of the element with the ID `id` in the current page. It
/// works only in a browser. On the server, and if no such element exists,
/// the result is an error.
@external(javascript, "../gleamfc_runtime_ffi.mjs", "read_text")
pub fn read_json_script(id: String) -> Result(String, Nil) {
  let _ = id
  Error(Nil)
}
