# Rendering modes: CSR, SSR, and SSG

<a id="modes-problem"></a>
## Problem

A web app must sometimes render in the browser, sometimes on a server for each request, and sometimes once at build time. If each mode needs a different view, the views drift apart, and the browser cannot take over the server HTML.

gleamfc solves this with one rule: a component file gives one plain Gleam view function. That function calls only Lustre, so it compiles for the JavaScript target and for the Erlang target. All three modes use the same function.

<a id="modes-concepts"></a>
## Concepts

CSR (client-side rendering)
: The server sends a page with an empty root element. The browser runs the app and renders all of the HTML. A single-page application (SPA) uses CSR.

SSR (server-side rendering)
: The server renders the HTML for each request with `element.to_document_string`. The browser shows the page before JavaScript runs.

SSG (static site generation)
: A build step renders the HTML once and writes it to files. A static file server sends the files.

Hydration
: The browser starts the app on the HTML that SSR or SSG made. Lustre reads the existing DOM and keeps it. It does not render the page again.

Model handoff
: The server puts the model in the page as JSON. The browser reads it, so that the first client render is the same as the server HTML.

<a id="modes-mechanism"></a>
## Mechanism

<a id="modes-flow"></a>
### One view, three modes

```mermaid
flowchart TB
  C["counter.gleamfc"] -->|gleamfc| V["counter.gleam<br/>pub fn view(model)"]
  V --> CSR["CSR<br/>browser: lustre.start on empty #app"]
  V --> SSR["SSR<br/>server: view → to_document_string<br/>for each request"]
  V --> SSG["SSG<br/>build: view → to_document_string<br/>→ dist/*.html"]
  SSR --> H["Browser: lustre.start on the HTML<br/>(hydration)"]
  SSG --> H
```

<a id="modes-packages"></a>
### The package layout

Gleam compiles a package for one target at a time. Thus, a full-stack app uses three packages. The example in `examples/fullstack` has this layout:

```mermaid
flowchart LR
  subgraph shared["shared (both targets)"]
    S1["state.gleam<br/>Model, update, JSON"]
    S2["counter.gleamfc"]
    S3["document.gleamfc<br/>the HTML page"]
  end
  subgraph client["client (JavaScript)"]
    C1["client.gleam<br/>read model, lustre.start"]
  end
  subgraph server["server (Erlang)"]
    R1["server.gleam<br/>SSR with mist"]
    R2["ssg.gleam<br/>writes dist/"]
    R3["page.gleam<br/>renders document"]
  end
  shared --> client
  shared --> server
```

| Package | Target | Job |
| --- | --- | --- |
| `shared` | Both | The model, the component files, and the page shell. Run gleamfc here. |
| `client` | JavaScript | Reads the model from the page and starts Lustre on `#app`. |
| `server` | Erlang | Renders pages for each request (SSR) and writes static pages (SSG). It also sends the CSS and the compiled client. |

Code in `shared` must compile for both targets. Do not use JavaScript-only or Erlang-only FFI in a shared component. If you do, the Gleam compiler gives an error for the other target.

<a id="modes-shell"></a>
### The page shell

A component file can describe a full HTML page. A `<script>` or `<style>` tag in the markup is an ordinary element. gleamfc copies its content without changes, so the page can load the client:

```html
<script args="title: String, content: Element(msg), data: Element(msg)">
import lustre/element.{type Element}
</script>

<html lang="en">
  <head>
    <title>{title}</title>
    <link rel="stylesheet" href="/gleamfc.css" />
  </head>
  <body>
    <div id="app">{@render content}</div>
    {@render data}
    <script type="module">
      import { main } from "/js/client/client.mjs";
      main();
    </script>
  </body>
</html>
```

For CSR, the server renders the shell with `element.none()` as the content. For SSR and SSG, it renders the shell with the view of the component.

<a id="modes-handoff"></a>
### The model handoff

The module `gleamfc/hydration` has two functions:

| Function | Where | Job |
| --- | --- | --- |
| `json_script(id:, json:)` | Server and build | Makes `<script type="application/json">`. It escapes `<`, `>`, and `&`, so that a string in the JSON cannot close the element. |
| `read_json_script(id)` | Browser | Reads the text of that element. On the server, the result is `Error(Nil)`. |

The client uses the model from the page if it exists. Otherwise, it uses the initial model. Thus, one client works for all three modes:

```gleam
let model =
  hydration.read_json_script("model")
  |> result.try(state.from_json)
  |> result.unwrap(state.init(0))
let assert Ok(_) = lustre.start(app, "#app", model)
```

<a id="modes-hydration-rules"></a>
### Exact hydration

Lustre matches the server HTML to the first client render node by node, in order. gleamfc generates views that give the same nodes on both sides:

1. An empty control block branch is `element.fragment([])`. On a server, `element.none()` renders nothing, but in a browser it is an empty text node, and the siblings that follow then move.
2. Adjacent text and expressions become one text node, as in the HTML that the browser parses.
3. Markup that a browser changes is an error, for example a `<tr>` directly in a `<table>`. See [Nesting rules](spec.md#spec-template-nesting).

If you use `{@render ...}` in an SSR page, follow the same rules in your own code: use `element.fragment([])`, not `element.none()`, for an empty part.

<a id="modes-stateful"></a>
### Components with local state

A component file with `<script component="tag-name">` is a Lustre component. Its `element` function renders the custom element. Outside a browser, it also renders the view of the component in a declarative shadow root, with the CSS of the component. Thus, SSR and SSG pages show the component, with styles, before JavaScript runs. In the browser, call `register()` before the app starts. Lustre then hydrates the shadow root.

```html
<clicker.element start="3" />
```

<a id="modes-css"></a>
### Styles

gleamfc writes the CSS of all components to one file, for example `priv/static/gleamfc.css`. All three modes link that file. The scope class names depend only on the module name. Thus, the server HTML and the client render have the same classes.

<a id="modes-cli"></a>
### The gleamfc command on each target

`gleam run -m gleamfc -- build` works on the JavaScript target and on the Erlang target. The command uses `gleam format` through a scratch file in `build/gleamfc`. On Erlang, it needs Erlang and rebar3. The `mise.toml` file of this repository pins both.

<a id="modes-proof"></a>
## Proof

Run these commands in `examples/fullstack`:

| Command | What it shows |
| --- | --- |
| `cd shared && gleam run -m gleamfc -- build` | gleamfc runs on the Erlang target. |
| `cd client && gleam build` | The shared components compile for JavaScript. |
| `cd server && gleam run -m ssg` | The SSG build writes `dist/index.html` and `dist/ten/index.html`. |
| `node e2e.mjs` | 27 browser checks pass. CSR renders and reacts. SSR and SSG send HTML before JavaScript. Hydration changes no node in `#app`. Clicks work after hydration. A component with local state renders in each mode, is styled before JavaScript runs, keeps its server-rendered button, and keeps its state when the parent renders again. In a keyed list, two such components change order and keep their state. |
