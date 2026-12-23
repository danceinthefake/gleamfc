# The first hour of a new user

The examples all start from a project that works. This program starts from an empty folder, as a new user does. It runs the commands of the [Quick start](../README.md#readme-start), and it looks at the app in Chromium.

It makes sure that:

- `init` makes a project that runs, and a second `init` changes nothing.
- `dev` shows each of many fast changes in the browser, with the new code and the new styles.
- An error shows its place in the `.gleamfc` file, in the browser and in the terminal.
- A used port gives a short message.
- The server stops when `dev` stops, also if `dev` stops suddenly.
- The release build has the app and the styles.

## Run it

The program needs the internet, because Gleam and Lustre Dev Tools download packages. It uses the ports 1234 and 1235. Run `mise install` in the repository root and `npm install` in this directory first. Then run:

```sh
node run.mjs
node run.mjs --target=erlang
```

The second command uses a project for the Erlang target, where gleamfc also runs on Erlang.
