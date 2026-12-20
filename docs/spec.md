# The .gleamfc file format, version 0

<a id="spec-status"></a>
## Status

This document is a draft. Version 0 is the first format that the gfc compiler accepts. The markup syntax and the component model are not locked. A later version can change them.

<a id="spec-problem"></a>
## Problem

Lustre builds views as Gleam functions. A large view is a deep tree of function calls, and the markup, the logic, and the styles are in different files. Many front-end developers prefer to author a component as markup with a small script beside it.

gfc (Gleam file components) is a community tool for Gleam. It lets you write a component as one file that looks like HTML: markup, a Gleam script, and a style. The gfc compiler changes that file into a real Gleam module. The Gleam compiler then compiles the module as usual.

<a id="spec-concepts"></a>
## Concepts

Component file
: A UTF-8 text file with the extension `.gleamfc`, for example `button.gleamfc`. It looks like an HTML file.

Block
: A top-level `<script>` or `<style>` element of a component file. Its content is Gleam code or CSS, not markup.

Markup
: All top-level content of a component file that is not a block. The markup becomes the body of the view function.

Generated module
: The `.gleam` file that gfc writes next to the component file. The file `src/ui/button.gleamfc` gives the module `src/ui/button.gleam`, which has the module name `ui/button`.

View function
: The public Gleam function that gfc makes from the markup. Its name is `view`. It returns a Lustre `Element`.

Scope class
: A CSS class that gfc adds to each HTML element of the markup when the component has a scoped style. The name is `gfc-` and then the module name with `/` changed to `-`. The module `ui/button` has the scope class `gfc-ui-button`.

<a id="spec-file"></a>
## File structure

A component file is like an HTML file. It contains zero or one `<script>` block, zero or one `<style>` block, and markup. The blocks and the markup can be in any order.

```html
<script args="count: Int">
import gleam/int

pub type Msg {
  Increment
}
</script>

<button on:click={Increment}>Count: {int.to_string(count)}</button>

<style>
button { padding: 8px 16px; }
</style>
```

Rules:

