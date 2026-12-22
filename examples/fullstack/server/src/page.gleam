//// Renders the full HTML page. The SSR server and the SSG build use it.

import gleamfc/hydration
import lustre/attribute
import lustre/component
import lustre/element
import lustre/server_component
import shared/clicker
import shared/counter
import shared/document
import shared/live
import shared/state.{type Model}

pub type Mode {
  /// Client-side rendering: an empty #app. The browser renders all.
  Csr
  /// Server-side rendering: the server renders #app for each request.
  Ssr
  /// Static site generation: the build renders #app once, to a file.
  Ssg
}

pub fn render(model: Model, mode: Mode) -> String {
  let #(name, content, data) = case mode {
    Csr -> #("csr", element.none(), element.none())
    Ssr -> #("ssr", counter.view(model), model_data(model))
    Ssg -> #("ssg", counter.view(model), model_data(model))
  }
  document.view(
    title: "gleamfc full-stack example",
    mode: name,
    content:,
    data:,
  )
  |> element.to_document_string
}

/// Renders the page with server components. The first component is already in
/// the HTML, in a declarative shadow root. Thus, the page shows it before the
/// browser connects.
pub fn render_live() -> String {
  let own =
    component.prerender(
      clicker.component(),
      "lustre-server-component",
      [
        attribute.id("own"),
        server_component.route("/live/own"),
        attribute.attribute("start", "3"),
      ],
      [],
    )
  document.view(
    title: "gleamfc server components",
    mode: "live",
    content: live.view(own:),
    data: element.none(),
  )
  |> element.to_document_string
}

fn model_data(model: Model) -> element.Element(msg) {
  hydration.json_script(id: "model", json: state.to_json(model))
}
