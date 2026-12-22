# Issue tracker example

This app shows how the parts of gleamfc work together in a real page. It loads issues from a file, and it has a list, a form, a dialog, and a chart. All pages run in the browser (CSR, client-side rendering).

| Part | File |
| --- | --- |
| The state and the update function | `src/tracker/state.gleam` |
| The issues: types, JSON, search, and sort | `src/tracker/issue.gleam` |
| The page of an address | `src/tracker/route.gleam` |
| The frame and the choice of the page | `src/tracker/app.gleamfc` |
| The pages | `src/tracker/page/` |
| The parts that the pages share | `src/tracker/ui/` |

The logic is in ordinary `.gleam` files, and the components have only markup and small helpers. The app uses [modem](https://hexdocs.pm/modem) for the page links and [rsvp](https://hexdocs.pm/rsvp) to load the data. Changes stay in memory, so a reload shows the first data again.

## Run it

```sh
gleam run -m gleamfc -- compile
python3 -m http.server 8000
```

Then open <http://localhost:8000/>.

## Test it

- `gleam test` tests the update function and the HTML of the pages.
- `npm install`, then `node browser_test.mjs`, uses the app in Chromium. Start the server first.
