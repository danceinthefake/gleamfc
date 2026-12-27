# Tutorial: an app with pages

An app with one page has one address. If the user reloads the page, or sends the address to a friend, the app starts at the beginning. In this tutorial, you make a cookbook with more pages. Each page has its own address, and the Back button of the browser works.

You must know the basics of gleamfc. The [first tutorial](tutorial.md) teaches them.

<a id="pages-start"></a>
## 1. Start the app

Make a project with the name `cookbook`:

```sh
gleam new cookbook
cd cookbook
```

Add gleamfc to `[dependencies]` in `gleam.toml`. The path is for a copy of the gleamfc repository next to `cookbook`:

```toml
gleamfc = { path = "../gleamfc" }
```

Prepare the project with the option `--router`, and start the app:

```sh
gleam run -m gleamfc -- init --router
gleam run -m gleamfc -- dev
```

Open <http://localhost:1234>. The page has a menu with two links. Select "About", and the address changes to `/about`. Then open <http://localhost:1234/wrong>. The app shows "Page not found".

If you did `init` without `--router` before, you can do it again with the option. This works only while the files of `init` have no changes.

<a id="pages-files"></a>
## 2. The files

| File | Content |
| --- | --- |
| `src/cookbook/route.gleam` | The type `Page`, with one value for each page. `from_uri` gives the page of an address, `href` gives the address of a page, and `title` gives its title. |
| `src/cookbook/app.gleamfc` | The model, the messages, the menu, and the `{#case}` that selects the page. |
| `src/cookbook/pages/home.gleamfc` | The home page. |
| `src/cookbook/pages/about.gleamfc` | The page "About". |
| `src/cookbook.gleam` | The start of the app. You do not have to change it. |

