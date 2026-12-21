# gleamfc counter example

This example is a small Lustre app. Its two views come from component files:

- `src/components/button.gleamfc`: a stateless button with a scoped style. It has an empty script that sets only `args`.
- `src/components/counter.gleamfc`: a counter with history and a note. It uses `{#if}`, `{#each}`, `{#case}`, an input, and the button component.

`src/app.gleam` is ordinary Gleam. It starts the Lustre app.

## Run the example

1. Compile the component files:

   ```sh
   gleam run -m gleamfc -- build
   ```

2. Build the app:

   ```sh
   gleam build
   ```

3. Serve this directory:

   ```sh
   python3 -m http.server 8000
   ```

4. Open <http://localhost:8000/>.

## Test the example

- `gleam test` renders the views to HTML and compares the result.
- `gleam run -m gleamfc -- check` makes sure that the generated modules are current.
- `npm install`, then `node browser_test.mjs`, opens the page in Chromium and clicks the buttons. Start the server first.
