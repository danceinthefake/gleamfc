# The .gleamfc file format, version 0

<a id="spec-status"></a>
## Status

This document is a draft. Version 0 is the first format that the gleamfc compiler accepts. The markup syntax and the component model are not locked. A later version can change them.

<a id="spec-problem"></a>
## Problem

Lustre builds views as Gleam functions. A large view is a deep tree of function calls, and the markup, the logic, and the styles are in different files. Many front-end developers prefer to author a component as markup with a small script beside it.

gleamfc (Gleam file components) is a community tool for Gleam. It lets you write a component as one file that looks like HTML: markup, a Gleam script, and a style. The gleamfc compiler changes that file into a real Gleam module. The Gleam compiler then compiles the module as usual.

<a id="spec-concepts"></a>
## Concepts

- **Component file.** A UTF-8 text file with the extension `.gleamfc`, for example `button.gleamfc`. It looks like an HTML file.
- **Block.** A top-level `<script>` or `<style>` element of a component file. Its content is Gleam code or CSS, not markup.
- **Markup.** All top-level content of a component file that is not a block. The markup becomes the body of the view function.
- **Generated module.** The `.gleam` file that gleamfc writes next to the component file. The file `src/ui/button.gleamfc` gives the module `src/ui/button.gleam`, which has the module name `ui/button`.
- **View function.** The public Gleam function that gleamfc makes from the markup. Its name is `view`. It returns a Lustre `Element`.
- **Slot.** A piece of markup that a component call gives to one argument of the component.
- **Scope class.** A CSS class that gleamfc adds to each HTML element of the markup when the component has a scoped style. The name is `gleamfc-` and then the module name with `/` changed to `-`. The module `ui/button` has the scope class `gleamfc-ui-button`.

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
7. `<template>` is an ordinary HTML element. It has no special meaning, and a browser does not show its content.

<a id="spec-script"></a>
## The script block

The script block contains ordinary Gleam code. The compiler copies the code into the generated module without changes. Thus, you can use all Gleam features in the script: imports, types, constants, and functions.

Rules:

