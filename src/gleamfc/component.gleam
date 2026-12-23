//// Helpers for component files with local state. gleamfc calls them from the
//// code that it generates for `<script component="tag-name">`.

import lustre.{type App}
import lustre/attribute.{type Attribute}
import lustre/component
import lustre/element.{type Element}

/// Renders a Lustre component as its custom element.
///
/// - In a browser, the result is the custom element only. The first call
///   defines the custom element, and the component then renders itself.
/// - On a server or in a build, the result also has the view of the
///   component in a declarative shadow root. Thus, SSR and SSG pages show
///   the component before JavaScript runs, and the browser hydrates it.
pub fn render(
  app: App(Nil, model, message),
  tag: String,
  attributes: List(Attribute(msg)),
  children: List(Element(msg)),
) -> Element(msg) {
  case lustre.is_browser() {
    True -> {
      let _ = case lustre.is_registered(tag) {
        True -> Ok(Nil)
        False -> lustre.register(app, tag)
      }
      element.element(tag, attributes, children)
    }
    False ->
      component.prerender(app, tag, coerce(attributes), coerce(children))
      |> coerce
  }
}

/// Changes the message type of a value without changes to the value.
///
/// `component.prerender` returns an element with the message type of the
/// component, but the parent needs its own message type. This is safe only
/// outside a browser: there, Lustre turns the element into an HTML string,
/// and no event handler can run.
@external(erlang, "gleamfc_ffi", "identity")
@external(javascript, "../gleamfc_runtime_ffi.mjs", "identity")
fn coerce(value: a) -> b
