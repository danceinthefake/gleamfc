// The parts that the two programs share.
import { spawn, spawnSync } from "node:child_process";
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import { setTimeout as wait } from "node:timers/promises";
import { fileURLToPath } from "node:url";

const here = fileURLToPath(new URL(".", import.meta.url));

/** The failures of all checks. */
export const failures = [];

export function check(name, isOk, details = "") {
  console.log(`${isOk ? "ok  " : "FAIL"} ${name}${isOk ? "" : `\n${details}`}`);
  if (!isOk) failures.push(name);
}

export async function until(condition, seconds) {
  for (let i = 0; i < seconds * 10; i++) {
    if (await condition()) return true;
    await wait(100);
  }
  return false;
}

/** The commands of one document, for one project. */
export function follow({ document, name, target, port }) {
  const text = readFileSync(`${here}../${document}`, "utf8");
  const folder = `${here}build/${name}-${target}`;
  const project = `${folder}/${name}`;
  const url = `http://localhost:${port}/`;
  const isServed = () => fetch(url).then(() => true, () => false);

  /** A user can only run what the document has. */
  function words(command) {
    if (!text.includes(command)) check(`${document} has "${command}"`, false);
    return command.split(" ");
  }

  function run(command, cwd = project) {
    const [program, ...args] = words(command);
    const { status, stdout, stderr } = spawnSync(program, args, { cwd, encoding: "utf8" });
    return { status, output: stdout + stderr };
  }

  /** Makes the project with `gleam new`. In place of `gleam add gleamfc`, it adds this repository, to test the newest code. */
  async function makeProject() {
    if (await isServed()) throw new Error(`Stop the program that uses port ${port} first.`);
    rmSync(folder, { recursive: true, force: true });
    mkdirSync(folder, { recursive: true });
    run(`gleam new ${name}`, folder);
    words("gleam add gleamfc");
    const path = `${project}/gleam.toml`;
    const toml = readFileSync(path, "utf8").replace("[dependencies]\n", '[dependencies]\ngleamfc = { path = "../../../.." }\n');
    const isErlang = target === "erlang";
    writeFileSync(
      path,
      isErlang ? `${toml.replace(/^version = .*\n/m, '$&target = "erlang"\n')}\n[tools.lustre.dev]\nport = ${port}\n` : toml,
    );
  }

  /** The workflow of `gleam new` has this check, so the files of `init` must pass it. */
  function isFormatted() {
    const { status, stdout, stderr } = spawnSync("gleam", ["format", "--check", "src", "test"], { cwd: project, encoding: "utf8" });
    if (status !== 0) console.log(stdout + stderr);
    return status === 0;
  }

  /** Starts `dev` in its own process group, as a terminal does. */
  function startDev() {
    const [program, ...args] = words("gleam run -m gleamfc -- dev");
    const child = spawn(program, args, { cwd: project, detached: true });
    function stop() {
      // The process is already gone if dev stopped with an error.
      if (child.exitCode === null) process.kill(-child.pid, "SIGKILL");
    }
    const dev = { output: "", exit: new Promise((done) => child.on("close", done)), stop };
    for (const stream of [child.stdout, child.stderr]) stream.on("data", (data) => (dev.output += data));
    return dev;
  }

  return { text, project, url, isServed, run, makeProject, startDev, isFormatted };
}

/** The steps of a document, and a function that does what a step tells the reader to do. */
export function instructions({ text, prefix, project }) {
  /** The text after each anchor. */
  const steps = Object.fromEntries(
    text
      .split(`<a id="${prefix}-`)
      .slice(1)
      .map((step) => [step.slice(0, step.indexOf('"')), step]),
  );
  const read = (path) => readFileSync(`${project}/${path}`, "utf8");
  function write(path, content) {
    mkdirSync(dirname(`${project}/${path}`), { recursive: true });
    writeFileSync(`${project}/${path}`, content);
  }

  /** Changes one part of a component file. */
  function changePart(path, part, code) {
    const source = read(path);
    const [script] = source.match(/<script[^]*<\/script>/);
    const [style] = source.match(/<style>[^]*<\/style>/);
    const markup = source.slice(source.indexOf(script) + script.length, source.indexOf(style)).trim();
    const parts = { script, markup, style };
    if (part) parts[part] = code;
    else parts.script = script.replace(">\n", `>\n${code}\n`);
    write(path, `${parts.script}\n\n${parts.markup}\n\n${parts.style}\n`);
  }

  /** Changes the one line with this code, or adds code after it. */
  function changeLine(path, action, line, code) {
    const lines = read(path).split("\n");
    const places = lines.flatMap((text, index) => (text.trim() === line ? [index] : []));
    if (places.length !== 1) return check(`${path} has one line "${line}"`, false);
    lines.splice(places[0], 1, ...(action === "add" ? [lines[places[0]]] : []), code);
    write(path, lines.join("\n"));
  }

  /** Does the changes of a step, from the number `from`, and gives their number. */
  function change(step, from = 0, to = Infinity) {
    const instruction = /(?:(?<action>Replace the (?<part>script|markup|style) of|Replace the content of|Make the file|Add this import at the start of the script of) `(?<path>.+?)`|In `(?<file>[^`]+)`, (?<edit>add|replace) (?:this after )?`(?<line>[^`]+)`(?: with this)?).*:\n\n```\w+\n(?<code>[^]*?)\n```$/gm;
    const all = [...steps[step].matchAll(instruction)].slice(from, to);
    for (const { groups } of all) {
      const { action, part, path, file, edit, line, code } = groups;
      if (file) changeLine(file, edit, line, code);
      else if (["Make the file", "Replace the content of"].includes(action)) write(path, `${code}\n`);
      else changePart(path, part, code);
    }
    return all.length;
  }

  return { steps, change };
}
