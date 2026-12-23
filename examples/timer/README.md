# Focus timer example

This app counts the time of a task and of the breaks between tasks. It shows how a component with local state works together with an app. All code runs in the browser (CSR, client-side rendering).

| Part | File |
| --- | --- |
| The state of the app: the kind of session, the lengths, and the list | `src/timer/state.gleam` |
| The clock, with its own state | `src/timer/clock.gleamfc` |
| The time, the sound, and the tab title | `src/timer/browser.gleam`, `src/timer/browser_ffi.mjs` |
| The page | `src/timer/app.gleamfc` |
| The parts of the page | `src/timer/ui/` |

The clock changes four times each second. The app does not need these changes, so the clock keeps them in its own state. It gets the length in an attribute, and it sends one event when it is done:

```html
{#key model.round}
  <clock.element label="Focus" minutes="25" on:finished={ClockFinished} />
{/key}
```

The `{#key}` block starts a new clock each time the round changes. The page then removes the old clock, and `component.on_disconnect` in `clock.gleamfc` stops it.

## Run it

```sh
gleam run -m gleamfc -- compile
python3 -m http.server 8000
```

Then open <http://localhost:8000/>.

## Test it

- `gleam test` tests the update function and the text of the clock.
- `npm install`, then `node browser_test.mjs`, uses the app in Chromium. The test controls the clock of the browser, so it does not wait. Start the server first.
