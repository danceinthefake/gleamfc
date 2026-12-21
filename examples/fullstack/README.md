# gleamfc full-stack example

This example renders one component file in three modes:

- CSR (client-side rendering): `http://localhost:3000/spa`. The browser renders all.
- SSR (server-side rendering): `http://localhost:3000/?start=5`. The server renders the page for each request, then the browser hydrates it.
- SSG (static site generation): `server/dist/`. A build step writes the pages once.

The packages:

- `shared` compiles for both targets. It has the model (`state.gleam`), the counter component (`counter.gleamfc`), a component with local state (`clicker.gleamfc`), and the HTML page (`document.gleamfc`).
- `client` compiles for JavaScript. It reads the model from the page and starts Lustre.
- `server` compiles for Erlang. It has the SSR server (`server.gleam`), the SSG build (`ssg.gleam`), and the page renderer (`page.gleam`).

[docs/rendering-modes.md](../../docs/rendering-modes.md) explains the design.

## Build and run

Run `mise install` in the repository root first. Then run these commands from this directory:

```sh
(cd shared && gleam run -m gleamfc -- build)   # compile the component files
(cd client && gleam build)                 # compile the client to JavaScript
(cd server && gleam run -m ssg)            # write the static pages to server/dist
(cd server && gleam run -- 3000)           # start the SSR server
```

Then open `http://localhost:3000/` and `http://localhost:3000/spa`. To see the SSG output, serve `server/dist/` with any static file server.

## Test

Build first. Then run `npm install` and `node e2e.mjs`. The test starts the servers, runs 27 checks in Chromium, and stops the servers.
