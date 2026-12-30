# Test an app

After a change, you can click through each page of your app to see if it still works. But this takes time, and it is easy to forget a page. With `gleam test`, the computer does this in less than a second, with no browser.

The examples are for the cookbook from the [tutorial for apps with pages](pages.md). You can use the same functions in each app with gleamfc, because a component is an ordinary function that returns a Lustre `Element`.

<a id="testing-kinds"></a>
## What to test

| Part | Test |
| --- | --- |
| A function with no markup, for example the check of a field | Call the function, and compare the result. |
| One component | Call its `view`, and look for a text or an element. |
| The app, from the event to the new page | Start a *simulation*. It sends events to `update` and calls `view` again, but it opens no browser. |
| An effect, the focus, the CSS, and the address | Use a real browser, for example with [Playwright](https://playwright.dev). |

Most mistakes are in the first three parts. The modules `lustre/dev/query` and `lustre/dev/simulate` are for them. They are in Lustre, so you add no package.

<a id="testing-functions"></a>
## Test a function

`gleam test` runs each public function in `test` with a name that ends in `_test`. The tests can be in folders, as the modules in `src`.

Make the file `test/cookbook/draft_test.gleam`:

```gleam
import cookbook/draft.{Draft, Sending}
import lustre/effect

pub fn wrong_text_test() {
  let wrong = Draft(..draft.empty, name: " ", minutes: "-5")
  assert draft.check_name(wrong) == Error("Write a name.")
  assert draft.check_minutes(wrong)
    == Error("Write a whole number, for example 30.")
}

pub fn second_click_test() {
  let correct = Draft(..draft.empty, name: "Rice", minutes: "25")
  let #(first, _) = draft.send(correct, fn(answer) { answer })
  assert first.status == Sending
  let #(_, request) = draft.send(first, fn(answer) { answer })
  assert request == effect.none()
}
```

A test cannot look into an effect. But it can compare the effect with `effect.none()`, so it knows that the second click sends nothing.

<a id="testing-component"></a>
## Test a component

The attributes of the tag are the arguments of `view`. Make the file `test/cookbook/recipe_test.gleam`:

```gleam
import cookbook/pages/recipe
import cookbook/recipes.{Failed, Loaded}
import lustre/dev/query

pub fn unknown_recipe_test() {
  let page = recipe.view(id: 9, recipes: Loaded([]), on_retry: Nil)
  assert query.has(in: page, matching: query.text("Recipe not found"))
}

pub fn failed_test() {
  let page = recipe.view(id: 1, recipes: Failed, on_retry: Nil)
  assert query.has(in: page, matching: query.tag("button"))
}
```

- The test does not press the button, so each value is correct for `on_retry`.
- `query.text` finds an element with exactly this text. `query.id`, `query.class`, and `query.attribute` find an element in other ways. For `query.class`, use the name from your component. The class that gleamfc adds does not matter.

Do not compare the full HTML of a page. Such a test fails after each small change of the markup, also if the page is correct.

<a id="testing-app"></a>
## Test the app

A simulation has the model and the page. Each event gives a new simulation, so you can write a test as a list of steps. `init` already made a small test of this type. Replace the content of `test/cookbook/app_test.gleam` with this:

```gleam
import cookbook/app.{type Model, type Msg}
import cookbook/recipes.{Loaded, Recipe}
import cookbook/route
import lustre
import lustre/dev/query
import lustre/dev/simulate.{type Simulation}

fn start() -> Simulation(Model, Msg) {
  lustre.application(app.init, app.update, app.view) |> simulate.start(Nil)
}

fn see(page: Simulation(Model, Msg), text: String) -> Simulation(Model, Msg) {
  let is_visible =
    query.has(in: simulate.view(page), matching: query.text(text))
  assert is_visible as { "The page does not show: " <> text }
  page
}

pub fn recipe_test() {
  start()
  |> simulate.message(app.PageOpened(route.Recipe(1)))
  |> see("Loading the recipe...")
  |> simulate.message(app.RecipesLoaded(Loaded([Recipe(1, "Soup", 30)])))
  |> see("Soup")
  |> see("Time: 30 minutes")
}

pub fn form_test() {
  let form = query.element(matching: query.tag("form"))
  let name = query.element(matching: query.id("name"))
  let minutes = query.element(matching: query.id("minutes"))
  let page =
    start()
    |> simulate.message(app.PageOpened(route.NewRecipe))
    |> simulate.submit(on: form, fields: [])
    |> see("Write a name.")
    |> simulate.input(on: name, value: "Rice")
    |> simulate.input(on: minutes, value: "25")
    |> simulate.submit(on: form, fields: [])
    |> see("Saving...")
    |> simulate.message(app.RecipeSaved(Error(Nil)))
    |> see("The server did not save the recipe. Try again.")
  assert simulate.model(page).draft.name == "Rice"
}
```

The function `see` makes a failed test easy to read:

```text
 test: cookbook/app_test.recipe_test
 code: assert is_visible
 info: The page does not show: Soup
```

A simulation is not a browser. Remember these differences:

- It runs no effects, so no request goes to a server. Send the message of the answer with `simulate.message`.
- A click on a link opens no page. Send `PageOpened` instead.
- An event goes only to the element that you name, not to its parents. For a click on the "Save" button, use `simulate.submit` with the form.
- If there is no element for an event, the simulation continues with no error. If a test fails and you do not know why, write `echo simulate.history(page)`. The list then has a `Problem` with the reason.

<a id="testing-state"></a>
## Test a component with local state

An app shows only the tag of a component with [local state](spec.md#spec-stateful). To test what is in it, start a simulation of the component itself. This example is from the [focus timer](../examples/timer):

```gleam
pub fn the_clock_runs_test() {
  let page =
    simulate.start(clock.component(), Nil)
    |> simulate.message(clock.MinutesChanged(25))
    |> simulate.message(clock.Started(now: 0))
    |> simulate.message(clock.Ticked(end: 1_500_000, now: 60_000))
  assert query.has(in: simulate.view(page), matching: query.text("24:00"))
}
```

The messages have the time in them, so the test does not wait for one minute.

<a id="testing-run"></a>
## Run the tests

`gleam test` does not know the `.gleamfc` files. It uses the modules that gleamfc made from them. While `dev` runs, these modules are always current. If `dev` does not run, make them first. If not, you test the old page:

```sh
gleam run -m gleamfc -- compile
gleam test
```

`gleam new` makes a workflow for GitHub that runs `gleam test` after each push. In `.github/workflows/test.yml`, add this step before `gleam test`:

```yaml
      - run: gleam run -m gleamfc -- check
```

If you forgot to commit a new module, `check` fails and names the component file. The workflow must also find gleamfc at the path in your `gleam.toml`.
