# How gfc works

<a id="how-problem"></a>
## Problem

Lustre is a front-end framework for Gleam. In Lustre, a view is a Gleam function that returns a tree of elements. A view for a real page is a deep tree of nested function calls. Its markup, its logic, and its styles are in different places.

gfc (Gleam file components) is a community tool for Gleam. It gives you one file per component, and the file looks like HTML. The gfc compiler changes that file into a normal Gleam module, so the Gleam compiler and Lustre do all other work.

<a id="how-concepts"></a>
## Concepts

Component file
: A `.gleamfc` file. It looks like an HTML file: markup, one `<script>` block, and one `<style>` block. All top-level content outside the two blocks is the markup. The [spec](spec.md#spec-file) gives the full rules.

Generated module
: The `.gleam` file that gfc writes next to the component file. You commit it with your code. Do not edit it.

View function
: The function `view` in the generated module. gfc makes it from the markup. It returns a Lustre `Element`.

Scope class
: A class such as `gfc-components-button`. gfc adds it to each element of a component and to each CSS selector of that component. Thus, the styles of one component do not change other components.

<a id="how-mechanism"></a>
## Mechanism

<a id="how-pipeline"></a>
### The pipeline

gfc is a source-to-source compiler. It does not replace the Gleam compiler. It runs before the Gleam compiler.

```mermaid
flowchart LR
  A["button.gleamfc"] --> B["File parser<br/>(sfc.gleam)"]
  B -- "script" --> E["Code generator<br/>(codegen.gleam)"]
  B -- "markup" --> C["Markup parser<br/>(template.gleam)"]
  C -- "node tree" --> E
  B -- "style" --> D["CSS scoper<br/>(css.gleam)"]
  E --> F["button.gleam"]
  D --> G["priv/static/gfc.css"]
  F --> H["gleam build"]
  H --> I["JavaScript for the browser"]
```

1. The file parser reads the file like HTML. It takes out the top-level `<script>` and `<style>` blocks and records their line and column, for error messages.
2. The markup parser changes all other top-level content into a tree of nodes: elements, text, expressions, and control blocks. The file parser and the markup parser use one cursor, so each error has the correct line and column.
3. The code generator writes the module: a header, the imports, the script, and the view function. Then gfc formats the module with `gleam format`.
4. The CSS scoper adds the scope class to each selector. gfc writes the CSS of all components to one file.
5. `gleam build` compiles the generated modules with all other Gleam code.

<a id="how-mapping"></a>
### From a component file to a module

Each part goes to a different place. The script goes into the module without changes. The markup becomes the body of `view`. The style goes to the CSS file.

```mermaid
flowchart TB
  subgraph source["counter.gleamfc"]
    S1["&lt;script args=&quot;model: Model&quot;&gt;<br/>types, init, update"]
    T1["top-level markup"]
    Y1["&lt;style&gt;<br/>CSS"]
  end
  subgraph module["counter.gleam"]
    H2["header comment"]
    I2["imports that gfc needs"]
    S2["script, unchanged"]
    V2["pub fn view(model model: Model)"]
  end
  S1 --> S2
  T1 --> V2
  Y1 --> CSS["gfc.css<br/>.count.gfc-components-counter"]
```

This markup, with `<script args="model: Model">`:

```html
<p class="count">Count: {int.to_string(model.count)}</p>
<button.view label="+1" on_press={Increment} />
```

gives this view function (shortened):

```gleam
pub fn view(model model: Model) {
  gfc_element.fragment([
    gfc_element.element(
      "p",
      [
        gfc_attribute.attribute("class", "count"),
        gfc_attribute.class("gfc-components-counter"),
      ],
      [
        gfc_element.text("Count: "),
        gfc_element.text(int.to_string(model.count)),
      ],
    ),
    button.view(label: "+1", on_press: Increment),
  ])
}
```

<a id="how-runtime"></a>
### At run time

gfc adds no run-time library to views. The generated code calls Lustre only. The same view works for client-side rendering, server-side rendering, and static site generation. See [Rendering modes: CSR, SSR, and SSG](rendering-modes.md). A component file fits the Lustre model-view-update loop: the script defines `init` and `update`, and gfc makes `view`.

```mermaid
sequenceDiagram
  participant U as User
  participant L as Lustre runtime
  participant C as counter.gleam
  L->>C: init(Nil)
  C-->>L: Model(count: 0, ...)
  L->>C: view(model)
  C-->>L: Element tree
  L->>U: Show the page
  U->>L: Click "+1"
  L->>C: update(model, Increment)
  C-->>L: Model(count: 1, ...)
  L->>C: view(model)
  L->>U: Update the page
```

<a id="how-files"></a>
### The source files

| File | Job |
| --- | --- |
| `src/gfc.gleam` | The command line interface: `build`, `check`, `compile`, `watch`, and `help`. |
| `src/gfc/compiler.gleam` | The pipeline for one file. It has no side effects. |
| `src/gfc/sfc.gleam` | The file parser. It takes out the blocks. |
| `src/gfc/template.gleam` | The markup parser and the node tree. |
| `src/gfc/codegen.gleam` | The code generator. |
| `src/gfc/css.gleam` | The CSS scoper. |
| `src/gfc/cursor.gleam` | The read position that the parsers share. |
| `src/gfc/text.gleam` | Text helpers: splitting, escaping, and character references. |
| `src/gfc/diagnostic.gleam` | Error messages with a line and a column. |
| `src/gfc/sourcemap.gleam` | Maps a Gleam error in a generated module back to the component file. See [Error mapping](spec.md#spec-errors). |
| `src/gfc/hydration.gleam` | The model handoff for SSR and SSG: `json_script` and `read_json_script`. |
| `src/gfc/component.gleam` | `render`: draws a component with local state, with a declarative shadow root outside the browser. |
| `src/gfc_ffi.mjs`, `src/gfc_ffi.erl` | Run a program (`gleam format`, `gleam build`), wait, and set the exit code, on JavaScript and on Erlang. |
| `src/gfc_runtime_ffi.mjs` | Browser side of the runtime helpers. |

<a id="how-decisions"></a>
### Design decisions

1. **The script is not parsed.** gfc copies the script as text. Thus, each Gleam feature works in a script, and the Gleam compiler gives the type errors.
2. **Imports are reused.** If the script imports `lustre/element`, the generated code uses the alias of the script. Otherwise, gfc adds an import with a `gfc_` alias, so that it cannot hide a name in your code.
3. **Parameters get labels.** gfc adds a label to each view parameter. Thus, `<button.view label="Add" />` becomes the call `button.view(label: "Add")`.
4. **The output is formatted.** gfc runs `gleam format` on each module through a scratch file. This works on JavaScript and on Erlang. Thus, `gleam format --check` in your CI accepts the generated modules.
5. **gfc never overwrites your code.** gfc writes a `.gleam` file only if the file does not exist or starts with the gfc header.

<a id="how-proof"></a>
## Proof

These commands show that the pipeline works. Run them from the repository root.

| Command | What it shows |
| --- | --- |
| `gleam test` and `gleam test --target erlang` | 57 unit tests pass on both targets: the file parser, the markup parser, the code generator, the CSS scoper, the source map, and the runtime helpers. |
| `cd examples/counter && gleam run -m gfc -- build` | gfc compiles the two example components. |
| `cd examples/counter && gleam build` | The Gleam compiler accepts the generated modules with zero warnings. |
| `cd examples/counter && gleam test` | The views render to the expected HTML. |
| `cd examples/counter && gleam run -m gfc -- check` | The committed modules are current. |
| `cd examples/fullstack && node e2e.mjs` | CSR, SSR, and SSG work in Chromium. See [Proof](rendering-modes.md#modes-proof). |
| `cd examples/counter && node browser_test.mjs` | In Chromium, the buttons, the input, and the scoped styles work. Start `python3 -m http.server 8000` first. |
