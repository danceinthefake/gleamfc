// Side effects that the Gleam standard library does not give on JavaScript.
// src/gleamfc_ffi.erl has the same functions for Erlang.
import { writeSync } from "node:fs";
import { execFileSync, spawn, spawnSync } from "node:child_process";
import { Result$Ok, Result$Error } from "./gleam.mjs";

// Runs a program and waits for it. Returns Ok(output) if the exit code is 0.
export function run_command(executable, args) {
  try {
    const output = execFileSync(executable, args.toArray(), {
      encoding: "utf8",
      maxBuffer: Infinity,
      stdio: ["ignore", "pipe", "pipe"],
    });
    return Result$Ok(output);
  } catch (error) {
    const output = `${error.stdout ?? ""}${error.stderr ?? ""}`;
    return Result$Error(output || String(error.message ?? error));
  }
}

export const print = (text) => write(1, text);
export const print_error = (text) => write(2, text);

// Writes all of the text before it returns. A pipe can be full, so wait for
// the program that reads it.
function write(output, text) {
  let bytes = Buffer.from(text);
  while (bytes.length > 0) {
    try {
      bytes = bytes.subarray(writeSync(output, bytes));
    } catch (error) {
      if (error.code === "EPIPE") process.exit(0);
      if (error.code !== "EAGAIN") throw error;
      sleep(5);
    }
  }
}

export function exit(code) {
  process.exit(code);
}

// Runs a program in a directory and waits for it. Returns the exit code and
// the output (stdout, then stderr), also when the exit code is not 0.
export function run_capture(executable, args, cwd) {
  // Node stops a program after 1 MB of output if there is no other limit.
  const options = { cwd, encoding: "utf8", maxBuffer: Infinity };
  const result = spawnSync(executable, args.toArray(), options);
  if (result.error) return [127, String(result.error.message ?? result.error)];
  return [result.status ?? 1, `${result.stdout ?? ""}${result.stderr ?? ""}`];
}

// Starts a program in a directory and does not wait for it. The program has
// its own process group. Its standard input closes when this process stops.
export function start_program(executable, args, cwd) {
  spawn(executable, args.toArray(), { cwd, detached: true, stdio: ["pipe", "ignore", "ignore"] });
}

export function how_to_stop() {
  return "Press Ctrl+C to stop.";
}

export function is_windows() {
  return process.platform === "win32";
}

// Waits for a number of milliseconds. Atomics.wait blocks the thread, so
// the Gleam code can call it in a plain loop.
export function sleep(milliseconds) {
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, milliseconds);
}

// LANGUAGE SERVER -------------------------------------------------------------

// Starts a language server program and connects it to the editor. Each
// function gets the program, the state, and one message, and it returns the
// new state. The process stops when the editor or the program stops.
export function run_server(executable, args, state, from_editor, from_program) {
  const program = spawn(executable, args.toArray(), {
    stdio: ["pipe", "pipe", "inherit"],
  });
  const stop = (code) => {
    program.kill();
    process.exit(code);
  };
  program.on("error", (error) => {
    console.error(`gleamfc: cannot start ${executable}: ${error.message}`);
    process.exit(1);
  });
  program.on("exit", (code) => process.exit(code ?? 1));
  program.stdin.on("error", () => {});
  // The messages of the editor wait in a queue, so that the server can skip a
  // text if a newer one is already there. Each step is its own task, because
  // new messages can come between two steps.
  const queue = [];
  let is_running = false;
  let is_stopped = false;
  const has_later = (test) => queue.some(test);
  const run = () => {
    if (is_running) return;
    is_running = true;
    setImmediate(() => {
      is_running = false;
      if (queue.length > 0) state = from_editor(program, state, queue.shift(), has_later);
      if (queue.length > 0) run();
      else if (is_stopped) stop(0);
    });
  };
  read_messages(process.stdin, (text) => {
    queue.push(text);
    run();
  });
  read_messages(program.stdout, (text) => (state = from_program(program, state, text)));
  process.stdin.on("end", () => {
    is_stopped = true;
    run();
  });
}

export function send_editor(text) {
  process.stdout.write(frame(text));
}

export function send_program(program, text) {
  program.stdin.write(frame(text));
}

function frame(text) {
  return `Content-Length: ${Buffer.byteLength(text)}\r\n\r\n${text}`;
}

// Calls `handle` with the text of each message in a stream.
function read_messages(stream, handle) {
  let data = Buffer.alloc(0);
  stream.on("data", (chunk) => {
    data = Buffer.concat([data, chunk]);
    for (;;) {
      const end = data.indexOf("\r\n\r\n");
      if (end < 0) return;
      const length = /content-length: *(\d+)/i.exec(data.toString("latin1", 0, end));
      const from = end + 4;
      const to = from + Number(length?.[1] ?? 0);
      if (data.length < to) return;
      const text = data.toString("utf8", from, to);
      data = data.subarray(to);
      if (text) handle(text);
    }
  });
}