The package [modem](https://hexdocs.pm/modem) connects the app and the address. A click on a link then does these steps:

1. modem stops the browser, so it does not load the page again. It changes the address.
2. modem sends the message `PageOpened` with the new page.
3. `update` puts the page into the model.
4. The `{#case}` shows the component of that page.

`update` also returns the effect of `document.set_title`, so the tab of the browser shows the title of the page. The history and a bookmark then have the correct name too.

The effect `document.focus` moves the keyboard focus to the new page. Without it, the focus stays on the link. A screen reader then usually does not read the new page, and the Tab key goes to the next link of the menu. `<main>` has the title of the page in `aria-label`, so a screen reader has a name for it.

The Back button also sends `PageOpened`. After a reload, `init` reads the address with `modem.initial_uri`.

The model stays while the user goes from page to page. Press the button on the home page, open "About", and go back. The number is still there.

<a id="pages-add"></a>
## 3. Add a page

Now you add a page for each recipe. Its address has a number, for example `/recipes/2`.

Start with the type. In `src/cookbook/route.gleam`, add this after `About`:

```gleam
  Recipe(id: Int)
```

Save the file. The terminal shows two errors, because `href` and `title` do not know the new page. In `src/cookbook/route.gleam`, add this after `About -> "/about"`:

```gleam
    Recipe(id) -> "/recipes/" <> int.to_string(id)
```

In `src/cookbook/route.gleam`, add this after `About -> "About - cookbook"`:

```gleam
    Recipe(id) -> "Recipe " <> int.to_string(id) <> " - cookbook"
```

In `src/cookbook/route.gleam`, add this after `["about"] -> About`:

```gleam
    ["recipes", id] ->
      int.parse(id) |> result.map(Recipe) |> result.unwrap(NotFound)
```

An address such as `/recipes/soup` has no number, so it shows "Page not found". In `src/cookbook/route.gleam`, replace `import gleam/uri.{type Uri}` with this:

```gleam
import gleam/int
import gleam/result
import gleam/uri.{type Uri}
```

Gleam does not tell you about a missing address in `from_uri`, because `_` accepts each address.

Now `route.gleam` is complete, and Gleam finds the next place, the component of the app:

```text
error: Inexhaustive patterns
    ┌─ src/cookbook/app.gleamfc:54:12
    │
 54 │     {#case model.page}
    │            ^^^^^^^^^^

This case expression does not have a pattern for all possible values. If it
is run on one of the values without a pattern then it will crash.

The missing patterns are:

    route.Recipe(id:)
```

This is the reason for the `{#case}`. An `{#if}` gives no message for a missing page.

Make the file `src/cookbook/pages/recipe.gleamfc`:

```html
<script args="id: Int">
import cookbook/route.{Recipe}
import gleam/int
</script>

<h1>Recipe {int.to_string(id)}</h1>
<p><a href={route.href(Recipe(id + 1))}>Next recipe</a></p>
```

Always use `route.href` for a link in the app. If you change an address, you then change it in one file.

The last step is the app. In `src/cookbook/app.gleamfc`, replace `import cookbook/route.{type Page, About, Home, NotFound}` with this:

```gleam
import cookbook/pages/recipe
import cookbook/route.{type Page, About, Home, NotFound, Recipe}
```

In `src/cookbook/app.gleamfc`, add this after `<about.view />`:

```html
      {:is Recipe(id)}
        <recipe.view id={id} />
```

In `src/cookbook/app.gleamfc`, add this after `<.link to={About} current={model.page} text="About" />`:

```html
    <.link to={Recipe(1)} current={model.page} text="First recipe" />
```

The menu now opens the first recipe. The link "Next recipe" opens `/recipes/2`.

<a id="pages-push"></a>
## 4. Open a page from `update`

A link is the best way to open a page. But sometimes the app opens a page after a different event, for example after a form is sent. `modem.push` does this. It is an effect, so `update` returns it with the model.

As an example, the button on the home page now also opens the first recipe. In `src/cookbook/app.gleamfc`, replace `Pressed -> #(Model(..model, count: model.count + 1), effect.none())` with this:

```gleam
    Pressed -> #(
      Model(..model, count: model.count + 1),
      modem.push(route.href(Recipe(1)), None, None),
    )
```

Add this import at the start of the script of `src/cookbook/app.gleamfc`:

```gleam
import gleam/option.{None}
```

The two `None` values are for the query and the fragment, the parts of an address after `?` and `#`. If the Back button must not show the old page again, use `modem.replace`.

<a id="pages-data"></a>
## 5. Load data from a server

The recipe pages have no recipes yet. Now the app loads them from the server. A request takes time, and it can fail, so the page needs three views: one while it waits, one after an error, and one with the data.

First, make the data. The server of `dev` sends each file in `assets`. Make the file `assets/recipes.json`:

```json
[
  { "id": 1, "name": "Tomato soup", "minutes": 30 },
  { "id": 2, "name": "Pancakes", "minutes": 20 }
]
```

The package [rsvp](https://hexdocs.pm/rsvp) sends requests. Open a second terminal in the project, and add the package:

```sh
gleam add rsvp
```

This part has no markup, so it goes into an ordinary Gleam module. Make the file `src/cookbook/recipes.gleam`:

```gleam
//// The recipes, and the request that loads them.

import gleam/dynamic/decode.{type Decoder}
import lustre/effect.{type Effect}
import rsvp

pub type Recipe {
  Recipe(id: Int, name: String, minutes: Int)
}

/// Data from a server.
pub type Load(data) {
  Loading
  Failed
  Loaded(data)
}

/// Loads all recipes, and then sends a message with the result.
pub fn load(message: fn(Load(List(Recipe))) -> msg) -> Effect(msg) {
  let handler =
    rsvp.expect_json(decode.list(decoder()), fn(result) {
      case result {
        Ok(recipes) -> message(Loaded(recipes))
        Error(_) -> message(Failed)
      }
    })
  rsvp.get("/recipes.json", handler)
}

fn decoder() -> Decoder(Recipe) {
  use id <- decode.field("id", decode.int)
  use name <- decode.field("name", decode.string)
  use minutes <- decode.field("minutes", decode.int)
  decode.success(Recipe(id:, name:, minutes:))
}
```

- The type `Load` has one value for each of the three views. Thus, the model cannot have an error and data at the same time.
- The *decoder* reads the JSON text. If a field is missing or has a different type, the result is an error.

Now the page shows the three views. Replace the content of `src/cookbook/pages/recipe.gleamfc` with this:

```html
<script args="id: Int, recipes: Load(List(Recipe)), on_retry: msg">
import cookbook/recipes.{type Load, type Recipe, Failed, Loaded, Loading}
import cookbook/route
import gleam/int
import gleam/list
</script>

{#case recipes}
  {:is Loading}
    <p role="status">Loading the recipe...</p>
  {:is Failed}
    <p role="alert">The recipe did not load.</p>
    <button on:click={on_retry}>Try again</button>
  {:is Loaded(all)}
    {#case list.find(all, fn(recipe) { recipe.id == id })}
      {:is Ok(recipe)}
        <h1>{recipe.name}</h1>
        <p>Time: {int.to_string(recipe.minutes)} minutes</p>
        <p><a href={route.href(route.Recipe(id + 1))}>Next recipe</a></p>
      {:is Error(Nil)}
        <h1>Recipe not found</h1>
        <p><a href={route.href(route.Recipe(1))}>Go to the first recipe</a></p>
    {/case}
{/case}
```

A screen reader reads the text with `role="alert"` immediately. The button is important: without it, the user must load the full app again after a short network problem.

The app keeps the recipes in its model. In `src/cookbook/app.gleamfc`, replace `Model(page: Page, count: Int)` with this:

```gleam
  Model(page: Page, count: Int, recipes: Load(List(Recipe)))
```

In `src/cookbook/app.gleamfc`, add this after `PageOpened(Page)`:

```gleam
  RecipesLoaded(Load(List(Recipe)))
  RetryPressed
```

The request starts together with the app. In `src/cookbook/app.gleamfc`, replace `#(Model(page:, count: 0), effect.batch([links, show_title(page)]))` with this:

```gleam
  #(
    Model(page:, count: 0, recipes: Loading),
    effect.batch([links, show_title(page), recipes.load(RecipesLoaded)]),
  )
```

In `src/cookbook/app.gleamfc`, add this after `case msg {`:

```gleam
    RecipesLoaded(recipes) -> #(Model(..model, recipes:), effect.none())
    RetryPressed -> #(
      Model(..model, recipes: Loading),
      recipes.load(RecipesLoaded),
    )
```

In `src/cookbook/app.gleamfc`, replace `<recipe.view id={id} />` with this:

```html
        <recipe.view id={id} recipes={model.recipes} on_retry={RetryPressed} />
```

In `src/cookbook/app.gleamfc`, replace `import cookbook/pages/recipe` with this:

```gleam
import cookbook/pages/recipe
import cookbook/recipes.{type Load, type Recipe, Loading}
```

The menu now opens "Tomato soup". To see the error, write a wrong comma into `assets/recipes.json` and load the page again. Then correct the file and select "Try again".

<a id="pages-data-page"></a>
### Data for one page

This app loads all recipes one time. If there are too many, load only the recipe of the page, each time `PageOpened` comes. Then a slow answer can come after the user opened a different page. Thus, put the ID into the message, for example `RecipeLoaded(id, result)`, and ignore the answer in `update` if its page is not open.

<a id="pages-api"></a>
### A different server during development

If the data comes from your own server program, the browser does not give the answer to the app by default, because the program has a different port than `dev`. But `dev` can pass the requests to it. Add this to `gleam.toml`, with the port of your program, and start `dev` again:

```toml
[tools.lustre.dev]
proxy = { from = "/api", to = "http://localhost:3000/api" }
```

A request to `/api/recipes` then goes to your program.

<a id="pages-title"></a>
### A title with loaded data

If the title needs loaded data, for example the name of a recipe, set it again when the data comes. In that branch of `update`, return `document.set_title(recipe.name)`.

A `<title>` in the markup of a page has no effect, because the browser uses only the first one, in the `<head>`. gleamfc shows a warning for it. On a server, the title is in the page shell. See [The page shell](rendering-modes.md#modes-shell).

<a id="pages-publish"></a>
## 6. Publish the app

Press Ctrl+C to stop `dev`. Then make the files for a web server:

```sh
gleam run -m gleamfc -- compile
gleam run -m lustre/dev build
```

The `dist` folder has only one page, `index.html`. If a user opens `/about` directly, the server looks for a file with that name and does not find it. Thus, the server must send `index.html` for each address that is not a file. `dev` does this already. The configuration depends on your server:

- nginx: write `try_files $uri /index.html;` in the `location /` block.
- GitHub Pages, and other servers that send `404.html` for an unknown address: make a copy of `index.html` with the name `404.html`. The status of the answer is then 404, but the page works.

With the first type of server, a request for a missing data file also gets `index.html`. rsvp accepts only JSON, so the page then shows the error with "Try again".

The addresses start with `/`, so the app must be at the root of its domain.

<a id="pages-existing"></a>
## Add pages to an app that has code

`init --router` does not change your code. To add pages to an app that exists, do these steps:

1. Run `gleam add modem`.
2. Make a new project with `--router` in a different folder. Copy its `route.gleam`, and change the pages.
3. Add `page: Page` to your model and `PageOpened(Page)` to your messages.
4. In `init`, read the first page and return the effect of `modem.init`, as the new project does. Set the title there and for each `PageOpened`. If the page is different from the one before, also move the focus to it with `document.focus`. If your app uses `lustre.simple`, change it to `lustre.application`, because `init` and `update` now return an effect too.
5. In your view, select the page with `{#case model.page}`.

To move a router that you wrote with Lustre, see [Pages with an address](migrate.md#migrate-router).
