<p align="center"><img src="assets/logo.svg" alt="gleamfc logo" width="240"></p>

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

The generated views call only Lustre, so they compile for JavaScript and for Erlang. One component works for client-side rendering (CSR, a single-page app), server-side rendering (SSR), and static site generation (SSG). The browser takes over (hydrates) the server HTML. A component with local state can also run on the server as a Lustre server component. See [docs/rendering-modes.md](docs/rendering-modes.md) and [examples/fullstack](examples/fullstack).

<a id="readme-start"></a>
## Quick start

gleamfc runs on the JavaScript target (Node.js) and on the Erlang target. You need Gleam 1.19 or later. This repository pins its tools in `mise.toml`: Gleam, Node.js, Erlang, and rebar3. Run `mise install` to get them.

1. Add Lustre and gleamfc to your project. gleamfc is not on Hex yet. Use a path or a git dependency.

   ```toml
   [dependencies]
   lustre = ">= 5.8.0 and < 6.0.0"

   [dev_dependencies]
   gleamfc = { path = "../gleamfc" }
   ```

   If you use a component with local state, or an event with no handler such as `on:submit.prevent_default`, put gleamfc in `[dependencies]`. The generated code then calls a small helper of gleamfc.

2. Write `.gleamfc` files in `src`.
3. Compile the component files:

   ```sh
   gleam run -m gleamfc -- build
   ```

4. Build your app as usual:

   ```sh
   gleam build
   ```

   You can also do steps 3 and 4 with one command. `compile` shows each type error at its line in the `.gleamfc` file. `watch` does the same each time you save a file.

   ```sh
   gleam run -m gleamfc -- compile
   gleam run -m gleamfc -- watch
   ```

5. Link `priv/static/gleamfc.css` from your HTML page.

Commit the generated `.gleam` files. In CI, run `gleam run -m gleamfc -- check` to make sure that they are current.

<a id="readme-syntax"></a>
## Markup syntax

All top-level content outside `<script>` and `<style>` is the markup of the `view` function. The `args` attribute of `<script>` sets the parameters of `view`.

| Syntax | Meaning |
| --- | --- |
| `{expr}` | Show a `String` as text. |
| `<a href={url}>`, `<a class="x {y}">` | Dynamic attributes. |
| `disabled={busy}`, `class:active={on}` | Boolean attributes and conditional classes. |
| `aria-pressed={on}` | ARIA attributes that are true or false take a `Bool`. |
| `on:click={Msg}`, `on:input={Changed}` | Lustre event handlers. |
| `on:submit={Saved}`, `on:submit={Sent(_)}` | A message for a form, without or with the fields of the form. |
| `on:input.debounce(300)={Search}` | Event modifiers: `prevent_default`, `stop_propagation`, `debounce(ms)`, `throttle(ms)`, and `decode` for a handler that is a decoder. |
| `<input {attribute.value(text)} />` | Spread one Lustre `Attribute`. |
| `{#if c}...{:else if d}...{:else}...{/if}` | Conditions. |
| `{#each items as item, index}...{/each}` | Lists. |
| `{#each items as item}...{:else}...{/each}` | A list, with markup for an empty list. |
| `{#each items as item (item.id)}...{/each}` | Keyed lists. Use a key if the items can change order. |
| `{#case value}{:is Some(x)}...{:is None}...{/case}` | Gleam pattern matching. |
| `{#key value}...{/key}` | Markup that starts again if the value changes. |
| `{@let total = price * count}` | A name for a value in the markup. |
| `{@render element}` | Insert an `Element`. |
| `<button.view label="Add" />` | Call another component. |
| `<panel.view>{#slot title}...{/slot}</panel.view>` | Give a component more than one piece of markup. |
| `<clicker.element start="3" />` | Use a component with local state. |
| `<script component="my-clicker">` | Make a component with local state: a Lustre component that works with CSR, SSR, and SSG. |

The [spec](docs/spec.md) gives the full rules.

<a id="readme-docs"></a>
## Documents

| Document | Content |
| --- | --- |
| [docs/how-it-works.md](docs/how-it-works.md) | The pipeline, with diagrams. Start here. |
| [docs/spec.md](docs/spec.md) | The `.gleamfc` format, version 0. |
| [docs/rendering-modes.md](docs/rendering-modes.md) | CSR, SSR, and SSG with one component, and server components. |
| [docs/editors.md](docs/editors.md) | Set up VS Code, Vim, or Neovim. |
| [docs/plan.md](docs/plan.md) | The phases, the decisions, and the open questions. |
| [examples/counter](examples/counter) | A Lustre app with three components (CSR). |
| [examples/tracker](examples/tracker) | An issue tracker: a larger app with pages, loaded data, forms, a dialog, and a chart (CSR). |
| [examples/habits](examples/habits) | A habit tracker: data that stays in the browser, items that you move with the mouse, and keyboard shortcuts (CSR). |
| [examples/timer](examples/timer) | A focus timer: a clock with its own state, a sound, and a chart (CSR). |
| [examples/chat](examples/chat) | A chat for more than one person: a Lustre server component on Erlang, with no compiled JavaScript. |
| [examples/fullstack](examples/fullstack) | One component in CSR, SSR, and SSG, and server components, with a server on the BEAM. |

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

After a change in the compiler, run `node run.mjs` in [fuzz](fuzz). It compares random components with plain HTML and CSS in Chromium.

<a id="readme-status"></a>
## Status

Version 0 is a draft. The markup syntax and the component model are not locked. Syntax highlighting is available for VS Code, Vim, and Neovim. A language server shows errors, types, and completion while you type. Its setup is ready for Neovim. See [Language server](docs/editors.md#editors-lsp).

<a id="readme-license"></a>
## License

MIT. See [LICENSE](LICENSE).
