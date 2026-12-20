# gfc plan

<a id="plan-goal"></a>
## Goal

gfc (Gleam file components) is a community tool for Gleam. It lets you author Lustre views as single-file components. A single-file component is one `.gleamfc` file that looks like HTML: markup, a Gleam script, and a style. The [spec](spec.md#spec-problem) gives the reasons.

<a id="plan-constraints"></a>
## Constraints

1. Official Gleam tools load only `.gleam` files. Thus, gfc writes a real `.gleam` module for each `.gleamfc` file.
2. Ordinary Gleam logic stays in `.gleam` files.
3. The compiler is original. It contains no Svelte source code. The markup syntax is similar to Svelte, which is permitted for a public syntax.
4. The project does not use the Lucy mascot or the Gleam logo. The package names do not start with `gleam_`.
5. The front-end build uses the JavaScript target.

<a id="plan-phases"></a>
## Phases

| Phase | Result | Status |
| --- | --- | --- |
| 0. Project | A Gleam project named `gfc` on the JavaScript target, with git. | Done |
| 1. File format | The `.gleamfc` format, version 0. See [File structure](spec.md#spec-file). | Done |
| 2. Script extraction | The file parser takes the script out of the file. gfc writes it into a real `.gleam` module. | Done |
| 3. Markup compiler | Elements, attributes, events, text, `{#if}`, `{#each}`, `{#case}`, and component calls. | Done |
| 4. Scoped styles | The CSS scoper and one CSS file for all components. | Done |
| 5. Example | `examples/counter`: two components in a Lustre app, with render tests and a browser test. | Done |
| 6. Component model | Decide between stateless views, local state, and Lustre web components. | Open |
| 7. Developer comfort | A watch mode, source maps, and better error recovery. | Open |
| 8. Editor support | Syntax highlighting for `.gleamfc`, then a language server. | Open |
| 9. Release | Publish `gfc` to Hex. Hex had no package named `gfc` on 2026-12-20. | Open |

<a id="plan-decisions"></a>
## Decisions for version 0

| Topic | Decision | Reason |
| --- | --- | --- |
| File shape | Like HTML: top-level markup, with `<script>` and `<style>` blocks. No `<template>` wrapper. | The file reads like an HTML page, as in Svelte. |
| View signature location | The `args` attribute of `<script>`. | Svelte also configures a component in script attributes. |
| Template syntax | `{expr}`, `{#if}`, `{#each}`, `{#case}`, `{@render}`, `on:event`. | Similar to Svelte. `{#case}` adds Gleam pattern matching. |
| View parameters | gfc adds a label to each parameter. | The author controls the types. Calls can use labels. |
| Components | A tag with a dot, for example `<button.view />`, calls a function. | It is explicit and needs no name lookup. |
| Styles | Scoped by default, with `:global(...)` and `<style global>`. | Single-file components usually have scoped styles. |
| Output | Formatted with `gleam format`. Committed to git. | `gleam format --check` passes, and a fresh clone builds. |
| Runtime | No gfc runtime. The output calls Lustre only. | Less code to maintain, and Lustre stays the single runtime. |

<a id="plan-open"></a>
## Open questions

1. Must a component file be able to hold local state, as a Lustre component with its own `init` and `update`?
2. Must the CSS also be in the generated module, for server-side rendering?
3. Must gfc support the Erlang target, for server-side rendering on the BEAM? Version 0 runs on Node.js.
4. Which license does the project use for release? The repository uses Apache-2.0 for now.

<a id="plan-proof"></a>
## Proof

The [Proof](how-it-works.md#how-proof) section of the guide lists the commands that prove each phase that is done.
