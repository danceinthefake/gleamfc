# Changelog

Before version 1.0.0, a new minor version, such as 0.2.0, can change the syntax. This file then tells you what to change in your components.

## 0.1.0

The first version.

- **Components.** A `.gleamfc` file has markup, a Gleam `<script>`, and a `<style>` for only that component. The compiler makes a real `.gleam` module with Lustre views.
- **Markup.** Blocks for conditions, patterns, and lists, slots, small views in the same file, optional arguments, event modifiers, and components with local state.
- **Rendering.** The same component works in the browser, on a server, and in static pages. Server components of Lustre work too.
- **Command line.** `init`, `dev`, `build`, `check`, `compile`, `watch`, and `format`. An error shows its place in the `.gleamfc` file.
- **Editors.** Syntax highlighting for VS Code, Vim, and Neovim. A language server with errors, completion, rename, and corrections, tested with Neovim.

gleamfc needs Gleam 1.19 or later, and Lustre 5.6 or later.
