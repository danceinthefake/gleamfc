# Habit tracker example

This app shows your daily habits, one button for each day, and the number of days in a row. The browser keeps the data, so the habits are still there after a reload. All code runs in the browser (CSR, client-side rendering).

| Part | File |
| --- | --- |
| One habit: the days in a row, the order, and the JSON | `src/habits/habit.gleam` |
| The state and the update function | `src/habits/state.gleam` |
| The date, the storage, and the keyboard | `src/habits/browser.gleam`, `src/habits/browser_ffi.mjs` |
| The page | `src/habits/app.gleamfc` |
| The parts of the page | `src/habits/ui/` |

The logic is in ordinary `.gleam` files. Gleam has no functions for the browser storage and the keyboard shortcuts, so a small JavaScript file has them.

You can change the order of the habits with the mouse or with the arrow buttons. The arrow buttons also work with a keyboard and on a touch screen. Each habit has a key in the `{#each}` block, so its input keeps the focus after a move.

## Run it

```sh
gleam run -m gleamfc -- compile
python3 -m http.server 8000
```

Then open <http://localhost:8000/>. The page has a list of the keyboard shortcuts.

## Test it

- `gleam test` tests the count of days, the storage format, and the update function.
- `npm install`, then `node browser_test.mjs`, uses the app in Chromium. Start the server first.