1. The compiler changes each CRLF line ending to LF before it reads the file.
2. A `<script>` or `<style>` tag at the top level starts a block. The tag name must be followed by white space or `>`. Thus, `<scripts>` is an ordinary element.
3. A block ends at the first matching closing tag. Do not put the text `</script>` in a Gleam string in the script.
4. A `<script>` or `<style>` tag in an element or in a control block is an ordinary element. See [Raw text elements](#spec-template-raw).
5. If a file has two blocks of the same kind, the compiler stops with an error.
6. All other top-level content is markup. If the markup has parts before, between, and after the blocks, the compiler joins the parts in order.
7. `<template>` is an ordinary HTML element. It has no special meaning.

<a id="spec-script"></a>
## The script block

The script block contains ordinary Gleam code. The compiler copies the code into the generated module without changes. Thus, you can use all Gleam features in the script: imports, types, constants, and functions.

Rules:

1. The script must not define a function named `view`. The compiler makes that function from the markup.
2. Import each module that the markup uses. For example, if the markup calls `int.to_string`, the script must have `import gleam/int`.
3. The script can have the attribute `lang="gleam"`. The compiler accepts no other value.
4. The script can have the attribute `args`. See [The view arguments](#spec-template-args).
5. The script can be empty, for example `<script args="label: String"></script>`.

Put logic that other modules share in ordinary `.gleam` files. Official Gleam tools load only files that end in `.gleam`. A component file is a source for gfc only.

<a id="spec-template-args"></a>
### The view arguments

The `args` attribute of the `<script>` tag sets the parameters of the view function. The value is a Gleam parameter list without the parentheses.

```html
<script args="model: Model">
```

The compiler gives each parameter a label that is equal to its name. Thus, a caller can use labeled or positional arguments.

| `args` value | Generated signature |
| --- | --- |
| (no attribute) | `pub fn view()` |
| `model: Model` | `pub fn view(model model: Model)` |
| `label: String, on_press: msg` | `pub fn view(label label: String, on_press on_press: msg)` |
| `text label: String` | `pub fn view(text label: String)` (the label stays) |

If a parameter name starts with `_`, the compiler does not add a label. The compiler does not add a return type. The Gleam compiler infers it.

The compiler makes the view function if the file has markup or if the script has an `args` attribute. A view function with no markup returns `element.none()`.

<a id="spec-template"></a>
## The markup

The markup is HTML-like text with Gleam expressions. The compiler changes the markup into the body of the view function.

<a id="spec-template-elements"></a>
### Elements

An element is an HTML tag, for example `<div class="card">...</div>`. The compiler makes a call to `element.element(tag, attributes, children)` from the `lustre/element` module.

1. The void elements `area`, `base`, `br`, `col`, `embed`, `hr`, `img`, `input`, `link`, `meta`, `source`, `track`, and `wbr` have no closing tag.
2. Any element can close itself with `/>`, for example `<div />`.
3. A tag name that starts with an uppercase letter is an error. To use another component, see [component calls](#spec-template-components).
4. A `<script>` or `<style>` element at the top level is a block. In other places, it is a [raw text element](#spec-template-raw).

<a id="spec-template-raw"></a>
### Raw text elements

A `<script>` or `<style>` element in an element or in a control block is a raw text element. A page shell for server-side rendering uses raw text elements, for example to load the client.

1. The compiler copies the content without changes. It does not read `{expr}`, character references, or comments in the content.
2. The content ends at the first matching closing tag.
3. The attributes follow the normal rules. Thus, `<script type="module" src={url}></script>` is permitted.
4. The compiler makes a call to `element.unsafe_raw_html("", tag, attributes, content)`. The compiler does not add the scope class.
5. To put data from the server in the page, use `gfc/hydration.json_script`. It escapes the data correctly.

<a id="spec-template-attributes"></a>
### Attributes

| Syntax | Meaning | Generated Gleam |
| --- | --- | --- |
| `class="card"` | Static value | `attribute.attribute("class", "card")` |
| `class="card {kind}"` | Value with an interpolation | `attribute.attribute("class", "card " <> kind)` |
| `href={url}` | Gleam expression of type `String` | `attribute.attribute("href", url)` |
| `disabled` | Boolean attribute | `attribute.attribute("disabled", "")` |
| `on:click={Clicked}` | Event handler | `event.on_click(Clicked)` |
| `{attribute.value(text)}` | Spread one `Attribute` expression | `attribute.value(text)` |

Use double or single quotes around a static value. An unquoted value is an error.

The compiler changes these event names to the related function of the `lustre/event` module:

| Event name | Function | Type of the handler |
| --- | --- | --- |
| `click`, `dblclick`, `mousedown`, `mouseup`, `mouseenter`, `mouseleave`, `mouseover`, `mouseout`, `focus`, `blur` | `on_click`, `on_double_click`, `on_mouse_down`, `on_mouse_up`, `on_mouse_enter`, `on_mouse_leave`, `on_mouse_over`, `on_mouse_out`, `on_focus`, `on_blur` | `msg` |
| `input`, `change`, `keydown`, `keyup`, `keypress` | `on_input`, `on_change`, `on_keydown`, `on_keyup`, `on_keypress` | `fn(String) -> msg` |
| `check` | `on_check` | `fn(Bool) -> msg` |
| `submit` | `on_submit` | `fn(List(#(String, String))) -> msg` |
| Other names | `on(name, handler)` | `Decoder(msg)` |

<a id="spec-template-text"></a>
### Text and expressions

| Syntax | Meaning | Generated Gleam |
| --- | --- | --- |
| `Hello` | Static text | `element.text("Hello")` |
| `{name}` | Gleam expression of type `String` | `element.text(name)` |
| `{@render child}` | Gleam expression of type `Element(msg)` | `child` |
| `<!-- note -->` | Comment | (nothing) |

The compiler finds the end of an expression by counting braces. It ignores braces in Gleam strings.

The compiler applies these white space rules to static text:

1. In `<pre>` and `<textarea>`, the text stays as it is.
2. If a white space run at the start or the end of a text contains a line break, the compiler removes it.
3. The compiler changes each other white space run to one space.
4. If no text remains, the compiler removes the text node.

To keep a space that rule 2 removes, write `{" "}`.

The compiler decodes these character references: `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&apos;`, `&nbsp;`, `&#NNN;`, and `&#xHHH;`. To write a literal brace, use `{"{"}` or `{"}"}`.

<a id="spec-template-blocks"></a>
### Control blocks

```html
{#if model.count > 9}
  <p>Big</p>
{:else if model.count > 0}
  <p>Small</p>
{:else}
  <p>Zero</p>
{/if}

{#each model.items as item, index}
  <li>{int.to_string(index)}: {item}</li>
{/each}

{#case model.user}
  {:is Some(user)} <p>Hello, {user.name}</p>
  {:is None} <p>Sign in</p>
{/case}
```

| Block | Generated Gleam |
| --- | --- |
| `{#if c}A{:else}B{/if}` | `case c { True -> A False -> B }` |
| `{#each xs as x}A{/each}` | `element.fragment(list.map(xs, fn(x) { A }))` |
| `{#each xs as x, i}A{/each}` | `element.fragment(list.index_map(xs, fn(x, i) { A }))` |
| `{#case v}{:is P}A{/case}` | `case v { P -> A }` |

Rules:

1. A branch with no children gives `element.none()`. A branch with two or more children gives `element.fragment([...])`.
2. If an `{#if}` block has no `{:else}` branch, the false branch is `element.none()`.
3. The `as` part of `{#each}` can be any Gleam pattern. If the pattern is not one name, the compiler matches it with a `case` expression.
4. A `{:is}` clause can have a guard, for example `{:is Some(n) if n > 0}`.
5. In a `{#case}` block, only white space is permitted before the first `{:is}` clause.
6. If a branch starts or ends with a text node that is only one space, the compiler removes that text node.

<a id="spec-template-components"></a>
### Component calls

A tag name that contains a dot calls a Gleam function. Use it to put one component in another component.

```html
<button.view label="Add" on_press={Increment} />
```

The compiler makes this call:

```gleam
button.view(label: "Add", on_press: Increment)
```

1. Each attribute becomes a labeled argument. A static or interpolated value is a `String`. A boolean attribute is `True`.
2. If the tag has children, the compiler adds the argument `children: [...]`. The function must accept a `children: List(Element(msg))` argument.
3. Event attributes and spread attributes are not permitted on a component call.
4. The script must import the module of the function.

The view function of a component file has labeled parameters. Thus, a component call works for each component file.

<a id="spec-style"></a>
## The style block

The style block contains CSS.

1. By default, the style is scoped. The compiler adds the scope class to each HTML element of the markup. The compiler also adds the scope class to the last compound selector of each CSS selector.
2. The compiler puts the scope class before a pseudo-element. For example, `.btn:hover::after` becomes `.btn:hover.gfc-ui-button::after`.
3. To make one selector global, write `:global(selector)`. The compiler removes `:global(...)` and does not scope that selector.
4. To make all of the block global, write `<style global>`.
5. The compiler scopes the rules in `@media`, `@supports`, `@container`, and `@layer`. It copies other at-rules, for example `@keyframes` and `@font-face`, without changes.
6. The compiler removes CSS comments.

Version 0 does not add the CSS to the generated module. The `gfc build` command writes the CSS of all components to one file. The default file is `priv/static/gfc.css`. Link that file from your HTML page.

<a id="spec-output"></a>
## The generated module

The generated module has these parts, in this order:

1. A header comment that names the component file and tells the reader not to edit the module.
2. The imports that the generated code needs. The compiler uses the alias `gfc_element`, `gfc_attribute`, `gfc_event`, or `gfc_list`. If the script already imports the module, the compiler uses the alias of the script and adds no import.
3. The script, without changes.
4. The view function, if the file has markup or an `args` attribute.

The compiler formats the module with `gleam format`. Thus, `gleam format --check` accepts the module. If the formatter fails, the compiler writes the module without formatting, and `gleam build` shows the syntax error.

If the target `.gleam` file exists and does not start with the gfc header, the compiler does not overwrite it. It stops with an error.

<a id="spec-cli"></a>
## The command line interface

| Command | Result |
| --- | --- |
| `gleam run -m gfc -- build [root]` | Compile each `.gleamfc` file in `root/src`. Write the modules and the CSS file. |
| `gleam run -m gfc -- check [root]` | Compile in memory. Exit with code 1 if a generated file is missing or not current. |
| `gleam run -m gfc -- help` | Show the usage. |

The commands work on the JavaScript target and on the Erlang target. The compiler formats each module with `gleam format` through a scratch file in `build/gfc`.

The default `root` is the current directory. The option `--css=PATH` sets the CSS file. The path is relative to `root`.

An error message has the format `path:line:column: error: message`, and then the source line and a caret.

<a id="spec-contracts"></a>
## Contracts

Preconditions:

1. The input is a UTF-8 file with the extension `.gleamfc` in the `src` directory of a Gleam project.
2. The project has `lustre` as a dependency if a component has markup.

Postconditions:

1. For a valid file, the compiler writes exactly one generated module, at the same path with the extension `.gleam`.
2. The script block appears in the generated module byte for byte, after formatting by `gleam format`.
3. For an invalid file, the compiler writes no module, prints one or more errors with a line and a column, and exits with code 1.
4. `gfc check` writes no files.

Invariants:

1. The compiler never overwrites a `.gleam` file that does not start with the gfc header.
2. The compiler output is deterministic: the same input gives the same bytes.
3. Each HTML element of the markup of a component with a scoped style has the scope class.

<a id="spec-proof"></a>
## Proof plan

1. Unit tests in `test/` cover the file parser, the markup parser, the code generator, and the CSS scoper.
2. The example project in `examples/counter` has component files. `gleam run -m gfc -- build` and then `gleam build` must complete with zero errors.
3. `gleam run -m gfc -- check` in the example must exit with code 0 after a build.
4. A test in the example renders the view functions to HTML with `element.to_string` and compares the result.
5. A browser test opens the example page, clicks the buttons, and makes sure that the count changes.

<a id="spec-open"></a>
## Open items

1. The component model. Version 0 makes one stateless view function. A later version can add local state or Lustre web components.
2. Keyed lists in `{#each}`.
3. Source maps from the generated module back to the component file.
4. Editor support: syntax highlighting and a language server.
5. A watch mode.
