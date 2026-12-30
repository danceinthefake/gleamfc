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
| `test/cookbook/app_test.gleam` | A first test for the app. Run it with `gleam test`. |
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

<a id="pages-title"></a>
### A title with loaded data

If the title needs loaded data, for example the name of a recipe, set it again when the data comes. In that branch of `update`, return `document.set_title(recipe.name)`.

A `<title>` in the markup of a page has no effect, because the browser uses only the first one, in the `<head>`. gleamfc shows a warning for it. On a server, the title is in the page shell. See [The page shell](rendering-modes.md#modes-shell).

<a id="pages-form"></a>
## 6. Send a form to a server

Now the user can add a recipe. The form has more states than the page before: the text can be wrong, the request can take time, and it can fail. In each state, the text of the user must stay.

A file cannot accept a new recipe, so the app needs a server program. This small one keeps the recipes in its memory, and it is only for this tutorial. Make the file `server.mjs`:

```js
// A small server that keeps the recipes in its memory.
import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { json } from "node:stream/consumers";

const recipes = JSON.parse(readFileSync("assets/recipes.json", "utf8"));

async function answer(request) {
  if (request.method !== "POST") return [200, recipes];
  const { name, minutes } = await json(request).catch(() => ({}));
  if (!name || !Number.isInteger(minutes)) return [400, "Wrong recipe"];
  const recipe = { id: recipes.length + 1, name, minutes };
  recipes.push(recipe);
  return [200, recipe];
}

createServer(async (request, response) => {
  const [status, data] = await answer(request);
  response.writeHead(status, { "content-type": "application/json" });
  response.end(JSON.stringify(data));
}).listen(3000);
```

The server also checks the data, because a request can come from a different program than your app.

The server has a different port than `dev`, so the browser does not give its answers to the app by default. But `dev` can pass the requests to it. Add this to `gleam.toml`:

```toml
[tools.lustre.dev]
proxy = { from = "/api", to = "http://localhost:3000/api" }
```

Add the package that writes JSON, and start the server:

```sh
gleam add gleam_json
node server.mjs
```

Then stop `dev` with Ctrl+C and start it again, because it reads `gleam.toml` only at the start.

The recipes now come from the server too. In `src/cookbook/recipes.gleam`, replace `rsvp.get("/recipes.json", handler)` with this:

```gleam
  rsvp.get("/api/recipes", handler)
```

The answer to a new recipe has the same form as a recipe in the list, so the form uses the same decoder. In `src/cookbook/recipes.gleam`, replace `fn decoder() -> Decoder(Recipe) {` with this:

```gleam
pub fn decoder() -> Decoder(Recipe) {
```

<a id="pages-form-draft"></a>
### The text and the checks

A *draft* is the recipe while the user writes it. Its fields are texts, because the user can write each text into a field. Make the file `src/cookbook/draft.gleam`:

```gleam
//// A new recipe while the user writes it.

import cookbook/recipes.{type Recipe}
import gleam/int
import gleam/json
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/document
import lustre/effect.{type Effect}
import rsvp

pub type Draft {
  Draft(name: String, minutes: String, status: Status)
}

pub type Status {
  Editing
  Incorrect
  Sending
  NotSaved
}

pub const empty = Draft(name: "", minutes: "", status: Editing)

/// Sends the draft if it is correct. If not, moves the focus to the first
/// wrong field.
pub fn send(
  draft: Draft,
  message: fn(Result(Recipe, Nil)) -> msg,
) -> #(Draft, Effect(msg)) {
  case draft.status, check_name(draft), check_minutes(draft) {
    // The user pressed the button two times.
    Sending, _, _ -> #(draft, effect.none())
    _, Error(_), _ -> #(
      Draft(..draft, status: Incorrect),
      document.focus("name"),
    )
    _, _, Error(_) -> #(
      Draft(..draft, status: Incorrect),
      document.focus("minutes"),
    )
    _, Ok(name), Ok(minutes) -> #(
      Draft(..draft, status: Sending),
      post(name, minutes, message),
    )
  }
}

pub fn check_name(draft: Draft) -> Result(String, String) {
  case string.trim(draft.name) {
    "" -> Error("Write a name.")
    name -> Ok(name)
  }
}

pub fn check_minutes(draft: Draft) -> Result(Int, String) {
  case int.parse(string.trim(draft.minutes)) {
    Ok(minutes) if minutes > 0 -> Ok(minutes)
    _ -> Error("Write a whole number, for example 30.")
  }
}

/// The error of a check. There is none before the user tries to save.
pub fn error(draft: Draft, check: Result(value, String)) -> Option(String) {
  case draft.status, check {
    Incorrect, Error(text) -> Some(text)
    _, _ -> None
  }
}

fn post(
  name: String,
  minutes: Int,
  message: fn(Result(Recipe, Nil)) -> msg,
) -> Effect(msg) {
  let body =
    json.object([#("name", json.string(name)), #("minutes", json.int(minutes))])
  let handler =
    rsvp.expect_json(recipes.decoder(), fn(answer) {
      message(result.replace_error(answer, Nil))
    })
  rsvp.post("/api/recipes", body, handler)
}
```

- A check gives the correct value or the text of the error. Thus, `send` cannot send a value that has no check.
- `Sending` stops the second request. A button with `disabled` is not sufficient, because the page changes a short time after the click, and a fast second click comes before that.
- The focus goes to the wrong field, so the user can correct it immediately.

<a id="pages-form-page"></a>
### The page with the form

Make the file `src/cookbook/pages/new_recipe.gleamfc`:

```html
<script args="
  form: Draft,
  on_name: fn(String) -> msg,
  on_minutes: fn(String) -> msg,
  on_save: msg,
">
import cookbook/draft.{type Draft, NotSaved, Sending}
import gleam/option.{type Option, None, Some}
</script>

<h1>New recipe</h1>
<form novalidate on:submit={on_save}>
  <.field
    id="name"
    label="Name"
    value={form.name}
    error={draft.error(form, draft.check_name(form))}
    on_type={on_name}
  />
  <.field
    id="minutes"
    label="Time in minutes"
    value={form.minutes}
    error={draft.error(form, draft.check_minutes(form))}
    on_type={on_minutes}
  />
  {#if form.status == NotSaved}
    <p role="alert">The server did not save the recipe. Try again.</p>
  {/if}
  <button>{#if form.status == Sending}Saving...{:else}Save{/if}</button>
</form>

{#view field(
  id: String,
  label: String,
  value: String,
  error: Option(String),
  on_type: fn(String) -> msg,
)}
  <label for={id}>{label}</label>
  <input
    id={id}
    value={value}
    aria-invalid={error != None}
    aria-describedby={id <> "-error"}
    on:input={on_type}
  />
  <p id={id <> "-error"} class="error">{#if error is Some(text)}{text}{/if}</p>
{/view}

<style>
form { max-width: 320px; margin: 0 auto; text-align: left; }
label { display: block; margin-bottom: 4px; }
input { box-sizing: border-box; width: 100%; min-height: 44px; padding: 8px 12px; font: inherit; }
button { min-height: 44px; padding: 0 16px; font: inherit; }
.error { min-height: 24px; margin: 4px 0 16px; color: #9b1c14; }
</style>
```

- `novalidate` stops the messages of the browser, because the form shows its own.
- `aria-describedby` connects the field and its error, so a screen reader reads both when the focus comes.

The form needs an address. In `src/cookbook/route.gleam`, add this after `Recipe(id: Int)`:

```gleam
  NewRecipe
```

In `src/cookbook/route.gleam`, add this after `About -> "/about"`:

```gleam
    NewRecipe -> "/recipes/new"
```

In `src/cookbook/route.gleam`, add this after `About -> "About - cookbook"`:

```gleam
    NewRecipe -> "New recipe - cookbook"
```

In `src/cookbook/route.gleam`, add this after `["about"] -> About`:

```gleam
    ["recipes", "new"] -> NewRecipe
```

The place is important here. The branch `["recipes", id]` also accepts `/recipes/new`, so the new branch must be above it.

<a id="pages-form-app"></a>
### The form in the app

The draft is in the model of the app. Thus, the text stays if the user opens a different page and comes back. In `src/cookbook/app.gleamfc`, replace `Model(page: Page, count: Int, recipes: Load(List(Recipe)))` with this:

```gleam
  Model(page: Page, count: Int, recipes: Load(List(Recipe)), draft: Draft)
```

In `src/cookbook/app.gleamfc`, add this after `RetryPressed`:

```gleam
  NameTyped(String)
  MinutesTyped(String)
  SavePressed
  RecipeSaved(Result(Recipe, Nil))
```

In `src/cookbook/app.gleamfc`, replace `Model(page:, count: 0, recipes: Loading),` with this:

```gleam
    Model(page:, count: 0, recipes: Loading, draft: draft.empty),
```

In `src/cookbook/app.gleamfc`, add this after `case msg {`:

```gleam
    NameTyped(name) -> #(
      Model(..model, draft: Draft(..model.draft, name:)),
      effect.none(),
    )
    MinutesTyped(minutes) -> #(
      Model(..model, draft: Draft(..model.draft, minutes:)),
      effect.none(),
    )
    SavePressed -> {
      let #(draft, send) = draft.send(model.draft, RecipeSaved)
      #(Model(..model, draft:), send)
    }
    RecipeSaved(Error(Nil)) -> #(
      Model(..model, draft: Draft(..model.draft, status: NotSaved)),
      effect.none(),
    )
    RecipeSaved(Ok(recipe)) -> {
      let open = case model.page {
        NewRecipe -> modem.push(route.href(Recipe(recipe.id)), None, None)
        // The user already opened a different page.
        _ -> effect.none()
      }
      #(
        Model(..model, recipes: Loading, draft: draft.empty),
        effect.batch([recipes.load(RecipesLoaded), open]),
      )
    }
```

After the server saved the recipe, the app loads the list again and opens the page of the new recipe.

In `src/cookbook/app.gleamfc`, add this after `<about.view />`:

```html
      {:is NewRecipe}
        <new_recipe.view
          form={model.draft}
          on_name={NameTyped}
          on_minutes={MinutesTyped}
          on_save={SavePressed}
        />
```

In `src/cookbook/app.gleamfc`, add this after `<.link to={Recipe(1)} current={model.page} text="First recipe" />`:

```html
    <.link to={NewRecipe} current={model.page} text="New recipe" />
```

In `src/cookbook/app.gleamfc`, replace `import cookbook/pages/about` with this:

```gleam
import cookbook/draft.{type Draft, Draft, NotSaved}
import cookbook/pages/about
import cookbook/pages/new_recipe
```

In `src/cookbook/app.gleamfc`, replace `import cookbook/route.{type Page, About, Home, NotFound, Recipe}` with this:

```gleam
import cookbook/route.{type Page, About, Home, NewRecipe, NotFound, Recipe}
```

Open "New recipe" and select "Save". The form shows two errors, and the focus is in the first field. Write a name and a time, and save the recipe. The app opens its page.

To see the last state, stop `server.mjs` with Ctrl+C and try to save a second recipe. The form shows the error, and your text is still there. Start the server again, and select "Save".

If the connection stops after the server saved the recipe, the app also shows this error. A second try then makes the recipe two times. If this is a problem for your data, send an ID with the form, and let the server ignore an ID that it knows.

<a id="pages-publish"></a>
## 7. Publish the app

The app is now complete. Before you publish it, you can write more tests for it. The guide [Test an app](testing.md) uses this cookbook as its example.

Press Ctrl+C to stop `dev`. The server from step 6 must continue. Then make the files for a web server:

```sh
gleam run -m gleamfc -- compile
gleam run -m lustre/dev build
```

The `dist` folder has only one page, `index.html`. If a user opens `/about` directly, the server looks for a file with that name and does not find it. Thus, the server must send `index.html` for each address that is not a file. `dev` does this already. The configuration depends on your server:

- nginx: write `try_files $uri /index.html;` in the `location /` block.
- GitHub Pages, and other servers that send `404.html` for an unknown address: make a copy of `index.html` with the name `404.html`. The status of the answer is then 404, but the page works.

The web server must also pass each request for `/api` to your server program, as `dev` does. With nginx, write `proxy_pass http://localhost:3000;` in a `location /api` block. GitHub Pages cannot do this, so use it only for an app that loads its data from files, as in step 5.

If the program does not run, the page shows the error with "Try again". This is also true if the web server sends `index.html` for the request, because rsvp accepts only JSON.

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
