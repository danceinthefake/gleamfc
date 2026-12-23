// The parts that the two programs share.
import { spawn, spawnSync } from "node:child_process";
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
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

  /** Makes the project with `gleam new` and adds gleamfc. */
  async function makeProject() {
    if (await isServed()) throw new Error(`Stop the program that uses port ${port} first.`);
    rmSync(folder, { recursive: true, force: true });
    mkdirSync(folder, { recursive: true });
    run(`gleam new ${name}`, folder);
    const path = `${project}/gleam.toml`;
    const toml = readFileSync(path, "utf8").replace("[dependencies]\n", '[dependencies]\ngleamfc = { path = "../../../.." }\n');
    const isErlang = target === "erlang";
    writeFileSync(
      path,
      isErlang ? `${toml.replace(/^version = .*\n/m, '$&target = "erlang"\n')}\n[tools.lustre.dev]\nport = ${port}\n` : toml,
    );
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

  return { text, project, url, isServed, run, makeProject, startDev };
}
