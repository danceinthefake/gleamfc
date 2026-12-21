# gfc: Gleam file components

Syntax highlighting for `.gleamfc` files. gfc means Gleam file components. It is a community tool for Gleam that compiles single-file components to Lustre views.

The extension highlights the markup, the Gleam script, the expressions in braces, and the CSS. It uses the official Gleam extension for the Gleam code.

It also adds two problem matchers. Use `$gfc` and `$gfc-gleam` in a task that runs `gleam run -m gfc -- watch`. The Problems panel then shows each error at its place in the `.gleamfc` file.
