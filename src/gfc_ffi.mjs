// Side effects that the Gleam standard library does not give on JavaScript.
// src/gfc_ffi.erl has the same functions for Erlang.
import { execFileSync } from "node:child_process";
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
