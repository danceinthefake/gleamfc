<p align="center"><img src="https://raw.githubusercontent.com/danceinthefake/gleamfc/main/assets/logo.svg" alt="gleamfc logo" width="240"></p>

# gleamfc

gleamfc means Gleam file components. gleamfc is a community tool for Gleam. It lets you write a [Lustre](https://hexdocs.pm/lustre/) view as a single-file component. A `.gleamfc` file looks like an HTML file: markup, a Gleam `<script>`, and a `<style>`.

The gleamfc compiler changes each `.gleamfc` file into a real `.gleam` module. Then the Gleam compiler compiles the module as usual. gleamfc is not part of the official Gleam project.

<a id="readme-example"></a>
## Example

`src/components/button.gleamfc`:

```html
<script args="label: String, on_press: msg"></script>

<button class="button" on:click={on_press}>{label}</button>

<style>
.button { min-height: 44px; padding: 0 16px; border-radius: 8px; }
</style>
```

`src/components/counter.gleamfc`:

```html
<script args="count: Int">
import components/button
import gleam/int

pub type Msg {
  Increment
}

pub fn init(_flags) -> Int {
  0
}

pub fn update(count: Int, msg: Msg) -> Int {
  case msg {
    Increment -> count + 1
  }
}
</script>

<p>Count: {int.to_string(count)}</p>
{#if count > 9}
  <p>Double digits!</p>
{/if}
<button.view label="+1" on_press={Increment} />
```

`src/app.gleam` is ordinary Gleam:

```gleam
import components/counter
import lustre

pub fn main() {
  let app = lustre.simple(counter.init, counter.update, counter.view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
```

<a id="readme-modes"></a>
## Rendering modes

The generated views call only Lustre, so they compile for JavaScript and for Erlang. One component works for client-side rendering (CSR, a single-page app), server-side rendering (SSR), and static site generation (SSG). The browser takes over (hydrates) the server HTML. A component with local state can also run on the server as a Lustre server component. See [docs/rendering-modes.md](https://github.com/danceinthefake/gleamfc/blob/main/docs/rendering-modes.md) and [examples/fullstack](https://github.com/danceinthefake/gleamfc/tree/main/examples/fullstack).

<a id="readme-start"></a>
## Quick start

You need [Gleam](https://gleam.run/getting-started/installing/) 1.19 or later, Node.js, and Erlang with rebar3. Lustre Dev Tools runs on Erlang, and it builds the page for the browser.

<a id="readme-new"></a>
### A new project

1. Make a project:

   ```sh
   gleam new my_app
   cd my_app
   ```

2. Add gleamfc:

   ```sh
   gleam add gleamfc
   ```

3. Prepare the project. This command adds Lustre, Lustre Dev Tools, the configuration, a first component, and a test for it:

   ```sh
   gleam run -m gleamfc -- init
   ```

   If your app needs pages with their own addresses, use `init --router`. The [tutorial for apps with pages](https://github.com/danceinthefake/gleamfc/blob/main/docs/pages.md) starts with it.

4. Start the app:

   ```sh
   gleam run -m gleamfc -- dev
   ```

5. Open <http://localhost:1234>. Change `src/my_app/app.gleamfc` and save it. The browser shows the change. If the file has an error, the browser and the terminal show its place.

6. Test the app. The first test is in `test/my_app/app_test.gleam`. If you changed the button, change the test too:

   ```sh
   gleam test
   ```

The [tutorial](https://github.com/danceinthefake/gleamfc/blob/main/docs/tutorial.md) continues from here and makes a small app, step by step.

To publish the app, make the `dist` folder. It has the page, the JavaScript, and the styles:

```sh
gleam run -m gleamfc -- compile
gleam run -m lustre/dev build
```

<a id="readme-existing"></a>
### A project that has code

You can use the same steps. `init` does not change your code, but it adds packages and configuration to `gleam.toml`. If you have your own page or server, do not use `init`:

1. Add gleamfc and `lustre` to `[dependencies]`. gleamfc needs Lustre 5.6 or later. If the project has an older version, run `gleam deps update lustre gleam_otp`.
2. Write a `.gleamfc` file in `src`.
3. Compile the components and the app. `watch` does the same each time you save a file.

   ```sh
   gleam run -m gleamfc -- compile
   gleam run -m gleamfc -- watch
   ```

4. Link `priv/static/gleamfc.css` from your HTML page. To write the styles to a different file, add this to `gleam.toml`:

   ```toml
   [tools.gleamfc]
   css = "assets/gleamfc.css"
   ```

If you know Svelte or Vue, read [Come from Svelte or Vue](https://github.com/danceinthefake/gleamfc/blob/main/docs/from-svelte-or-vue.md). If you have Lustre views already, see [Move a Lustre app to gleamfc](https://github.com/danceinthefake/gleamfc/blob/main/docs/migrate.md).

Commit the generated `.gleam` files. In CI, run `gleam run -m gleamfc -- check` to make sure that they are current. `gleam run -m gleamfc -- format` formats the script and the arguments of each component file, and `format --check` examines it in CI.

<a id="readme-syntax"></a>
## Markup syntax

All top-level content outside `<script>` and `<style>` is the markup of the `view` function. The `args` attribute of `<script>` sets the parameters of `view`.

| Syntax | Meaning |
| --- | --- |
| `{expr}` | Show a `String` as text. |
| `<a href={url}>`, `<a class="x {y}">` | Dynamic attributes. |
| `disabled={busy}`, `class:active={on}` | Boolean attributes and conditional classes. |
| `<a {#if is_open}href={url}{/if}>` | Attributes with a condition. |
| `aria-pressed={on}` | ARIA attributes that are true or false take a `Bool`. |
| `on:click={Msg}`, `on:input={Changed}` | Lustre event handlers. |
| `on:submit={Saved}`, `on:submit={Sent(_)}` | A message for a form, without or with the fields of the form. |
| `on:input.debounce(300)={Search}` | Event modifiers: `prevent_default`, `stop_propagation`, `debounce(ms)`, `throttle(ms)`, and `decode` for a handler that is a decoder. |
| `<input {attribute.value(text)} />`, `<input {..attributes} />` | Spread one Lustre `Attribute`, or a list of them. |
| `<input default_value={name} />` | A first value. After that, the browser owns the value of the field. |
| `{#if c}...{:else if d}...{:else}...{/if}` | Conditions. |
| `{#if value is Some(x)}...{:else}...{/if}` | A condition with a Gleam pattern. |
| `{#each items as item, index}...{/each}` | Lists. |
| `{#each items as item}...{:else}...{/each}` | A list, with markup for an empty list. |
| `{#each items as item (item.id)}...{/each}` | Keyed lists. Use a key if the items can change order. |
| `{#case value}{:is Some(x)}...{:is None}...{/case}` | Gleam pattern matching. |
| `{#key value}...{/key}` | Markup that starts again if the value changes. |
| `{@let total = price * count}` | A name for a value in the markup. |
| `{@render element}` | Insert an `Element`. |
| `<button.view label="Add" />` | Call another component. |
| `<panel.view>{#slot title}...{/slot}</panel.view>` | Give a component more than one piece of markup. |
| `{#view pill(text: String)}...{/view}`, `<.pill text="New" />` | A small view in the same file. Other files call it as `<ui.pill />`. |
| `<clicker.element start="3" />` | Use a component with local state. |
| `<script component="my-clicker">` | Make a component with local state: a Lustre component that works with CSR, SSR, and SSG. |

The [spec](https://github.com/danceinthefake/gleamfc/blob/main/docs/spec.md) gives the full rules.

<a id="readme-docs"></a>
## Documents

| Document | Content |
| --- | --- |
| [docs/tutorial.md](https://github.com/danceinthefake/gleamfc/blob/main/docs/tutorial.md) | Make a small app, step by step. Start here. |
| [docs/pages.md](https://github.com/danceinthefake/gleamfc/blob/main/docs/pages.md) | Make an app with pages that have their own addresses, load data from a server, and send a form. |
| [docs/testing.md](https://github.com/danceinthefake/gleamfc/blob/main/docs/testing.md) | Test the functions, the components, and the app with `gleam test`. |
| [docs/from-svelte-or-vue.md](https://github.com/danceinthefake/gleamfc/blob/main/docs/from-svelte-or-vue.md) | One app in Svelte, Vue, and gleamfc, and the steps to move your own component. |
| [docs/migrate.md](https://github.com/danceinthefake/gleamfc/blob/main/docs/migrate.md) | Move an existing Lustre app, one view at a time. |
| [docs/how-it-works.md](https://github.com/danceinthefake/gleamfc/blob/main/docs/how-it-works.md) | The pipeline, with diagrams. |
| [docs/spec.md](https://github.com/danceinthefake/gleamfc/blob/main/docs/spec.md) | The `.gleamfc` format, version 0. |
| [docs/rendering-modes.md](https://github.com/danceinthefake/gleamfc/blob/main/docs/rendering-modes.md) | CSR, SSR, and SSG with one component, and server components. |
| [docs/editors.md](https://github.com/danceinthefake/gleamfc/blob/main/docs/editors.md) | Set up VS Code, Vim, or Neovim. |
| [docs/plan.md](https://github.com/danceinthefake/gleamfc/blob/main/docs/plan.md) | The phases, the decisions, and the open questions. |
| [examples/counter](https://github.com/danceinthefake/gleamfc/tree/main/examples/counter) | A Lustre app with three components (CSR). |
| [examples/tracker](https://github.com/danceinthefake/gleamfc/tree/main/examples/tracker) | An issue tracker: a larger app with pages, loaded data, forms, a dialog, and a chart (CSR). |
| [examples/habits](https://github.com/danceinthefake/gleamfc/tree/main/examples/habits) | A habit tracker: data that stays in the browser, items that you move with the mouse, and keyboard shortcuts (CSR). |
| [examples/timer](https://github.com/danceinthefake/gleamfc/tree/main/examples/timer) | A focus timer: a clock with its own state, a sound, and a chart (CSR). |
| [examples/chat](https://github.com/danceinthefake/gleamfc/tree/main/examples/chat) | A chat for more than one person: a Lustre server component on Erlang, with no compiled JavaScript. |
| [examples/fullstack](https://github.com/danceinthefake/gleamfc/tree/main/examples/fullstack) | One component in CSR, SSR, and SSG, and server components, with a server on the BEAM. |

<a id="readme-development"></a>
## Development

```sh
gleam test                                   # unit tests of the compiler
gleam test --target erlang                   # the same tests on Erlang
cd examples/counter
gleam run -m gleamfc -- compile                  # compile the components and the app
gleam test                                   # render tests
python3 -m http.server 8000                  # serve the example page
```

Then open <http://localhost:8000/>.

This repository pins its tools in `mise.toml`. Run `mise install` to get them.

After a change in the compiler, run `node run.mjs` in [fuzz](https://github.com/danceinthefake/gleamfc/tree/main/fuzz). It compares random components with plain HTML and CSS in Chromium. After a change in the command line, run `node run.mjs` in [quickstart](https://github.com/danceinthefake/gleamfc/tree/main/quickstart). It follows the steps for a new project in an empty folder. After a change in one of the two tutorials, run `node tutorial.mjs` or `node pages.mjs` there.

<a id="readme-status"></a>
## Status

This is the first version, so it needs the feedback of its first users. Before version 1.0.0, a new version can change the markup syntax and the component model. The [changelog](https://github.com/danceinthefake/gleamfc/blob/main/CHANGELOG.md) tells you what to change. Please report a problem or an idea in the [issues](https://github.com/danceinthefake/gleamfc/issues).

Syntax highlighting is available for VS Code, Vim, and Neovim. A language server shows errors, types, and completion while you type. It is tested with Neovim. The VS Code extension does not start it yet, so VS Code shows only the colors and the errors of `watch`. See [Language server](https://github.com/danceinthefake/gleamfc/blob/main/docs/editors.md#editors-lsp).

<a id="readme-license"></a>
## License

MIT. See [LICENSE](https://github.com/danceinthefake/gleamfc/blob/main/LICENSE).
