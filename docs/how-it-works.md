# How gleamfc works

<a id="how-problem"></a>
## Problem

Lustre is a front-end framework for Gleam. In Lustre, a view is a Gleam function that returns a tree of elements. A view for a real page is a deep tree of nested function calls. Its markup, its logic, and its styles are in different places.

gleamfc (Gleam file components) is a community tool for Gleam. It gives you one file per component, and the file looks like HTML. The gleamfc compiler changes that file into a normal Gleam module, so the Gleam compiler and Lustre do all other work.

<a id="how-concepts"></a>
## Concepts

- **Component file.** A `.gleamfc` file. It looks like an HTML file: markup, one `<script>` block, and one `<style>` block. All top-level content outside the two blocks is the markup. The [spec](spec.md#spec-file) gives the full rules.
- **Generated module.** The `.gleam` file that gleamfc writes next to the component file. You commit it with your code. Do not edit it.
- **View function.** The function `view` in the generated module. gleamfc makes it from the markup. It returns a Lustre `Element`.
- **Scope class.** A class such as `gleamfc-components-button`. gleamfc adds it to each element of a component that a page can show, and to each CSS selector of that component. Thus, the styles of one component do not change other components.

<a id="how-mechanism"></a>
## Mechanism

<a id="how-pipeline"></a>
### The pipeline

gleamfc is a source-to-source compiler. It does not replace the Gleam compiler. It runs before the Gleam compiler.

```mermaid
flowchart LR
  A["button.gleamfc"] --> B["File parser<br/>(sfc.gleam)"]
  B -- "script" --> E["Code generator<br/>(codegen.gleam)"]
  B -- "markup" --> C["Markup parser<br/>(template.gleam)"]
  C -- "node tree" --> E
  B -- "style" --> D["CSS scoper<br/>(css.gleam)"]
  E --> F["button.gleam"]
  D --> G["priv/static/gleamfc.css"]
  F --> H["gleam build"]
  H --> I["JavaScript for the browser"]
```

1. The file parser reads the file like HTML. It takes out the top-level `<script>` and `<style>` blocks and records their line and column, for error messages.
2. The markup parser changes all other top-level content into a tree of nodes: elements, text, expressions, and control blocks. The file parser and the markup parser use one cursor, so each error has the correct line and column. They stop at the first error. Only then, they read the file one more time and go on after each error, to find all errors of the file. See [Errors in one file](spec.md#spec-cli-errors-one-file).
3. The code generator writes the module: a header, the imports, the script, and one function for each view. Then gleamfc formats the module with `gleam format`.
4. The CSS scoper adds the scope class to each selector. gleamfc writes the CSS of all components to one file.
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
    I2["imports that gleamfc needs"]
    S2["script, unchanged"]
    V2["pub fn view(model model: Model)"]
  end
  S1 --> S2
  T1 --> V2
  Y1 --> CSS["gleamfc.css<br/>.count.gleamfc-components-counter"]
```

This markup, with `<script args="model: Model">`:

```html
<p class="count">Count: {int.to_string(model.count)}</p>
<button.view label="+1" on_press={Increment} />
```

gives this view function, if the `<style>` of the file has a rule:

```gleam
pub fn view(model model: Model) {
  gleamfc_element.fragment([
    gleamfc_element.element(
      "p",
      [
        gleamfc_attribute.attribute("class", "count"),
        gleamfc_attribute.class("gleamfc-components-counter"),
      ],
      [gleamfc_element.text("Count: " <> { int.to_string(model.count) })],
    ),
    button.view(label: "+1", on_press: Increment),
  ])
}
```

<a id="how-runtime"></a>
### At run time

gleamfc adds almost no run-time code to views. The generated code calls Lustre. Only an event with modifiers and no handler, and a component with local state, use small helpers of gleamfc. The same view works for client-side rendering, server-side rendering, and static site generation. See [Rendering modes: CSR, SSR, and SSG](rendering-modes.md). A component file fits the Lustre model-view-update loop: the script defines `init` and `update`, and gleamfc makes `view`.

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
| `src/gleamfc.gleam` | The command line interface: `init`, `dev`, `build`, `check`, `compile`, `watch`, `format`, `lsp`, and `help`. |
| `src/gleamfc/project.gleam` | The configuration in `gleam.toml`. |
| `src/gleamfc/starter.gleam` | The files of a new project, and the rules that protect the code of the user. |
| `src/gleamfc/dev.gleam` | The scripts of `dev`. See [The development server](spec.md#spec-cli-dev). |
| `src/gleamfc/compiler.gleam` | The pipeline for one file. It has no side effects. |
| `src/gleamfc/sfc.gleam` | The file parser. It takes out the blocks. |
| `src/gleamfc/template.gleam` | The markup parser and the node tree. |
| `src/gleamfc/other_syntax.gleam` | The messages for the syntax of other frameworks. See [Attributes from other frameworks](spec.md#spec-template-other-syntax). |
| `src/gleamfc/html_names.gleam` | The names of the elements, the events, and the Boolean attributes of HTML. |
| `src/gleamfc/nesting.gleam` | The nesting rules of the HTML parser in a browser. See [Nesting rules](spec.md#spec-template-nesting). |
| `src/gleamfc/codegen.gleam` | The code generator. |
| `src/gleamfc/css.gleam` | The CSS scoper. |
| `src/gleamfc/misplaced_title.gleam` | The warning for a `<title>` that does not change the title of the page. |
| `src/gleamfc/unfinished.gleam` | Finds an operator with no value and a bracket with no pair in Gleam code. |
| `src/gleamfc/misspelled.gleam` | The warnings for a class in the markup that is probably a misspelled class of the style. |
| `src/gleamfc/unused.gleam` | The warnings for style selectors that match no element, and for keyframes with no animation. |
| `src/gleamfc/cursor.gleam` | The read position that the parsers share. |
| `src/gleamfc/text.gleam` | Text helpers: splitting, names, and escaping. |
| `src/gleamfc/formatter.gleam` | Runs `gleam format` on a generated module or on the script of a component file. It also formats the arguments. |
| `src/gleamfc/entities.gleam` | HTML character references, for example `&copy;`. |
| `src/gleamfc/diagnostic.gleam` | Error messages with a line and a column. |
| `src/gleamfc/stale.gleam` | Finds the messages of Gleam that can be wrong, because a component file has an error and its module is old. See [Errors in more than one file](spec.md#spec-cli-errors). |
| `src/gleamfc/sourcemap.gleam` | Maps a Gleam error in a generated module back to the component file. See [Error mapping](spec.md#spec-errors). |
| `src/gleamfc/language_server.gleam` | The language server. It is between the editor and `gleam lsp`. See [Language server](editors.md#editors-lsp). |
| `src/gleamfc/language_server/positions.gleam` | Changes a position of the editor to a position in the generated module, and back. |
| `src/gleamfc/language_server/names.gleam` | Finds the names in a generated module that belong together, for example the label and the parameter of one argument. |
| `src/gleamfc/language_server/search.gleam` | Finds each place of a name, for a rename and for a list of references. |
| `src/gleamfc/language_server/actions.gleam` | Changes the code actions of `gleam lsp` so that they edit the component file. |
| `src/gleamfc/language_server/compiled.gleam` | Follows which text of each module `gleam lsp` compiled last, so that no edit for an earlier text goes to the editor. |
| `src/gleamfc/language_server/corrections.gleam` | Corrects code from other frameworks, for example `@click="save"`. |
| `src/gleamfc/language_server/binding.gleam` | Changes `bind:value` and `v-model` to a value and an event. |
| `src/gleamfc/language_server/element_text.gleam` | Finds the start tag, the attributes, and the end tag of an element in a text that is not correct yet. |
| `src/gleamfc/language_server/case_to_if.gleam` | Changes a `{#case}` block with an empty branch to an `{#if}`. |
| `src/gleamfc/language_server/messages.gleam` | Adds a missing message to `Msg` and `update`. |
| `src/gleamfc/language_server/new_value.gleam` | Writes the branch of a message that gives a new value to a field. |
| `src/gleamfc/language_server/new_view.gleam` | Moves selected markup into a new `{#view}`. |
| `src/gleamfc/language_server/blocks.gleam` | Finds the tags of blocks and changes the indentation, for the actions `case_to_if` and `new_view`. |
| `src/gleamfc/language_server/place.gleam` | Finds the place of the cursor in markup that is not complete. |
| `src/gleamfc/language_server/complete_text.gleam` | Closes all that is open at the cursor and leaves out the finished parts above it, so that `gleam lsp` can give a list of names for text that is not complete. |
| `src/gleamfc/language_server/patterns.gleam` | Writes a block as a `case` with a missing pattern, so that an action of `gleam lsp` gives the list of patterns. |
| `src/gleamfc/language_server/markup.gleam` | Makes the completion list for a place in the markup. |
| `src/gleamfc/language_server/hover.gleam` | Makes the text about a name in the markup. |
| `src/gleamfc/language_server/components.gleam` | Finds the component or the Gleam function that a tag calls, with its arguments and its comment. |
| `src/gleamfc/language_server/html.gleam` | Lists the attributes and the events of HTML, and the addresses of their reference pages. |
| `src/gleamfc/language_server/definition.gleam` | Finds the rules of a class in the markup. |
| `src/gleamfc/language_server/classes.gleam` | Renames a class, and finds its uses, in the markup and in the style. |
| `src/gleamfc/language_server/outline.gleam` | Makes the outline of a component file. |
| `src/gleamfc/language_server/style.gleam` | Reads the classes and their rules in a style. |
| `src/gleamfc/language_server/tokens.gleam` | Finds the places of a name that `gleam lsp` omits, for example in a guard. |
| `src/gleamfc/language_server/json_value.gleam` | JSON messages as values, with each unknown field kept. |
| `src/gleamfc/hydration.gleam` | The model handoff for SSR and SSG: `json_script` and `read_json_script`. |
| `src/gleamfc/component.gleam` | `render`: draws a component with local state, with a declarative shadow root outside the browser. |
| `src/gleamfc/document.gleam` | `set_title` and `focus`: effects for the title of the document and for the keyboard focus. |
| `src/gleamfc/event.gleam` | `only`: an event with modifiers and no handler. |
| `src/gleamfc_text_ffi.mjs`, `src/gleamfc_text_ffi.erl` | Split a text into characters quickly. |
| `src/gleamfc_ffi.mjs`, `src/gleamfc_ffi.erl` | Run a program (`gleam format`, `gleam build`, `gleam lsp`), wait, and set the exit code, on JavaScript and on Erlang. |
| `src/gleamfc_runtime_ffi.mjs` | Browser side of the runtime helpers. |

<a id="how-decisions"></a>
### Design decisions

1. **The script is not parsed.** gleamfc copies the script as text. Thus, each Gleam feature works in a script, and the Gleam compiler gives the type errors.
2. **Imports are reused.** If the script imports `lustre/element`, the generated code uses the alias of the script. Otherwise, gleamfc adds an import with a `gleamfc_` alias, so that it cannot hide a name in your code.
3. **Parameters get labels.** gleamfc adds a label to each view parameter. Thus, `<button.view label="Add" />` becomes the call `button.view(label: "Add")`.
4. **The output is formatted.** gleamfc runs `gleam format` on each module through a scratch file. This works on JavaScript and on Erlang. Thus, `gleam format --check` in your CI accepts the generated modules.
5. **gleamfc never overwrites your code.** gleamfc writes a `.gleam` file only if the file does not exist or starts with the gleamfc header.

<a id="how-proof"></a>
## Proof

This command runs all checks. Run `mise install` first, and `npx playwright install chromium` if Chromium for Playwright is not there.

```sh
node check/run.mjs
```

It copies the files of the repository to `build/check/` and runs everything in the copy. Thus, a file that exists only on your computer cannot hide an error. The output has one line for each check, and the last lines of the log if a check fails. The exit code is then 1.

| Option | Effect |
| --- | --- |
| `--quick` | Omit the two tutorials and the quick start. They need most of the time, because Hex, the package server, limits the requests. |
| `--only=NAME,NAME` | Run only these checks. A wrong name shows the list. |

The checks also make sure that the formatting is correct, that the committed modules are current, that the oldest permitted packages and a common older version of the standard library work, and that no file has your user name, your email address, or your home directory. If `docgraph` is not installed, the program omits the check of the links between the documents.

You can also run each part from the repository root:

| Command | What it shows |
| --- | --- |
| `gleam test` and `gleam test --target erlang` | 427 unit tests pass on both targets: the file parser, the markup parser, the code generator, the CSS scoper, the source map, the language server, the runtime helpers, and the command line. |
| `node check/snippets.mjs` | The code examples in the documents compile, also those in the tables of the syntax. If the text shows the generated code, gleamfc generates the same code. A new example, or a new table with markup, needs an entry in `check/snippets_context.mjs`. |
| `cd fuzz && node run.mjs` | Random components give the same page as plain HTML and CSS in Chromium, error positions are correct, files with errors do not crash the compiler, each known error gives one message, and the language server gives correct places during random edits. |
| `cd quickstart && node run.mjs` | The steps for a new project work in an empty folder, and the browser shows each change and each error. |
| `cd quickstart && node tutorial.mjs` | Each step of the [tutorial](tutorial.md) works, and the messages are the same as in the text. |
| `cd quickstart && node pages.mjs` | Each step of the [tutorial for apps with pages](pages.md) works: links, the Back button, addresses, loaded data, a form, and two kinds of server. The tests of [Test an app](testing.md) pass too. |
| `cd editors/test && npm test` | The editors highlight the syntax, and the language server gives correct positions on both targets and in Neovim. If a new version of Gleam changes a message that gleamfc reads for a hint or an action, a test fails. |
| `cd examples/counter && gleam run -m gleamfc -- build` | gleamfc compiles the three example components. |
| `cd examples/counter && gleam build` | The Gleam compiler accepts the generated modules with zero warnings. |
| `cd examples/counter && gleam test` | The views render to the expected HTML. |
| `cd examples/counter && gleam run -m gleamfc -- check` | The committed modules are current. |
| `cd examples/fullstack && node e2e.mjs` | CSR, SSR, and SSG work in Chromium. See [Proof](rendering-modes.md#modes-proof). |
| `cd examples/counter && node browser_test.mjs` | In Chromium, the buttons, the input, the slots, and the scoped styles work. Start `python3 -m http.server 8000` first. |
| `cd examples/chat && gleam test && node e2e.mjs` | Two windows use one chat. The state is on the server, and a page of another web site cannot connect. |
| `cd examples/habits && gleam test && node browser_test.mjs` | The browser keeps the data after a reload. The mouse and the keyboard change the order of a list, and the focus stays. Start the server first. |
| `cd examples/timer && gleam test && node browser_test.mjs` | A component with local state sends an event to the app. A new clock starts again, and the old one stops. Start the server first. |
| `cd examples/tracker && gleam test && node browser_test.mjs` | A larger app works: page links, loaded data, search, sort, forms, a dialog, and a chart. Start the server first. |
