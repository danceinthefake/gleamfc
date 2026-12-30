# Tutorial: a shopping list

In this tutorial, you make a small app with gleamfc. You can add items to a list and mark the items that you bought. You need no experience with gleamfc or Lustre, but you must know the basics of Gleam. The [Gleam language tour](https://tour.gleam.run) teaches them.

<a id="tutorial-start"></a>
## 1. Start the app

Make a project with the name `shopping`:

```sh
gleam new shopping
cd shopping
```

Add gleamfc to `[dependencies]` in `gleam.toml`. The path is for a copy of the gleamfc repository next to `shopping`:

```toml
gleamfc = { path = "../gleamfc" }
```

Prepare the project, and start the app:

```sh
gleam run -m gleamfc -- init
gleam run -m gleamfc -- dev
```

Open <http://localhost:1234>. The page shows a button that counts. Keep `dev` open in the terminal for the full tutorial. Each time you save a file, the browser shows the change, and the app starts again from its first state.

<a id="tutorial-parts"></a>
## 2. The parts of a component

Open `src/shopping/app.gleamfc`. A component file has three parts:

- The `<script>` has Gleam code. Its `args` attribute has the arguments of the view, here `count: Int`.
- The markup is everything outside `<script>` and `<style>`. Gleam code goes in braces, for example `{int.to_string(count)}`.
- The `<style>` has CSS. The styles change only this component.

The code follows the pattern of Lustre, which has four names:

- The *model* is the data of the app. Here, it is one number.
- `init` makes the first model.
- A *message* tells what happened, for example `Pressed`.
- `update` gets the model and a message, and it returns the new model.

The markup shows the model. The button has `on:click={Pressed}`, so a click sends the message `Pressed`. Then `update` returns a new model, and the page shows it.

gleamfc makes the file `app.gleam` from this file. Do not edit `app.gleam`. The file `src/shopping.gleam` starts the app, and you do not have to change it. The file `test/shopping/app_test.gleam` has a test for the counter. You change it in step 8.

<a id="tutorial-list"></a>
## 3. Show a list

Now you change the counter into a list. While you change the three parts, the browser can show errors, because the parts do not agree yet. The errors go away after the last part.

Replace the script of `src/shopping/app.gleamfc` with this:

```html
<script args="model: Model">
import gleam/list

pub type Item {
  Item(id: Int, name: String, is_bought: Bool)
}

pub type Model {
  Model(items: List(Item))
}

pub type Msg {
  ItemPressed(id: Int)
}

pub fn init(_flags: Nil) -> Model {
  Model(items: [
    Item(id: 1, name: "Apples", is_bought: False),
    Item(id: 2, name: "Bread", is_bought: True),
  ])
}

pub fn update(model: Model, msg: Msg) -> Model {
  case msg {
    ItemPressed(id) -> Model(items: list.map(model.items, change(_, id)))
  }
}

fn change(item: Item, id: Int) -> Item {
  case item.id == id {
    True -> Item(..item, is_bought: !item.is_bought)
    False -> item
  }
}
</script>
```

Replace the markup of `src/shopping/app.gleamfc` with this:

```html
<main>
  <h1>Shopping list</h1>
  <ul>
    {#each model.items as item (item.id)}
      <li>
        <button
          class:bought={item.is_bought}
          aria-pressed={item.is_bought}
          on:click={ItemPressed(item.id)}
        >
          {item.name}
        </button>
      </li>
    {/each}
  </ul>
</main>
```

Replace the style of `src/shopping/app.gleamfc` with this:

```html
<style>
main {
  max-width: 480px;
  margin: 64px auto;
  padding: 0 16px;
  font: 16px/1.5 system-ui, sans-serif;
}

ul { padding: 0; list-style: none; }

button { min-height: 44px; font: inherit; cursor: pointer; }

.bought { text-decoration: line-through; }
</style>
```

Click "Apples". A line goes through the text.

- `{#each model.items as item (item.id)}` repeats its content for each item. The value in parentheses is the *key*. With a key, an item keeps its elements if the order of the list changes.
- `class:bought={item.is_bought}` adds the class `bought` if the value is `True`.
- `aria-pressed={item.is_bought}` tells a screen reader if the button is on.
- A message can have data. `ItemPressed(item.id)` tells `update` which item it must change.

<a id="tutorial-component"></a>
## 4. Make a second component

The markup of one item can have its own file. Then you can use it in more than one place.

Make the file `src/shopping/row.gleamfc`:

```html
<script args="name: String, is_bought: Bool, on_press: msg"></script>

<button class:bought={is_bought} aria-pressed={is_bought} on:click={on_press}>
  {name}
</button>

<style>
button {
  width: 100%;
  min-height: 44px;
  margin-bottom: 8px;
  padding: 0 16px;
  border: 1px solid #176b43;
  border-radius: 8px;
  background: white;
  font: inherit;
  text-align: left;
  cursor: pointer;
}

.bought { color: #595959; text-decoration: line-through; }
</style>
```

This component has no model and no messages of its own. It gets its data and the message for a click from the caller. The type `msg` starts with a lowercase letter, so it can be any type.

Add this import at the start of the script of `src/shopping/app.gleamfc`:

```gleam
import shopping/row
```

Replace the markup of `src/shopping/app.gleamfc` with this:

```html
<main>
  <h1>Shopping list</h1>
  <ul>
    {#each model.items as item (item.id)}
      <li>
        <row.view
          name={item.name}
          is_bought={item.is_bought}
          on_press={ItemPressed(item.id)}
        />
      </li>
    {/each}
  </ul>
</main>
```

`<row.view />` calls the component, as `row.view(...)` does in Gleam. If you forget an argument, the Gleam compiler tells you.

In the terminal, gleamfc now shows two warnings: the selectors `button` and `.bought` in `app.gleamfc` match no element. The button is now in `row.gleamfc`, and the styles of one file do not change a different file. Delete the lines that start with `button` and `.bought` from the style of `app.gleamfc`, and the warnings go away.

<a id="tutorial-form"></a>
## 5. Add an item

To add an item, the app must know the text in the field. Thus, the text is a part of the model.

Replace the script of `src/shopping/app.gleamfc` with this:

```html
<script args="model: Model">
import gleam/list
import gleam/string
import shopping/row

pub type Item {
  Item(id: Int, name: String, is_bought: Bool)
}

pub type Model {
  Model(items: List(Item), next_id: Int, text: String)
}

pub type Msg {
  ItemPressed(id: Int)
  Typed(text: String)
  AddPressed
}

pub fn init(_flags: Nil) -> Model {
  Model(items: [], next_id: 1, text: "")
}

pub fn update(model: Model, msg: Msg) -> Model {
  case msg {
    ItemPressed(id) ->
      Model(..model, items: list.map(model.items, change(_, id)))
    Typed(text) -> Model(..model, text:)
    AddPressed -> add(model, string.trim(model.text))
  }
}

fn change(item: Item, id: Int) -> Item {
  case item.id == id {
    True -> Item(..item, is_bought: !item.is_bought)
    False -> item
  }
}

fn add(model: Model, name: String) -> Model {
  case name {
    "" -> model
    _ -> {
      let item = Item(id: model.next_id, name:, is_bought: False)
      Model(
        items: list.append(model.items, [item]),
        next_id: model.next_id + 1,
        text: "",
      )
    }
  }
}
</script>
```

Replace the markup of `src/shopping/app.gleamfc` with this:

```html
<main>
  <h1>Shopping list</h1>
  <form on:submit={AddPressed}>
    <label for="name">New item</label>
    <input id="name" value={model.text} on:input={Typed} />
    <button>Add</button>
  </form>
  <ul>
    {#each model.items as item (item.id)}
      <li>
        <row.view
          name={item.name}
          is_bought={item.is_bought}
          on_press={ItemPressed(item.id)}
        />
      </li>
    {/each}
  </ul>
</main>
```

Replace the style of `src/shopping/app.gleamfc` with this:

```html
<style>
main {
  max-width: 480px;
  margin: 64px auto;
  padding: 0 16px;
  font: 16px/1.5 system-ui, sans-serif;
}

form { display: flex; gap: 8px; align-items: center; }

input { flex: 1; min-width: 0; }

input, button { min-height: 44px; padding: 0 12px; font: inherit; }

ul { padding: 0; list-style: none; }
</style>
```

Type "Milk" and press Enter. The item is in the list, and the field is empty again.

- `on:input={Typed}` sends `Typed` with the new text after each key. Here, `Typed` has no argument, because the event gives it.
- `value={model.text}` shows the text of the model in the field. Thus, `text: ""` in `add` makes the field empty.
- `on:submit={AddPressed}` sends the message for a click on "Add" and for the Enter key. The browser does not load a new page.

<a id="tutorial-conditions"></a>
## 6. Show how many items are left

Add this import at the start of the script of `src/shopping/app.gleamfc`:

```gleam
import gleam/int
```

Replace the markup of `src/shopping/app.gleamfc` with this:

```html
<main>
  {@let left = list.count(model.items, fn(item) { !item.is_bought })}
  <h1>Shopping list</h1>
  <form on:submit={AddPressed}>
    <label for="name">New item</label>
    <input id="name" value={model.text} on:input={Typed} />
    <button>Add</button>
  </form>
  {#if left > 0}
    <p>Items to buy: {int.to_string(left)}</p>
  {:else if model.items != []}
    <p>You have everything.</p>
  {/if}
  <ul>
    {#each model.items as item (item.id)}
      <li>
        <row.view
          name={item.name}
          is_bought={item.is_bought}
          on_press={ItemPressed(item.id)}
        />
      </li>
    {:else}
      <li>The list is empty.</li>
    {/each}
  </ul>
</main>
```

- `{@let left = ...}` gives a name to a value. It must be the first content of its element.
- `{#if}` shows its content only if the condition is `True`.
- `{:else}` in an `{#each}` shows its content if the list is empty.
- Text in braces must be a `String`. Thus, a number needs `int.to_string`.

<a id="tutorial-errors"></a>
## 7. Read an error

Make an error on purpose. In `app.gleamfc`, change `name={item.name}` to `name={item.id}`, and save the file. The browser and the terminal show this message:

```text
error: Type mismatch
    ┌─ src/shopping/app.gleamfc:73:17
    │
 73 │           name={item.id}
    │                 ^^^^^^^

Expected type:

    String

Found type:

    Int
```

The message comes from the Gleam compiler, but the line is in your component file. The line number can be different if you have more or fewer empty lines. Change the code back, and the app works again.

<a id="tutorial-test"></a>
## 8. Test the app

After each change, you can click through the app to see if it still works. A test does this for you. The test from `init` is for the counter, so it does not fit your app.

Replace the content of `test/shopping/app_test.gleam` with this:

```gleam
import lustre
import lustre/dev/query
import lustre/dev/simulate.{type Simulation}
import shopping/app

pub fn the_list_counts_the_items_test() {
  let name = query.element(matching: query.id("name"))
  let form = query.element(matching: query.tag("form"))
  let milk =
    query.element(
      matching: query.tag("button") |> query.and(query.text("Milk")),
    )
  lustre.simple(app.init, app.update, app.view)
  |> simulate.start(Nil)
  |> see("The list is empty.")
  |> simulate.input(on: name, value: "Milk")
  |> simulate.submit(on: form, fields: [])
  |> see("Items to buy: 1")
  |> simulate.click(on: milk)
  |> see("You have everything.")
}

/// Makes sure that an element of the page has exactly this text.
fn see(page: Simulation(model, msg), text: String) -> Simulation(model, msg) {
  let is_visible =
    query.has(in: simulate.view(page), matching: query.text(text))
  assert is_visible as { "The page does not show: " <> text }
  page
}
```

Open a second terminal in the project, and run the test:

```sh
gleam test
```

- `simulate` starts the app with no browser and sends events to it.
- `query` finds an element, for example by its `id` or its text.
- `see` is an ordinary function of this file. If the text is not on the page, the test fails and shows the text.

The test must run while `dev` is open, or after `gleam run -m gleamfc -- compile`. If not, it uses the old page. The guide [Test an app](testing.md) tells you more.

<a id="tutorial-publish"></a>
## 9. Publish the app

Press Ctrl+C to stop `dev`. Then make the files for a web server:

```sh
gleam run -m gleamfc -- compile
gleam run -m lustre/dev build
```

The `dist` folder has the page, the JavaScript, and the styles. You can put this folder on each web server for static files.

If you use Git, commit the `.gleamfc` files and also the `.gleam` files that gleamfc makes.

<a id="tutorial-next"></a>
## Where to go from here

- This app has one page. The [next tutorial](pages.md) makes an app with pages that have their own addresses.
- The list is empty again after a reload. The [habit tracker](../examples/habits) shows how to keep data in the browser.
- The [editor guide](editors.md) tells you how to get colors, errors, and completion in your editor.
- [Markup syntax](../README.md#readme-syntax) is a short list of all the syntax, and the [spec](spec.md#spec-template) has the full rules.
- [Rendering modes](rendering-modes.md) tells you how to make the page on a server.
