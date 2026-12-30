# The first hour of a new user

The examples all start from a project that works. This program starts from an empty folder, as a new user does. It runs the commands of the [Quick start](../README.md#readme-start), and it looks at the app in Chromium.

It makes sure that:

- `init` makes a project that runs, its first test passes, and a second `init` changes nothing.
- `dev` shows each of many fast changes in the browser, with the new code and the new styles. For a part of the changes, the computer is busy.
- An error shows its place in the `.gleamfc` file, in the browser and in the terminal.
- A used port gives a short message.
- The server stops when `dev` stops, also if `dev` stops suddenly.
- The release build has the app and the styles.

The second program, `tutorial.mjs`, follows the [tutorial](../docs/tutorial.md) in the same way. It takes the code from the document, does the changes of each step, and makes sure that the page and the messages are as the text says. If you change the tutorial, keep the first words of each instruction, for example "Replace the markup of", because the program reads them.

The third program, `pages.mjs`, follows the [tutorial for apps with pages](../docs/pages.md). It also makes the tests of the guide [Test an app](../docs/testing.md) and runs them. It starts the small server of the tutorial on port 3000, and it opens an address directly on two kinds of web server.

## Run it

The program needs the internet, because Gleam and Lustre Dev Tools download packages. It uses the ports 1234 and 1235. Run `mise install` in the repository root and `npm install` in this directory first. Then run:

```sh
node run.mjs
node run.mjs --target=erlang
node tutorial.mjs
node pages.mjs
```

Hex, the package server, permits 100 requests in a minute, and each program needs almost all of them. Thus, wait one minute between two programs.

The second command uses a project for the Erlang target, where gleamfc also runs on Erlang.
