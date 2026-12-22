# Chat example

This app shows a chat for more than one person. The state of each visitor is on the server, and the browser gets only the changes (a Lustre server component). The app is one Erlang package. It has no compiled JavaScript.

| Part | File |
| --- | --- |
| The web server and its routes | `src/chat.gleam` |
| The WebSocket between a browser and its component | `src/chat/socket.gleam` |
| The room: the messages and the people | `src/chat/room.gleam` |
| The state of one visitor and the update function | `src/chat/session.gleam` |
| The markup: the page, the chat window, and one message | `src/chat/ui/` |

The room is one process. It sends its new state to each visitor after each change. When a browser closes, its component stops, and the room removes the person. The messages stay in memory, so they are gone when the server stops.

A text input here has no `value`. The state is on the server, so a `value` from it is late and removes letters. The browser owns the text until the person sends it.

## Run it

Run `mise install` in the repository root first. Then run these commands from this directory:

```sh
gleam run -m gleamfc -- compile
gleam run -- 3000
```

Then open `http://localhost:3000/` in two windows.

The first command needs Node.js. If you do not have it, use `gleam run --target erlang -m gleamfc -- compile`.

## Test it

- `gleam test` tests the room, the update function, and the HTML.
- `npm install`, then `node e2e.mjs`, uses the chat in two Chromium windows. The test starts and stops the server.
