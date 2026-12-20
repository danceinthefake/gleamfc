// Side effects that the Gleam standard library does not give on JavaScript.
import { execFileSync } from "node:child_process";
import { Result$Ok, Result$Error } from "./gleam.mjs";

// Formats Gleam source with `gleam format --stdin`.
export function format(source) {
  try {
    const output = execFileSync("gleam", ["format", "--stdin"], {
      input: source,
      encoding: "utf8",
      stdio: ["pipe", "pipe", "pipe"],
    });
    return Result$Ok(output);
  } catch (error) {
    return Result$Error(String(error.stderr ?? error.message ?? error));
  }
}

export function exit(code) {
  process.exit(code);
}
