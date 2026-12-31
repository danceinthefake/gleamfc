# Move a Lustre app to gleamfc

<a id="migrate-problem"></a>
## Problem

You have a Lustre app, and its views are nested function calls. You want to use component files, but you do not want to write the app again. You can move one view at a time, because a component file becomes an ordinary Gleam module with a `view` function.

<a id="migrate-concepts"></a>
## Concepts

- **What stays.** `init`, `update`, the effects, the tests, and the style sheet. gleamfc changes nothing in them.
- **What moves.** The functions that return an `Element`. Each one that has its own markup can become a component file.
- **Import cycle.** Two modules that import each other. Gleam does not permit it. This is the one point to plan before you start. See [Move the types first](#migrate-types).

<a id="migrate-mechanism"></a>
## Mechanism

<a id="migrate-packages"></a>
### Update Lustre

gleamfc needs Lustre 5.6 or later. If Gleam reports that there is no compatible version of `lustre`, update only these two packages:

```sh
gleam deps update lustre gleam_otp
```

Lustre needs a new version of `gleam_otp`, but some versions of Lustre do not tell this to Gleam. An update of all packages can bring other problems into an old project, so do it later.

<a id="migrate-types"></a>
### Move the types first

In many Lustre apps, one module has the `Model` type, the `Msg` type, `update`, and `view`. A component needs `Model` and `Msg`, and the module needs the component. That is an import cycle.

Thus, put the types, `init`, and `update` into their own module, for example `src/shop/state.gleam`. Make the types public. Then the main module imports both:

```gleam
import lustre
import shop/page
import shop/state

pub fn main() -> Nil {
  let app = lustre.simple(state.init, state.update, page.view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
```

If the module is small, you can also change the file name from `.gleam` to `.gleamfc` and put all the code in the `<script>`. The name of the module stays the same. `src/shopping/app.gleamfc` in the [tutorial](tutorial.md) has this form.

<a id="migrate-views"></a>
### Move one view

Start with a small view that other views use. Its parameters become `args`:

```gleam
fn price_row(name: String, cents: Int, is_new: Bool) -> Element(msg) {
  html.li([attribute.class("row")], [
    html.span([], [html.text(name)]),
    html.text(int.to_string(cents)),
    case is_new {
      True -> html.em([], [html.text("New")])
      False -> element.none()
    },
  ])
}
```

`src/shop/price_row.gleamfc`:

```html
<script args="name: String, cents: Int, is_new: Bool = False">
import gleam/int
</script>

<li class="row">
  <span>{name}</span>{int.to_string(cents)}{#if is_new}<em>New</em>{/if}
</li>
```

The old views can call `price_row.view(name: "Tea", cents: 250, is_new: False)` until you move them too. In a `.gleam` file, you must write all arguments.

If a small view is for one page only, or if you have many small helpers, do not make a file for each one. Put them in one file with `{#view}`:

```html
{#view price(cents: Int)}
  <span class="price">{int.to_string(cents)}</span>
{/view}
```

A type that only these views use must be public: change `type Row` to `pub type Row`. In the same file, write `<.price cents={250} />`. In other files, write `<ui.price cents={250} />` if the file is `ui.gleamfc`. See [Small views in one file](spec.md#spec-template-views).

<a id="migrate-parts"></a>
### Move a large app in parts

You do not have to move all views. A component file can call a function in a `.gleam` file as a tag, if each argument of the function has a label. For example, `<chart.view points={points} />` calls `pub fn view(points points: List(Int)) -> Element(msg)`.

Two changes are necessary in the `.gleam` files that call a moved view:

1. To put markup between the tags of a call, the view must have an argument with the name `children`. If the old function has the label `body`, change it in each call.
2. The markup in a `{#slot}` is one `Element` and not a list. Put a list into `element.fragment`.

`src/shop/panel.gleamfc`:

```html
<script args="title: String, controls: Element(msg), children: List(Element(msg))">
</script>

<section>
  <h2>{title}</h2>
  {@render controls}
  {@render children}
</section>
```

A call in a `.gleam` file:

```gleam
panel.view(
  title: "Orders",
  controls: element.fragment(buttons),
  children: rows,
)
```

<a id="migrate-callbacks"></a>
### Remove the callbacks

In some apps, the main module gives each message to a page as an argument, because the page cannot import the main module. After you moved the types, the page can import `Msg` from the state module. Then the page needs only its data, and you can remove these arguments. Keep them in the small views that more than one page uses.

<a id="migrate-forms"></a>
### Forms

Put the label and the class names of a field into one small view, and give it the control as `children`:

```html
{#view field(label: String, children: List(Element(msg)))}
  <div><label class="label">{label}</label>{@render children}</div>
{/view}
```

If a message needs a number, write the conversion in the handler:

```html
<.field label="Project">
  <select on:input={fn(value) { ProjectChosen(int.parse(value) |> result.unwrap(0)) }}>
    {#each projects as project}
      <option value={int.to_string(project.id)} selected={project.id == form.project_id}>{project.name}</option>
    {/each}
  </select>
</.field>
```

<a id="migrate-router"></a>
### Pages with an address

A router needs no change. Keep the `Page` type, the functions for the addresses, and the messages of `modem` in the state module. Then write one component file that selects the page:

```html
{#case model.page}
  {:is HomePage}
    <.home />
  {:is OrderPage(id)}
    <.order id={id} />
  {:is NotFoundPage}
    <p>There is no page at this address.</p>
{/case}
```

Use `{#case}` here and not `{#if}`. If you add a page to the type, Gleam then reports the missing branch. If your app has no router yet, see [Add pages to an app that has code](pages.md#pages-existing).

If the app has its own JavaScript for the title of the page, you can replace it with the effect `document.set_title(text)` of `gleamfc/document`.

If each text of a page comes from a function with the same first argument, give the call a short name with `{@let}`:

```html
<header>
  {@let t = translate(language, _)}
  <h1>{t("title")}</h1>
  <p>{t("welcome")}</p>
</header>
```

<a id="migrate-web-components"></a>
### Web components from a different library

Write the tag of the web component as usual. If it needs a property and not an attribute, add `attribute.property` in braces. The name of an event keeps its capital letters, and `.decode` reads its data:

```html
<my-input
  label="Name"
  {attribute.property("value", json.string(name))}
  on:valueChange.decode={decode.at(["detail", "value"], decode.string) |> decode.map(Typed)}
></my-input>
```

<a id="migrate-table"></a>
### What to write

| Lustre | gleamfc |
| --- | --- |
| `html.text(name)` | `{name}` |
| `attribute.class("row " <> kind)` | `class="row {kind}"` |
| `attribute.attribute("aria-pressed", ...)` with a `case` | `aria-pressed={is_on}` with a `Bool` |
| A `case` that adds a class | `class:active={is_on}` |
| `attribute.style("width", w <> "%")` | `style:width="{w}%"` |
| `event.on_input(Typed)` | `on:input={Typed}` |
| `list.map(items, row)`, `list.index_map` | `{#each items as item}`, `{#each items as item, index}` |
| A private helper function that returns an `Element` | `{#view name(args)}` and `<.name />` |
| `case user { Some(user) -> ... None -> element.none() }` | `{#if user is Some(user)}...{/if}` |
| `case items { [] -> ... }` around a list | `{:else}` in `{#each}` |
| `keyed.ul`, `keyed.div` | `{#each items as item (item.id)}` |
| `let` before the element | `{@let total = ...}` as the first content of the element |
| `element.map(page.view(model.page), PageMsg)` | `{@render element.map(page.view(model.page), PageMsg)}` |
| `svg.circle(...)`, `element.namespaced(...)` | `<circle />` |
| An attribute that is not always there, `attribute.none()` | `{#if is_open}href={url}{/if}` in the tag |
| `[attribute.id("a"), ..attributes]` | `id="a" {..attributes}` |
| `attribute.default_value(name)` | `default_value={name}` |

If a page converts many numbers, import the function with a short name: `import gleam/int.{to_string as n}`. Then write `{n(count)}`.

<a id="migrate-stateful"></a>
### Components with local state

A module that calls `lustre.component` becomes a file with `<script component="tag-name">`. Keep the types, `init`, and `update` in the script. The types of the model and of the messages must be public. See [Components with local state](spec.md#spec-stateful).

| Lustre | gleamfc |
| --- | --- |
| The function with `lustre.component` and `lustre.register` | gleamfc makes it. Put the list of options in `pub fn options()`. |
| A constant with the tag name | gleamfc makes `tag_name`. |
| A function that calls `element.element(tag, ...)` | gleamfc makes `element(attributes, children)`. |
| `html.style([], ":host { ... }")` in the view | `:host { ... }` in the `<style>` |
| `component.default_slot([on_close(Closed)], [])` | `<slot {on_close(Closed)}></slot>` |
| `component.named_slot("title", [], [])` | `<slot name="title"></slot>` |
| `fn view(_)` | No `args` attribute |

If you call `keyed.element(menu.tag_name, attributes, children)`, call `menu.register()` before you start the app, because only `menu.element` registers the component for you.

<a id="migrate-space"></a>
### Spaces next to text

In Lustre, there is no space between two elements. In a component file, a line break next to text is one space, as in HTML. If the page must have no space there, put the text and the tag on one line, as in `price_row.gleamfc` above.

<a id="migrate-server"></a>
### Pages from a server

Two things can change if a server renders the page:

1. An empty `{#if}` keeps the elements after it during [hydration](rendering-modes.md#modes-hydration-rules). In Lustre, `element.none()` makes the browser replace them. A replaced field shows a new `default_value`, but a field that stays does not. If your app depends on this, put the field in a `{#key}` block. See [Values of form controls](spec.md#spec-template-forms).
2. Lustre puts comments around an `{#if}` in the HTML. If a test of your app searches the HTML for `Late: Monday`, write the full text in one expression, or remove the comments in the test.

<a id="migrate-styles"></a>
### Styles

Your style sheet continues to work, because gleamfc does not change a class name. You can move the rules of a component into its `<style>` later. There, a rule has an effect only on the elements of that file. See [The style block](spec.md#spec-style).

<a id="migrate-proof"></a>
## Proof

We moved one open-source Lustre app of another person in this way. It has three pages, SVG charts, and about 1,860 lines of view code. With one file for each view, it had 33 component files and about 910 lines. With one file for each part of the app and `{#view}` for the small views, it has 5 files and about 800 lines. A program did the same 400 random clicks and inputs in the old app and in both new versions. After each one, the elements, the attributes, and the text of the pages were the same. The tests of the app also passed.

Then we moved a second app, for the management of projects, with two large forms and about 2,170 lines of view code. It has 6 component files and about 660 lines now. A part of this difference comes from the removed callbacks and from one view for all fields, and you can do both in Lustre too. After each of 600 random actions, the pages and the requests to the server were the same as in the old app.

The third app controls a drill machine for circuit boards. Its main view is an SVG drawing with many conditions. Four modules had about 3,820 lines with the views and their helper functions, and now 6 component files have about 2,290 lines. All 659 tests of the app pass. After each of more than 3,000 random and planned steps, the elements, the attributes, and the text were the same as in the old app. We also put its 2,200 lines of CSS into the `<style>` of the components, and each element that we compared kept its computed styles. Only the names of the animations changed, because gleamfc scopes them.

The fourth app is a task board that an Erlang server renders. The browser hydrates it, and it also works without JavaScript. Its page had 1,240 lines. The page module and 7 component files now have 1,045 lines together. All 57 tests of the app pass, after we changed one piece of markup for the second point in [Pages from a server](#migrate-server). In two runs with 1,350 random actions and 56 page loads, the pages were the same as in the old app. During hydration, gleamfc kept all 7,295 elements of the server pages. The old app replaced 7,174 of them, because it uses `element.none()` for an absent error message.

The fifth project is a library of accessible components: an accordion, tabs, toggles, and a tooltip. Its 16 custom elements have local state, and most of their views are only a `<slot>`. Thus, the number of lines changed only from about 4,470 to about 4,090. After each of 1,500 random clicks, keys, and pointer moves, the elements, the attributes, the custom states, the focus, and the form data were the same as in the old version. Outside a browser, `element` now also renders the content of the shadow root. In the old version, that content needs JavaScript.

The sixth app shows the processes and the memory of a running Erlang system. Its pages are one [server component](rendering-modes.md#modes-live) on Erlang. We moved 11 of its view modules and kept the others in Gleam, so both kinds call each other. These modules had about 3,220 lines and now have about 1,740. A part of this difference comes from long comments that we made shorter. All 239 tests of the web package pass. After each of 4,900 random steps, the elements, the attributes, the text, and the events were the same as in the old app. Only spaces at the start or the end of some texts and classes were different.

The seventh app is for the bookings of a large scout camp. It has a router with six types of pages, translations, forms, and web components from a different library. Its views had about 3,580 lines, and now 11 component files have about 1,780. A part of this difference comes from fewer arguments and from one view for three similar search fields. You can do both in Lustre too. All 155 tests of the app pass. In 30 random walks with about 9,000 actions, the elements, the attributes, the text, the address, and the requests to the server were the same as in the old app. This comparison ignores spaces at the start and the end of a text. In 4 more walks that compare these spaces, they were the same too.
