// Side effects that the Gleam standard library does not give on JavaScript.
// src/gleamfc_ffi.erl has the same functions for Erlang.
import { execFileSync, spawnSync } from "node:child_process";
import { Result$Ok, Result$Error } from "./gleam.mjs";

// Runs a program and waits for it. Returns Ok(output) if the exit code is 0.
export function run_command(executable, args) {
  try {
    const output = execFileSync(executable, args.toArray(), {
      encoding: "utf8",
      stdio: ["ignore", "pipe", "pipe"],
    });
    return Result$Ok(output);
  } catch (error) {
    const output = `${error.stdout ?? ""}${error.stderr ?? ""}`;
    return Result$Error(output || String(error.message ?? error));
  }
}

export function exit(code) {
  process.exit(code);
}

// Runs a program in a directory and waits for it. Returns the exit code and
// the output (stdout, then stderr), also when the exit code is not 0.
export function run_capture(executable, args, cwd) {
  const result = spawnSync(executable, args.toArray(), { cwd, encoding: "utf8" });
  if (result.error) return [127, String(result.error.message ?? result.error)];
  return [result.status ?? 1, `${result.stdout ?? ""}${result.stderr ?? ""}`];
}

// Waits for a number of milliseconds. Atomics.wait blocks the thread, so
// the Gleam code can call it in a plain loop.
export function sleep(milliseconds) {
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, milliseconds);
}
