# Rendering modes: CSR, SSR, and SSG

<a id="modes-problem"></a>
## Problem

A web app must sometimes render in the browser, sometimes on a server for each request, and sometimes once at build time. If each mode needs a different view, the views drift apart, and the browser cannot take over the server HTML.

gleamfc solves this with one rule: a component file gives one plain Gleam view function. That function calls only Lustre, so it compiles for the JavaScript target and for the Erlang target. All three modes use the same function.

<a id="modes-concepts"></a>
## Concepts

- **CSR (client-side rendering).** The server sends a page with an empty root element. The browser runs the app and renders all of the HTML. A single-page application (SPA) uses CSR.
- **SSR (server-side rendering).** The server renders the HTML for each request with `element.to_document_string`. The browser shows the page before JavaScript runs.
- **SSG (static site generation).** A build step renders the HTML once and writes it to files. A static file server sends the files.
- **Hydration.** The browser starts the app on the HTML that SSR or SSG made. Lustre reads the existing DOM and keeps it. It does not render the page again.
- **Model handoff.** The server puts the model in the page as JSON. The browser reads it, so that the first client render is the same as the server HTML.
- **Server component.** A component with local state that runs on the server. The browser shows its view and sends its events through a WebSocket. It does not load the code of the component.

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

If the title changes later in the browser, use the effect `document.set_title` of `gleamfc/document`.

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

After hydration, a new `default_value` does not change the text in a field. If the text must follow the model, put the field in a `{#key}` block. See [Values of form controls](spec.md#spec-template-forms).

<a id="modes-stateful"></a>
### Components with local state

A component file with `<script component="tag-name">` is a Lustre component. Its `element` function renders the custom element. Outside a browser, it also renders the view of the component in a declarative shadow root, with the CSS of the component. Thus, SSR and SSG pages show the component, with styles, before JavaScript runs. In the browser, the first call of `element` defines the custom element, and Lustre hydrates the shadow root. If the app in the browser does not render the element, call `register()` when the page starts.

```html
<clicker.element start="3" />
```

<a id="modes-live"></a>
### Server components

A component file with local state also works as a Lustre server component. The file needs no change, because its `component()` function gives the Lustre app. The state then stays on the server. This is useful for a component that needs a database, or for a view that more than one person sees at the same time.

```mermaid
sequenceDiagram
  participant B as Browser<br/>lustre-server-component
  participant W as WebSocket<br/>live.gleam
  participant C as Component on the server<br/>clicker.component()
  B->>W: connect to /live/own
  W->>C: start and register
  C-->>B: the full view
  B->>C: click
  C->>C: update
  C-->>B: only the changed text
```

1. Start the component on the server:

   ```gleam
   lustre.start_server_component(clicker.component(), Nil)
   ```

2. Connect it to a WebSocket. Lustre has no WebSocket server, so your server does this step. See `examples/fullstack/server/src/live.gleam` for mist.
3. Send the script `lustre-server-component.min.mjs` from the `priv/static` directory of the `lustre` package. It has a size of 16 kB.
4. Put the element in the markup of the page:

   ```html
   <lustre-server-component route="/live/own" start="3"></lustre-server-component>
   ```

The `component()` function takes no start value. If a component needs one, for example a database connection, use an ordinary view and make the Lustre app in a `.gleam` file:

```gleam
lustre.application(session.init, session.update, window.view)
|> lustre.start_server_component(room)
```

`examples/chat` does this. Each visitor has a component, and all components receive the changes of one room.

The full-stack example has two such components on one page. For `/live/own`, the server starts a component for each connection and stops it when the connection closes. For `/live/shared`, all connections use one component. Thus, a click in one window changes all windows.

To show the component before the browser connects, render it with `component.prerender`, as in `page.gleam`. Do this only if the first view is the same for each visitor.

Apply these rules:

1. Compare the `Origin` header with the `Host` header before you open the WebSocket. A browser permits a page of another web site to connect to your server. The example does this check.
2. Do not use effects that need the browser, for example local storage. They run on the server.
3. If an event handler has its own decoder, add the fields that it reads, for example `{event.on("click", decoder) |> server_component.include(["target.id"])}`. The browser sends only these fields.
4. Do not give `value` to a text input. Lustre sends `value` to the browser after each event, and this answer is late. Thus, it removes the letters that the person types in the meantime. Use an input without `value`, and read the text from the form with `on:submit`. See `examples/chat/src/chat/ui/window.gleamfc`.
5. Each event goes through the network. If a text input has `on:input`, use a modifier such as `on:input.debounce(300)` to send fewer events. A modifier does not correct the problem of rule 4.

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
| `node e2e.mjs` | 38 browser checks pass. CSR renders and reacts. SSR and SSG send HTML before JavaScript. Hydration changes no node in `#app`. Clicks work after hydration. A component with local state renders in each mode, is styled before JavaScript runs, keeps its server-rendered button, and keeps its state when the parent renders again. In a keyed list, two such components change order and keep their state. A server component reacts to clicks, a shared one changes in two windows, and a page of another web site cannot connect. |