1. The script must not define a function named `view`. The compiler makes that function from the markup.
2. Import each module that the markup uses. For example, if the markup calls `int.to_string`, the script must have `import gleam/int`.
3. The script can have the attribute `lang="gleam"`. The compiler accepts no other value.
4. The script can have the attribute `args`. See [The view arguments](#spec-template-args).
5. The script can be empty, for example `<script args="label: String"></script>`.

Put logic that other modules share in ordinary `.gleam` files. Official Gleam tools load only files that end in `.gleam`. A component file is a source for gleamfc only.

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

The arguments of a view can use the type `Element` of Lustre with no import. If the script does not import or define a type with this name, the compiler adds a private `type Element(msg)` to the module. This applies only to the arguments. If a function in the script uses the type, import it.

The compiler makes the view function if the file has markup or if the script has an `args` attribute. A view function with no markup returns an empty fragment.

<a id="spec-template-optional"></a>
### Optional arguments

An argument can have a default. A component call can then omit it:

```html
<script args='
  label: String,
  kind: String = "plain",
  footer: Element(msg) = element.fragment([]),
'>
import lustre/element
</script>
```

```html
<button.view label="Save" />
<button.view label="Delete" kind="danger" />
```

Gleam has no optional arguments. Thus, the compiler makes a public function for each default and calls it for each argument that is not in the call:

```gleam
button.view(
  label: "Save",
  kind: button.default_kind(),
  footer: button.default_footer(),
)
```

1. Write `=` and a Gleam expression after the type. The expression can use the imports and the private names of its file.
2. If the default has a string, put single quotes around the value of `args`.
3. A slot and the argument `children` can have a default too. For an empty slot, use `element.fragment([])`. For no children, use `[]`.
4. The name of the function is `default_` and then the label. The script must not define this name.
5. An argument with a name that starts with `_` cannot have a default.
6. The compiler reads the defaults from the component file in the `src` directory of the same project. In a call to a component of another package, and in a `.gleam` file, write all arguments.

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
5. `<svg>`, `<math>`, and the elements in them get their XML namespace (the name that tells a browser which language an element belongs to). The compiler then calls `element.namespaced`. An element that only SVG has, for example `<path>`, always gets the SVG namespace. Thus, a component can be a part of an icon.
6. A doctype is an error, because `element.to_document_string` adds it.
7. `<textarea>` and `<title>` can have only text and `{expressions}`. A browser shows markup there as text. For a condition, use a `case` expression.
8. A `<title>` changes the title of the page only in the `<head>`. If an element of the visible page, for example a `<div>` or an `<h1>`, is around it or next to it, the compiler shows a warning. In an app, see [Effects for the document](#spec-document).

<a id="spec-template-nesting"></a>
### Nesting rules

A browser changes some HTML when it reads a page. For example, it adds a `<tbody>` to a `<table>` that has a `<tr>`, and it closes a `<p>` before a `<div>`. The page from a server then has other elements than the view, and hydration replaces them. Thus, the compiler reports such markup as an error.

1. `<table>`, `<thead>`, `<tbody>`, `<tfoot>`, `<tr>`, `<colgroup>`, `<html>`, and `<head>` can have only the children that a browser keeps there. For example, put each `<tr>` in a `<thead>`, `<tbody>`, or `<tfoot>`.
2. Text is an error in an element of rule 1.
3. A block element, for example `<div>`, `<ul>`, or `<table>`, is an error in a `<p>`.
4. `<a>` in `<a>`, `<button>` in `<button>`, `<form>` in `<form>`, and a heading directly in a heading are errors. `<li>` in `<li>` needs a list between them.
5. The compiler looks at one file. It does not know the elements around a component or around the children of a component call. Thus, a component can have a `<tr>` as its root.
6. In `<svg>`, an HTML element that closes the `<svg>` in a browser is an error, for example `<div>` or `<p>`. Put it in a `<foreignObject>`. The other rules do not apply in `<svg>` and `<math>`.

<a id="spec-template-raw"></a>
### Raw text elements

A `<script>` or `<style>` element in an element or in a control block is a raw text element. A page shell for server-side rendering uses raw text elements, for example to load the client.

1. The compiler copies the content without changes. It does not read `{expr}`, character references, or comments in the content.
2. The content ends at the first matching closing tag.
3. The attributes follow the normal rules. Thus, `<script type="module" src={url}></script>` is permitted.
4. The compiler makes a call to `element.unsafe_raw_html("", tag, attributes, content)`. The compiler does not add the scope class.
5. To put data from the server in the page, use `gleamfc/hydration.json_script`. It escapes the data correctly.

<a id="spec-template-attributes"></a>
### Attributes

| Syntax | Meaning | Generated Gleam |
| --- | --- | --- |
| `class="card"` | Static value | `attribute.attribute("class", "card")` |
| `class="card {kind}"` | Value with an interpolation | `attribute.attribute("class", "card " <> kind)` |
| `href={url}` | Gleam expression of type `String` | `attribute.attribute("href", url)` |
| `disabled` | Boolean attribute that is always on | `attribute.attribute("disabled", "")` |
| `disabled={busy}` | Boolean attribute with an expression of type `Bool` | `attribute.disabled(busy)` |
| `aria-hidden={closed}` | ARIA attribute with an expression of type `Bool` | `attribute.aria_hidden(closed)` |
| `class:active={on}` | Class that is present if the `Bool` is `True`. Directly after `class="row"`, both become one value. | `attribute.class("row" <> case on { True -> " active" False -> "" })` |
| `style:width="{size}px"` | One CSS property, also a custom property such as `style:--size` | `attribute.style("width", { size } <> "px")` |
| `on:click={Clicked}` | Event handler | `event.on_click(Clicked)` |
| `{attribute.value(text)}` | Spread one `Attribute` expression | `attribute.value(text)` |
| `{..attributes}` | Spread an expression of type `List(Attribute(msg))` | `..attributes` |

Use double or single quotes around a static value. An unquoted value is an error. `{#if}` is the only control block in a tag. See [Attributes with a condition](#spec-template-attribute-if).

These attributes take a `Bool`: `autofocus`, `autoplay`, `checked`, `controls`, `disabled`, `formnovalidate`, `hidden`, `inert`, `ismap`, `itemscope`, `loop`, `multiple`, `muted`, `novalidate`, `open`, `playsinline`, `readonly`, `required`, and `selected`. In HTML, `disabled="false"` still disables an element. Thus, a `String` is not permitted there.

ARIA attributes tell assistive technology, for example a screen reader, about an element. These ones take a `Bool`: `aria-atomic`, `aria-busy`, `aria-checked`, `aria-disabled`, `aria-expanded`, `aria-hidden`, `aria-invalid`, `aria-modal`, `aria-multiline`, `aria-multiselectable`, `aria-pressed`, `aria-readonly`, `aria-required`, and `aria-selected`. The value in the HTML is `true` or `false`. For another value, use quotes: `aria-checked="mixed"`, or `aria-checked="{state}"` with a `String`. All other ARIA attributes take a `String`, for example `aria-current`, because its usual value is `page`.

These attributes of Svelte and React have no effect in HTML, so they are errors: `className`, `htmlFor`, `onclick={...}` and the other event names without a colon, and names that start with `bind:`, `use:`, `transition:`, `in:`, `out:`, or `animate:`. The message tells the gleamfc syntax, and the editor can correct most of these mistakes. See [Correct code with an action](editors.md#editors-actions).

<a id="spec-template-other-syntax"></a>
#### Attributes from other frameworks

A browser accepts each attribute name, so a mistake such as `v-if` gives no error on the page. The compiler thus shows a warning for an attribute that probably does not do what its author expects:

| Attribute | Why it has no effect | Form in gleamfc |
| --- | --- | --- |
| `v-if`, `v-for`, `v-model`, and the other names with `v-` | They are directives of Vue. | `{#if}`, `{#each}`, `value={...}` with `on:input={...}` |
| `@click`, `:class` | They are short directives of Vue. | `on:click={...}`, `class={...}` |
| `key={...}` on an HTML element | HTML has no keys. | `{#each items as item (item.id)}`, or `{#key value}` with no list |
| `#title` on a `<template>` | It is a short directive of Vue. | `{#slot title}` |
| `disabled="false"` and the other Boolean attributes | In HTML, each value switches the attribute on. | `disabled={condition}` |
| `on:keyDown` | The event names of a browser are lowercase. | `on:keydown` |
| The second one of two equal attributes | Only one of them has an effect. | One attribute |

1. A custom element, for example `<my-list>`, decides what its attributes do. There, only the directives of Vue have a warning.
2. Alpine.js also uses names such as `@click`. If the file has an attribute that starts with `x-`, there is no warning for a name with `@` or `:`.
3. To keep one of these attributes on purpose, write it as an expression, for example `{attribute.attribute("@click", "open = true")}`.
4. If an element has the name of an imported module, for example `<card />`, the compiler shows a warning. The correct call is `<card.view />`.
5. A `<select>` has no `value`. For `v-model` and `bind:value` there, the message tells to write `on:change={...}` and `selected={...}`.
6. A browser does not show the content of a `<template>`. If a `<template>` with no attribute is around the markup of the file, there is a warning. A gleamfc file has its markup directly in the file.
7. Some elements do nothing without Vue, for example `<router-link>` and `<transition>`. The warning tells what to write.

For a full example, see [Come from Svelte or Vue](from-svelte-or-vue.md).

<a id="spec-template-attribute-if"></a>
#### Attributes with a condition

An `{#if}` in a tag adds its attributes only if the condition is `True`. Otherwise, the element does not have them:

```html
<svg class="board" {#if is_active}role="button" on:click={Selected}{/if}>
<a {#if is_open}href={url}{:else}aria-disabled="true"{/if}>
```

The generated code is a list of attributes with a `case` expression:

```gleam
[attribute.attribute("class", "board"), ..case is_active {
  True -> [attribute.attribute("role", "button"), event.on_click(Selected)]
  False -> []
}]
```

Rules:

1. A branch can have all types of attributes, also events, `class:name`, spread attributes, and one more `{#if}`. `{:else if}` and `{:else}` are permitted. The condition can match a pattern, as in `{#if link is Some(url)}href={url}{/if}`.
2. `{#if}` is the only control block in a tag. It goes around full attributes and not in a value. For a value with a condition, use a `case` expression.
3. A component call must have all its arguments, so `{#if}` is not permitted there. An `element` call for one of the [Components with local state](#spec-stateful) takes attributes, so it is permitted.
4. The value of a `<textarea>` cannot be in an `{#if}`, because its value is the text in the element.

For a Boolean attribute or one class, the short forms `disabled={busy}` and `class:active={on}` are sufficient.

<a id="spec-template-forms"></a>
#### Values of form controls

| Markup | Meaning |
| --- | --- |
| `<input value={text} on:input={Typed} />` | The field always shows the value of the model. |
| `<input type="checkbox" checked={on} on:check={Toggled} />` | The same for a checkbox. |
| `<textarea value={text} on:input={Typed}></textarea>` | The same for a text area. `<textarea>{text}</textarea>` has the same meaning. |
| `<option value={id} selected={id == choice}>` | The option of the model is selected. |
| `<input default_value={name} />` | The field starts with this value. After that, the browser owns the value. Also for `<textarea>`. |
| `<input type="checkbox" default_checked={on} />` | The same for a checkbox. |
| `<option value={id} default_selected={id == choice}>` | The option is selected at the start. |

HTML has no `value` attribute for `<textarea>`: the value is the text in the element. Thus, the compiler calls `html.textarea`, and a page from a server shows the text. HTML has no `value` attribute for `<select>` too. There, the compiler reports an error, because a browser selects the first option.

Use a default value for a form that sends its fields with `on:submit={Sent(_)}` or with no JavaScript. Then the model does not need the text of each field.

A default value is only the first value. If the person already changed the field, a new default value has no effect. After [hydration](rendering-modes.md#modes-hydration-rules), this is also true for a field that nobody changed, because Lustre writes its value one time. If the field must show a new value from the model, put it in a `{#key}` block. The field then starts again, and text that the person typed is lost:

```html
{#key task.title}
  <input name="title" default_value={task.title} />
{/key}
```

<a id="spec-template-events"></a>
#### Events

The compiler changes these event names to the related function of the `lustre/event` module:

| Event name | Function | Type of the handler |
| --- | --- | --- |
| `click`, `dblclick`, `mousedown`, `mouseup`, `mouseenter`, `mouseleave`, `mouseover`, `mouseout`, `focus`, `blur` | `on_click`, `on_double_click`, `on_mouse_down`, `on_mouse_up`, `on_mouse_enter`, `on_mouse_leave`, `on_mouse_over`, `on_mouse_out`, `on_focus`, `on_blur` | `msg` |
| `input`, `change`, `keydown`, `keyup`, `keypress` | `on_input`, `on_change`, `on_keydown`, `on_keyup`, `on_keypress` | `fn(String) -> msg` |
| `check` | `on_check` | `fn(Bool) -> msg` |
| `submit` | `on_submit` | `msg`, or `fn(List(#(String, String))) -> msg` with `_` |
| Other names | `on(name, decode.success(handler))` | `msg` |

A `submit` handler that is only a message does not get the fields of the form. To get the names and the values of the fields, write `_` in their place, as in a Gleam function capture. You can also write the function:

```html
<form on:submit={Saved}>
<form on:submit={Sent(_)}>
<form on:submit={fn(fields) { SentTo(room, fields) }}>
```

If a function returns the handler, write `_` in the last call, for example `on:submit={sent(form)(_)}`.

gleamfc does not know the types. Thus, in `on:submit={Sent}`, `Sent` is a message. If it is a function, the Gleam compiler reports a type error, and gleamfc adds a hint about `_`.

To read other data from an event, write `.decode` after the event name. The handler is then a `Decoder(msg)`, and the compiler calls `event.on(name, decoder)`:

```html
<details on:toggle.decode={decode.at(["target", "open"], decode.bool) |> decode.map(Toggled)}>
```

The compiler reports an error for a function or a decoder where the event takes a message.

An event name can have modifiers. Each modifier starts with a dot:

```html
<a href="/next" on:click.prevent_default={Next}>Next</a>
<input on:input.debounce(300)={Search} />
```

| Modifier | Effect | Generated Gleam |
| --- | --- | --- |
| `.prevent_default` | The browser does not do its default action. | `event.prevent_default(...)` |
| `.stop_propagation` | The parent elements do not get the event. | `event.stop_propagation(...)` |
| `.debounce(300)` | The app gets the last event of a burst, 300 milliseconds after it. | `event.debounce(..., 300)` |
| `.throttle(300)` | The app gets a maximum of one event in 300 milliseconds. | `event.throttle(..., 300)` |
| `.decode` | The handler is a decoder, not a message. | `event.on(name, decoder)` |

An event can have `.prevent_default` and `.stop_propagation` with no handler. The app then gets no message:

```html
<form on:submit.prevent_default>
<div class="dialog" on:click.stop_propagation>
```

The generated code then calls a small helper, `gleamfc/event.only`. Thus, `gleamfc` must be a regular dependency of the package, not a dev dependency.

The time is a whole number in the markup, not an expression. `on:submit` always prevents the default action, but `on:submit.decode` does not. If the name of a custom event has a dot, or if the time is an expression, write the event as a spread, for example `{event.on("a.b", decoder)}`.

<a id="spec-template-text"></a>
### Text and expressions

| Syntax | Meaning | Generated Gleam |
| --- | --- | --- |
| `Hello` | Static text | `element.text("Hello")` |
| `{name}` | Gleam expression of type `String` | `element.text(name)` |
| `{@render child}` | Gleam expression of type `Element(msg)` | `child` |
| `{@render children}` | View parameter with a `List(...)` type in `args` | `element.fragment(children)` |
| `{@let name = value}` | A name for a value. See [Names for values](#spec-template-let). | `let name = value` |
| `<!-- note -->` | Comment | (nothing) |

The compiler finds the end of an expression by counting braces. An expression can start with a Gleam comment, as in `{// note`. It ignores braces in Gleam strings and in Gleam comments. A comment ends at the end of its line, so put the closing brace on a new line.

The compiler applies these white space rules to static text:

1. In `<pre>` and `<textarea>`, the text stays as it is, also in control blocks. A line break directly after the opening tag is removed, as in HTML.
2. The compiler removes a white space run with a line break at the start or the end of an element or a control block branch.
3. The compiler removes a white space run with a line break between two nodes that are not text. A tag, a control block, and `{@render}` are not text.
4. The compiler changes each other white space run to one space. Thus, a line break between text and a tag is a space, as in HTML. A space in the same line stays, also at the start of a branch, for example in `{#if n > 0} {n}{/if}`.
5. A comment adds no space and removes no space.

An HTML page also shows a space for a line break between two inline tags. To get the space that rule 3 removes, write `{" "}` between the tags.

The compiler joins each run of static text and `{expr}` into one text node. For example, `Count: {n}` becomes `element.text("Count: " <> { n })`. An HTML parser also makes one text node from adjacent text. Thus, hydration finds the same nodes in the server HTML.

In three cases, the server HTML needs a marker to keep the nodes apart. The compiler then puts an `element.fragment` around the node or before it, because Lustre writes comments for a fragment:

1. A branch or a slot has only text or only one `{@render}`, or a `{@render}` is next to text or next to another `{@render}`.
2. A text has only expressions, and it has a sibling. If the text is empty, the server HTML has no node for it.
3. A `<pre>` starts with an empty line, an expression, or a `{@render}`. An HTML parser ignores a line break directly after `<pre>`.

The compiler decodes `&#NNN;`, `&#xHHH;`, `&apos;`, and the named character references of HTML 4, for example `&amp;`, `&nbsp;`, and `&copy;`. Another name is an error. To write a literal brace, use `{"{"}` or `{"}"}`.

<a id="spec-template-let"></a>
### Names for values

`{@let}` gives a name to a value that the markup uses more than once.

```html
{#each model.lines as line}
  {@let total = int.to_string(line.price * line.count)}
  <li title={total}>{line.name}: {total}</li>
{/each}
```

1. The tag is a Gleam `let` without the word `let`. Thus, a pattern and a type are permitted, for example `{@let #(x, y): Point = place}`.
2. The name is valid in the element, the branch, or the slot that contains the tag. At the top level, it is valid in all of the markup.
3. Put the tag before all other content of that element or block. More than one tag is permitted, and a tag can use the names of the tags before it.
4. The tag is an error directly in a component call. Put it in a slot or in the element around the call.
5. The compiler removes the white space after the tag. In `<pre>` and `<textarea>`, it removes only one line break.
6. The tag adds no node to the page.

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

{#each model.tasks as task (task.id)}
  <li>{task.title}</li>
{/each}

{#if model.user is Some(user)}
  <p>Hello, {user.name}</p>
{:else}
  <p>Sign in</p>
{/if}

{#case model.page}
  {:is Home}<p>Home</p>
  {:is Results(text)}<p>Results for {text}</p>
{/case}
```

| Block | Generated Gleam |
| --- | --- |
| `{#if c}A{:else}B{/if}` | `case c { True -> A False -> B }` |
| `{#if c}A{/if}` | `case c { True -> A False -> element.fragment([]) }` |
| `{#if v is P}A{:else}B{/if}` | `case v { P -> A _ -> B }` |
| `{#each xs as x}A{/each}` | `element.fragment(list.map(xs, fn(x) { A }))` |
| `{#each xs as x, i}A{/each}` | `element.fragment(list.index_map(xs, fn(x, i) { A }))` |
| `{#each xs as x}A{:else}B{/each}` | `case list.map(xs, fn(x) { A }) { [] -> B items -> element.fragment(items) }` |
| `{#each xs as x (k)}A{/each}` | `keyed.fragment(list.map(xs, fn(x) { #(string.inspect(k), A) }))` |
| `{#case v}{:is P}A{/case}` | `case v { P -> A }` |
| `{#key v}A{/key}` | `keyed.fragment([#(string.inspect(v), A)])` |

Rules:

1. A branch with no children gives `element.fragment([])`. A branch with text or with two or more children gives `element.fragment([...])`.
2. If an `{#if}` block has no `{:else}` branch, the false branch is `element.fragment([])`. The compiler does not use `element.none()` for an empty branch. On a server, `none()` renders nothing, but in a browser it is an empty text node. That difference moves the siblings that follow, and hydration then replaces them. An empty fragment renders comment markers that Lustre reads back during hydration.
3. The `as` part of `{#each}` can be any Gleam pattern. If the pattern is not one name, the compiler matches it with a `case` expression.
4. A key (a value that identifies one item of a list) is optional. Write it in parentheses at the end of the `{#each}` header, after a space. The key can have any type, for example `Int`, and each item must have a different key. With a key, Lustre moves the element of an item when the order changes. Without a key, Lustre compares the items by position. Thus, a component with local state in a list that changes order must have a key.
5. A `{:is}` clause can have a guard, for example `{:is Some(n) if n > 0}`.
6. In a `{#case}` block, only white space is permitted before the first `{:is}` clause.
7. If the value of a `{#key}` block changes, Lustre removes its content and makes new elements. Thus, a component with local state in the block starts again with a new state. The value can have any type.
8. The `{:else}` branch of an `{#each}` block shows if the list is empty. The compiler reads the list only once.
9. A condition of `{#if}` or `{:else if}` can match a pattern, for example `user is Some(name)`. The names in the pattern are valid only in that branch. A guard can follow the pattern, for example `user is Some(name) if is_open`. The operators `&&` and `||` are permitted only in the guard. A comment cannot be between the value and `is`.
10. Use `{#case}` if the markup must handle each value of a type. If the type then gets a new value, Gleam reports the missing pattern. An `{#if}` with a pattern gives no such message, because it uses its `{:else}` branch.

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
3. Event attributes, conditional classes, style properties, and spread attributes are not permitted on a component call.
4. The script must import the module of the function.
5. Each attribute name must be a valid Gleam argument name. Thus, `data-id` and `type` are errors.

The view function of a component file has labeled parameters. Thus, a component call works for each component file.

<a id="spec-template-views"></a>
### Small views in one file

`{#view}` makes a second view in the same file. Use it for markup that is in the file more than one time, or to give a name to a part of a long page.

```html
<p>Status: <.pill text="Open" /> <.pill text="Late" kind="danger" /></p>

{#view pill(text: String, kind: String = "plain")}
  <span class="pill {kind}">{text}</span>
{/view}
```

The text in the parentheses follows the same rules as [The view arguments](#spec-template-args) and [Optional arguments](#spec-template-optional). The dot in `<.pill />` means "from this file". Each `{#view}` becomes a public function:

```gleam
pub fn pill(text text: String, kind kind: String) { ... }

pub fn pill_default_kind() -> String { "plain" }
```

Thus, other files can use the view too. If this file is `src/ui.gleamfc`, they import `ui` and write `<ui.pill text="Open" />`. A file that has only `{#view}` blocks has no function `view`.

Rules:

1. Write `{#view}` at the top level of the file. It can be before or after its calls. The white space around it is layout.
2. Write the parentheses also for a view with no arguments: `{#view line()}`.
3. A view sees only its own arguments, the imports, and the names in the script. It does not see the arguments of the file, for example `model`. Give it each value that it needs.
4. A call follows the rules of [Component calls](#spec-template-components). A view can have slots and `children`, and it can call itself or another view. If two views call each other and the type of the messages is a type variable such as `msg`, Gleam cannot always find their types. If it then reports a type mismatch, use a type such as `Msg`.
5. The elements in a view get the scope class of the file, so all views of a file share its `<style>`.
6. Two views cannot have the same name, and the script must not define that name. The names `view` and `element` are errors.
7. A value can have the name of a view, for example `row` in `{#each rows as row}<.row row={row} />{/each}`. In Gleam, the value then hides the function. The compiler thus puts the code of the view in a private function `gleamfc_row` and calls that one.
8. The white space rules read only the markup of the view. If a call is in a `<pre>`, the text of the view still gets one space for each white space run. This is also true for a component in another file.
9. If you write `<pill />` with no dot, the compiler reports it. If the name is also an HTML element, for example `label`, `<label>` stays the HTML element.
10. Each view is a public function, so the types of its arguments must be public. If the script has `type Row`, write `pub type Row`. Gleam reports a private type, and gleamfc adds this hint.

<a id="spec-template-slots"></a>
### Slots

A slot gives markup to an argument of the component. Write `{#slot name}` directly in the component call.

```html
<panel.view items={model.names}>
  {#slot title}<h2>Names</h2>{/slot}
  {#slot row as name, index}<b>{int.to_string(index)}</b> {name}{/slot}
  <p>No names yet.</p>
</panel.view>
```

| Slot | Generated argument | Type of the argument |
| --- | --- | --- |
| `{#slot title}A{/slot}` | `title: A` | `Element(msg)` |
| `{#slot row as x, i}A{/slot}` | `row: fn(x, i) { A }` | `fn(a, b) -> Element(msg)` |

The component gets a slot as an ordinary argument. It shows the slot with `{@render}`:

```html
<script args="
  title: Element(msg),
  items: List(item),
  row: fn(item, Int) -> Element(msg),
  children: List(Element(msg)),
"></script>

<header>{@render title}</header>
{#each items as item, index}<div>{@render row(item, index)}</div>{/each}
{@render children}
```

Rules:

1. A slot name must be a valid Gleam argument name. The name `children` is an error. Write the children directly in the call.
2. A call must not have two slots with the same name, or a slot and an attribute with the same name.
3. A slot parameter must be a name, not a pattern.
4. The markup that is not in a slot becomes the argument `children`. White space around the slots is not a child.
5. An empty slot gives `element.fragment([])`. A slot with text or with two or more nodes gives `element.fragment([...])`.
6. The elements in a slot get the scope class of the file that contains the slot. Thus, the styles of the caller apply to them.
7. A slot is an error in a call to a function with the name `element`. A custom element uses the `slot="name"` attribute of HTML.

<a id="spec-template-element-calls"></a>
### Calls to element functions

If the function name is `element`, the call uses HTML-style arguments: a list of attributes and a list of children. Event and spread attributes are permitted. Use it for one of the [Components with local state](#spec-stateful):

```html
<clicker.element start="3" on:change={Changed} />
```

```gleam
clicker.element([attribute.attribute("start", "3"), event.on_change(Changed)], [])
```

<a id="spec-stateful"></a>
## Components with local state

A component file is stateless by default: the app keeps all state in one model. To give a component its own state, add the `component` attribute to the script. The component becomes a Lustre component: a custom element with its own `init`, `update`, and view.

```html
<script component="my-clicker" args="model: Model">
import gleam/int
import lustre/effect.{type Effect}

pub type Model {
  Model(clicks: Int)
}

pub type Msg {
  Clicked
}

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  #(Model(clicks: 0), effect.none())
}

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    Clicked -> #(Model(clicks: model.clicks + 1), effect.none())
  }
}
</script>

<button on:click={Clicked}>Clicks: {int.to_string(model.clicks)}</button>
```

Rules:

1. The value of `component` is the tag name of the custom element. It must be lowercase, start with a letter, and contain a hyphen.
2. The script must define `init` and `update` with the signatures of `lustre.component`: `fn(Nil) -> #(Model, Effect(Msg))` and `fn(Model, Msg) -> #(Model, Effect(Msg))`.
3. The `args` attribute can have only one parameter: the model. If the view does not use the model, omit `args`.
4. If the script defines `options`, the compiler passes `options()` to `lustre.component`. Use it for `component.on_attribute_change` and the other Lustre component options. Otherwise, the options are `[]`.
5. The script must not define `tag_name`, `component`, `register`, or `element`. The compiler makes them.
6. The package must have `gleamfc` as a regular dependency, not a dev dependency, because the generated module imports `gleamfc/component`.

The compiler adds this public API:

| Name | Job |
| --- | --- |
| `tag_name` | The tag name, as a constant. |
| `component()` | The Lustre component app. |
| `register()` | Defines the custom element in the browser. `element` does this too. Call `register` only if you write the tag of the custom element by hand, or if the page has the element but the app in the browser does not. |
| `element(attributes, children)` | Renders the custom element. Outside a browser, it also renders the view in a declarative shadow root. Thus, SSR and SSG pages show the component before JavaScript runs, and the browser hydrates it. |

A component does not stop its effects when the page removes it. For example, a timer continues. If a component has such an effect, add `component.on_disconnect(message)` to `options`, and stop the effect in `update`. See `examples/timer/src/timer/clock.gleamfc`.

The app from `component()` also runs on a server. See [Server components](rendering-modes.md#modes-live).

A `<style>` cannot contain a value from the model. If a property of `:host` depends on the model, render a second style in the markup: `{@render html.style([], host_style(model))}`. Here, `host_style` is a function of your script that returns the CSS.

The view of the component is in a shadow root, so the document CSS does not apply there before JavaScript runs. Thus, the compiler puts the scoped CSS of the style block in the shadow root as a `<style>` element. Lustre also adopts the document styles when the component starts, because `adopt_styles` is `True` by default.

<a id="spec-style"></a>
## The style block

The style block contains CSS.

1. By default, the style is scoped. The compiler adds the scope class to each HTML element of the markup. If no rule of the style needs the class, for example in a style with only `:host`, the elements do not get it. The compiler also adds the scope class to the last compound selector of each CSS selector.
2. The compiler puts the scope class before a pseudo-element. For example, `.btn:hover::after` becomes `.btn:hover.gleamfc-ui-button::after`.
3. To make one selector global, write `:global(selector)`. The compiler removes `:global(...)` and does not scope that selector.
4. To make all of the block global, write `<style global>`.
5. The compiler scopes the rules in `@media`, `@supports`, `@container`, `@layer`, `@scope`, and `@starting-style`. It copies other at-rules, for example `@font-face`, without changes.
6. The compiler also scopes nested rules. It adds the class as `:where(.class)`, which has no priority (specificity). Thus, the class counts one time in a nested rule, as in each other rule, and the same rule wins as in your source. If the last part of a selector has `&`, it gets no second scope class, because `&` is the outer selector. The rules in a `:global(...)` rule are global.
7. The compiler removes CSS comments.
8. If a scoped selector matches no element of the file, the compiler shows a warning. For example, a rule for `body` or `:root`, or for a misspelled class, has no effect. The compiler compares the tag, the classes, and the ID of the last part of the selector. If an element can have other classes at run time, as in `class="card {kind}"`, there is no warning for a class.
9. The compiler also scopes the names of `@keyframes`, because two components can use the same name. In the module `ui/button`, the name `spin` becomes `gleamfc-ui-button-spin`. The `animation` and `animation-name` properties of the same style use the new name. A name that this style does not define stays as it is.
10. To use keyframes in a different place, for example in another file or in a `style` attribute, write `@keyframes :global(spin)`. The name then stays as it is. If no animation in the style uses scoped keyframes, the compiler shows a warning.
11. The scope class is a class of each element. Thus, `[class]` matches each element, and `[class="card"]` matches no element. Use `.card`.
12. The compiler does not scope a selector that ends in `:host`. In a component with local state, `:host` is the custom element, which is outside the markup.
13. If a class in the markup has no rule, there is usually no warning, because the rule can be in a different file. But if one typing error makes the class from a class of the style, the compiler shows a warning at the class. For example, for `class="crad"` and a rule for `.card`, the message has the two names, because the error can be in the markup or in the style. Names with fewer than four characters, plurals such as `cards`, and names with a different digit give no warning. If the name is correct, write an empty rule for it.

Version 0 does not add the CSS to the generated module. The `gleamfc build` command writes the CSS of all components to one file. The default file is `priv/static/gleamfc.css`. See [The command line interface](#spec-cli) to use a different one. In that file, each `@import` is before all rules, because a browser ignores it in other places. Link that file from your HTML page.

<a id="spec-output"></a>
## The generated module

The generated module has these parts, in this order:

1. A header comment that names the component file and tells the reader not to edit the module.
2. The imports that the generated code needs. The compiler uses an alias that starts with `gleamfc_`, for example `gleamfc_element` for `lustre/element`. If the script already imports the module, the compiler uses the alias of the script and adds no import.
3. The script, without changes.
4. The view function, if the file has markup or an `args` attribute.
5. One function for each `{#view}`. See [Small views in one file](#spec-template-views).
6. After each view, one function for each default of its arguments. See [Optional arguments](#spec-template-optional).

The compiler formats the module with `gleam format`. Thus, `gleam format --check` accepts the module. If the formatter fails, the compiler writes the module without formatting, and `gleam build` shows the syntax error.

The name of a component file must be a Gleam module name, for example `my_button.gleamfc`.

If the target `.gleam` file exists and does not start with the gleamfc header, the compiler does not overwrite it. It reports an error and continues with the other files.

If a component file has an error, the compiler keeps the previous CSS file. If a generated module has no component file, for example after a rename, the compiler shows a warning and does not delete the module. For `check`, this is an error.

<a id="spec-cli"></a>
## The command line interface

| Command | Result |
| --- | --- |
| `gleam run -m gleamfc -- init [root]` | Prepare a project. With `--router`, the first app has pages. See [A new project](#spec-cli-init). |
| `gleam run -m gleamfc -- dev [root]` | Start a server that shows each change in the browser. See [The development server](#spec-cli-dev). |
| `gleam run -m gleamfc -- build [root]` | Compile each `.gleamfc` file in `root/src`. Write the modules and the CSS file. |
| `gleam run -m gleamfc -- check [root]` | Compile in memory. Exit with code 1 if a generated file is missing or not current. |
| `gleam run -m gleamfc -- compile [root]` | Do `build`, then run `gleam build`. Show each error and warning in a generated module at its place in the component file. Exit with code 1 if there is an error. See [Errors in more than one file](#spec-cli-errors). |
| `gleam run -m gleamfc -- watch [root]` | Do `compile`, then do it again each time a file in `root/src` changes. |
| `gleam run -m gleamfc -- format [root]` | Format the script and the arguments of each `.gleamfc` file in `root/src`. See [Format the component files](#spec-cli-format). |
| `gleam run -m gleamfc -- lsp` | Start the language server. An editor runs this command. See [Language server](editors.md#editors-lsp). |
| `gleam run -m gleamfc -- help` | Show the usage. |

The commands work on the JavaScript target and on the Erlang target. The compiler formats each module with `gleam format` through a scratch file in `build/gleamfc`.

The default `root` is the current directory. The path of the CSS file comes from the first of these that exists. It is relative to `root`.

1. The option `--css=PATH`.
2. `css` in the section `[tools.gleamfc]` of `gleam.toml`.
3. `priv/static/gleamfc.css`.

For `compile` and `watch`, the option `--target=erlang` or `--target=javascript` sets the target of `gleam build`. The default is the target of the project.

An error message has the format `path:line:column: error: message`, or `warning` in place of `error`, and then the source line and a caret.

The watch mode compares the files by their content each 300 milliseconds. It takes its snapshot (the list of files and their content) after each run. Thus, the files that gleamfc writes do not start one more run. After each run, it prints `gleamfc: waiting for changes.`, so that an editor knows that the run is done.

<a id="spec-cli-errors"></a>
### Errors in more than one file

If a component file has an error, gleamfc does not write its module, and the module from before stays. `compile` still runs `gleam build`, so you see the errors of the other files at the same time.

A file that uses the component is then compiled with the old module. gleamfc compares the old module with the component file: the arguments of its views, and the public types, constants, and functions of its script.

1. If they are the same, all messages of Gleam are correct, and `compile` shows them.
2. If they are different, or if there is no old module, the files that use the component can have wrong messages. `compile` does not show these messages. It writes one line with the names of the files.

<a id="spec-cli-errors-one-file"></a>
### Errors in one file

gleamfc shows all errors that it finds in a component file, in the order of the file. This is also true for the messages in the editor.

One mistake must give one message. Thus, gleamfc does not report an error that is probably only a result of an earlier one. After you correct the first errors, new ones can come.

If a file has an error, gleamfc also shows its warnings about [attributes from other frameworks](#spec-template-other-syntax). The warnings about classes and about a `<title>` need the full markup, so they come only after the last error is gone.

1. Most errors do not hide the text after them, for example a wrong attribute or an unknown block. gleamfc goes on directly after them.
2. If a value or a string has no closing quote, the message is at its first quote. gleamfc finds this quote from the text after the next quote. In rare cases, that text is also correct Gleam code, and the message is then at a later place.
3. Some errors hide the end of their element, for example a brace that is not closed. gleamfc then goes on at the next line that starts with a tag, `{#if}`, `{#each}`, `{#case}`, `{#key}`, or `{#view}` and has no space before it.
4. After a comment, a `<script>`, or a `<style>` that is not closed, gleamfc does not read the rest of the file.

<a id="spec-cli-init"></a>
### A new project

`init` does these steps. It does a step only if its result is missing, so a second `init` changes nothing.

1. It adds the packages `lustre` and `lustre_dev_tools` to `gleam.toml`. Hex, the package server, permits 100 requests in a minute. `init` writes all packages at the same time, because each `gleam add` asks Hex about all packages again.
2. It adds `css = "assets/gleamfc.css"` in `[tools.gleamfc]`, and the link to that file in `[tools.lustre.html]`.
3. If the main module is still the one from `gleam new`, it sets the target to JavaScript, writes the component `src/NAME/app.gleamfc` and its test `test/NAME/app_test.gleam`, and writes a main module that starts the component. If you have your own `app.gleamfc` already, `init` writes no test.
4. It does `compile`.

With the option `--router`, the first app has two pages, their addresses, and a page for a wrong address. `init` then also adds the package `modem`, and it writes the files in the table in [2. The files](pages.md#pages-files). Two rules protect your code:

- A project with one page can get the router later, but only if nobody changed the main module, `app.gleamfc`, and `app_test.gleam`.
- If one of these files has other code, `init --router` changes nothing and reports an error with the names of the files.

All files that `init` writes pass `gleam format --check`, because `gleam new` adds that check to the project.

`gleam build` also compiles the tests. Thus, the first test uses only the names that the main module uses, and with `--router` also the pages. A change of the first component then gives no type error in the test.

`init` does not change a main module that has other code. If `[tools.lustre.html]` exists, `init` does not change it, and it tells you which line to add.

<a id="spec-cli-dev"></a>
### The development server

`dev` starts the server of [Lustre Dev Tools](https://hexdocs.pm/lustre_dev_tools). The configuration of the server is in `gleam.toml`, for example `port` in `[tools.lustre.dev]`.

The server runs `gleam build` after each change, and then the browser loads the page again. A second program that writes files at the same time is not safe: the browser can load the page between the two, with new styles and old code. Thus, `dev` puts a small program with the name `gleam` before the real one, only for this server. For a build, that program runs `compile`. The server then has only one build for all steps, and it shows the errors of gleamfc in the browser.

- The files of `dev` are in `build/gleamfc`.
- If the project has an error at the start, `dev` waits for the correction and then starts the server.
- When `dev` stops, the server also stops.
- The server compares two versions of a file by their size and their time in seconds. If you save two versions with the same size in the same second, the browser can show the first one. Save again to correct this.
- `dev` needs a Unix shell. On Windows, use WSL, or run `watch` and `gleam run -m lustre/dev start` in two terminals.

<a id="spec-document"></a>
## Effects for the document

A view describes only the elements of the app. The module `gleamfc/document` has two effects for the parts of the browser around it. They work in a browser. On a server, and in a server component, they do nothing.

| Function | Effect |
| --- | --- |
| `set_title(title)` | Change the title of the page. |
| `focus(id)` | After the next render, move the keyboard focus to the element with this ID. |

`focus` looks first in the component that returns the effect, and then in the document. If the element cannot have the focus by default, for example a `<main>`, `focus` adds `tabindex="-1"` and removes it when the focus goes to a different element.

<a id="spec-errors"></a>
## Error mapping

The Gleam compiler reports a type error at a line and a column of the generated module. The `compile` and `watch` commands change that location to the line and the column in the component file. They also show the line of the component file below the location.

A source map (a table from positions in one file to positions in another) does this. gleamfc makes it for each module in two parts:

1. Markup code. The compiler copies each Gleam expression of the markup into the module without changes. Only `gleam format` changes the white space and the trailing commas. Thus, the map finds each expression in both files, in the order of the code generator, with these ignored. It then maps a position character by character.
2. Script code. gleamfc copies the script without changes. The map finds the generated line by its text, with white space at the start and at the end ignored. If the same text is on more than one line, the map uses the same occurrence in both files. The formatter can also change the line breaks of a statement and sort the names of an import. The map then finds the statement by its start and compares its characters. In an import, it finds each name.

The map also has the positions of the defaults in `args` and of the argument names of a component call. Thus, an error for a wrong attribute or slot name shows that name.

Gleam sometimes marks a range that starts in generated code. The location then goes to the first code in that range that comes from the component file. If the range has no such code, the map has no source position. The output then keeps the generated location and adds the path of the component file.

If the condition of an `{#if}` is not a `Bool`, Gleam reports the generated `True` and `False` and not the condition. gleamfc shows one message at the condition, with the expected type `Bool`. If the pattern of a condition matches each value, Gleam reports the generated `_`. gleamfc shows the message at the condition and tells you to use `{@let}`.

If the type of the messages in some markup is a function, an event handler has no arguments. Gleam often reports the markup around the handler. gleamfc then adds a hint to the message. There is also a hint for `Option`, `Some`, or `None` with no import.

The generated module imports some modules with its own names, for example `gleamfc_element`. In a message, gleamfc writes the usual name, for example `element.Element(a)`.

<a id="spec-cli-format"></a>
### Format the component files

`gleam format` does not read `.gleamfc` files. The command `format` gives the code in each `<script>` to `gleam format` and writes the result into the file. It also formats the value of `args` and the arguments of each `{#view}`:

```html
<script args="
  tasks: List(Task),
  projects: List(Project),
  filter: Option(Int) = None,
  is_loading: Bool,
">
```

1. The code starts at the first column, on the line after the `<script>` tag.
2. If the arguments do not fit in one line of 80 columns, each argument goes on its own line. If they fit, they go on one line. The text of each argument stays as it is.
3. Arguments with a comment stay as they are.
4. The markup and the style stay as they are. A line break in the markup can add a space to the page.
5. If a file has an error, the command shows the error, does not change the file, and exits with code 1. It still formats the other files.
6. The line endings of the file stay the same, LF or CRLF.
7. With the option `--check`, the command writes no files. It exits with code 1 if a file is not formatted. Use this in CI.

The command does not change the meaning of a component, so the generated modules stay current.

<a id="spec-contracts"></a>
## Contracts

Preconditions:

1. The input is a UTF-8 file with the extension `.gleamfc` in the `src` directory of a Gleam project.
2. The project has `lustre` as a dependency if a component has markup.

Postconditions:

1. For a valid file, the compiler writes exactly one generated module, at the same path with the extension `.gleam`.
2. The script block appears in the generated module byte for byte, after formatting by `gleam format`.
3. For an invalid file, the compiler writes no module, prints one or more errors with a line and a column, and exits with code 1.
4. `gleamfc check` writes no files.

Invariants:

1. The compiler never overwrites a `.gleam` file that does not start with the gleamfc header.
2. The compiler output is deterministic: the same input gives the same bytes.
3. Each HTML element of the markup of a component with a scoped style has the scope class. The elements `<head>`, `<meta>`, `<link>`, and `<base>` do not have it, because a page does not show them.
4. For the same model, the HTML that the server renders and the first render in the browser have the same DOM nodes. Thus, hydration changes no node. There are two exceptions. The compiler applies the [Nesting rules](#spec-template-nesting) to one file, so it does not find wrong nesting across two components. Hydration replaces a [raw text element](#spec-template-raw) with an equal one, because Lustre cannot compare its content.

<a id="spec-proof"></a>
## Proof plan

1. Unit tests in `test/` cover the file parser, the markup parser, the code generator, the CSS scoper, the runtime helpers, and the command line. They run on JavaScript and on Erlang.
2. The example project in `examples/counter` has component files. `gleam run -m gleamfc -- build` and then `gleam build` must complete with zero errors.
3. `gleam run -m gleamfc -- check` in the example must exit with code 0 after a build.
4. A test in the example renders the view functions to HTML with `element.to_string` and compares the result.
5. A browser test opens the example page, clicks the buttons, and makes sure that the count changes.
6. Unit tests of `gleamfc/sourcemap` map a markup position, a view parameter, and a script position. They also rewrite a Gleam error, and keep a location in another module.
7. The browser test in `examples/fullstack` proves invariant 4. It counts the DOM changes in `#app` from the end of HTML parsing until hydration is done. The count must be 0 for SSR and SSG. It also proves that a component with local state renders in each mode and keeps its server-rendered button. A keyed list of two such components changes order, and each component keeps its element and its state. Without the key, these checks fail.
8. The nesting rules were compared with the HTML parser of Chromium for 222,495 chains of three elements. The compiler accepted no chain that Chromium changes.
9. The program in `fuzz/` writes random components and compares them with plain HTML in Chromium. The server HTML, the client render, and the page after hydration must have the same elements, attributes, and text. Each click must send the correct messages. Each element must have the same computed style as with the original CSS. The program does not use `[class]`. See rule 11 of [The style block](#spec-style).
10. Unit tests play the editor and `gleam lsp` against the language server. A test in `editors/test` starts the real server on both targets and in Neovim, and compares each position.

<a id="spec-open"></a>
## Open items

1. The VS Code extension does not start the language server. See [Language server](editors.md#editors-lsp).
