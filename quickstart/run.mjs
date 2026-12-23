// Follows the Quick start of the README in an empty folder. See README.md.
import { spawn, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { setTimeout as wait } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const target = process.argv.includes("--target=erlang") ? "erlang" : "javascript";
const port = target === "erlang" ? 1235 : 1234;
const url = `http://localhost:${port}/`;
const here = fileURLToPath(new URL(".", import.meta.url));
const folder = `${here}build/${target}`;
const project = `${folder}/my_app`;
const readme = readFileSync(`${here}../README.md`, "utf8");
const component = `${project}/src/my_app/app.gleamfc`;

let failures = 0;
function check(name, isOk, details = "") {
  console.log(`${isOk ? "ok  " : "FAIL"} ${name}${isOk ? "" : `\n${details}`}`);
  if (!isOk) failures += 1;
}

/** Runs a command of the README and gives its output. */
function run(command, cwd = project) {
  if (!readme.includes(command)) check(`the README has "${command}"`, false);
  const [program, ...args] = command.split(" ");
  const { status, stdout, stderr } = spawnSync(program, args, { cwd, encoding: "utf8" });
  return { status, output: stdout + stderr };
}

/** Starts `dev` in its own process group, as a terminal does. */
function startDev() {
  const command = "gleam run -m gleamfc -- dev";
  if (!readme.includes(command)) check(`the README has "${command}"`, false);
  const [program, ...args] = command.split(" ");
  const child = spawn(program, args, { cwd: project, detached: true });
  const dev = { child, output: "", exit: new Promise((done) => child.on("close", done)) };
  for (const stream of [child.stdout, child.stderr]) stream.on("data", (data) => (dev.output += data));
  return dev;
}

async function until(condition, seconds) {
  for (let i = 0; i < seconds * 10; i++) {
    if (await condition()) return true;
    await wait(100);
  }
  return false;
}

const isServed = () => fetch(url).then(() => true, () => false);
const files = () =>
  ["gleam.toml", "src/my_app.gleam", "src/my_app/app.gleamfc", "src/my_app/app.gleam", "assets/gleamfc.css"]
    .map((file) => readFileSync(`${project}/${file}`, "utf8"))
    .join("\n");

// A NEW PROJECT

if (await isServed()) throw new Error(`Stop the program that uses port ${port} first.`);
rmSync(folder, { recursive: true, force: true });
mkdirSync(folder, { recursive: true });
run("gleam new my_app", folder);
const toml = readFileSync(`${project}/gleam.toml`, "utf8");
writeFileSync(
  `${project}/gleam.toml`,
  toml
    .replace("[dependencies]\n", '[dependencies]\ngleamfc = { path = "../../../.." }\n')
    .replace(/^version = .*\n/m, target === "erlang" ? '$&target = "erlang"\n' : "$&"),
);
if (target === "erlang") writeFileSync(`${project}/gleam.toml`, `${readFileSync(`${project}/gleam.toml`, "utf8")}\n[tools.lustre.dev]\nport = ${port}\n`);

const first = run("gleam run -m gleamfc -- init");
check("init makes the project", first.status === 0 && existsSync(component), first.output.slice(-1500));
if (failures) process.exit(1);
const before = files();
const second = run("gleam run -m gleamfc -- init");
check("a second init changes nothing", second.status === 0 && files() === before && !/Writing|Kept/.test(second.output), second.output);

// DEV

let dev = startDev();
const browser = await chromium.launch();
try {
  check("the server starts", await until(isServed, 90), dev.output);
  const page = await browser.newPage();
  await page.goto(url);
  await page.getByRole("button", { name: "Count: 0" }).click();
  check("the first component works", await page.getByRole("button", { name: "Count: 1" }).isVisible());

  const source = readFileSync(component, "utf8");
  const missed = [];
  // The server compares files by their size and their time in seconds. Thus,
  // each change has a different size.
  for (let i = 0; i < 12; i++) {
    const title = `Change${"!".repeat(i)}`;
    await wait(200 + ((i * 137) % 500));
    writeFileSync(component, source.replace("Hello from gleamfc", title).replace("radius: 8px", `radius: ${i}px`));
    const isShown = await page
      .waitForFunction(
        ([i, title]) =>
          document.querySelector("h1")?.textContent === title &&
          getComputedStyle(document.querySelector("main button")).borderRadius === `${i}px`,
        [i, title],
        { timeout: 4000 },
      )
      .then(() => true, () => false);
    if (!isShown) missed.push(i);
  }
  check("the browser shows each of 12 fast changes", missed.length === 0, `Missed: ${missed}\n${dev.output}`);

  for (const [name, change, place] of [
    ["gleamfc", source.replace("</h1>", "</h2>"), /src\/my_app\/app\.gleamfc:\d+:\d+: error: Expected <\/h1>/],
    ["Gleam", source.replace("<h1>", "<h1 title={1}>"), /Type mismatch[^]*src\/my_app\/app\.gleamfc:\d+:\d+/],
  ]) {
    const start = dev.output.length;
    writeFileSync(component, change);
    const isShown = await page.getByText("app.gleamfc:").waitFor({ timeout: 6000 }).then(() => true, () => false);
    check(`the browser shows the place of an error of ${name}`, isShown, dev.output.slice(start));
    check(`the terminal shows the place of an error of ${name}`, await until(() => place.test(dev.output.slice(start)), 3), dev.output.slice(start));
    writeFileSync(component, source);
    await page.getByText("app.gleamfc:").waitFor({ state: "detached", timeout: 6000 }).catch(() => {});
    check("the page works after the correction", await page.getByRole("heading", { name: "Hello from gleamfc" }).isVisible());
  }
} finally {
  await browser.close();
  process.kill(-dev.child.pid, "SIGKILL");
}
check("the server stops with dev", await until(async () => !(await isServed()), 10));

const other = createServer().listen(port);
dev = startDev();
const code = await Promise.race([dev.exit, wait(30_000)]);
check("a used port has a short message", code === 1 && /port of the server is in use/.test(dev.output) && !/shutdown/.test(dev.output), dev.output);
if (code === undefined) process.kill(-dev.child.pid, "SIGKILL");
other.close();

// RELEASE

run("gleam run -m gleamfc -- compile");
const release = run("gleam run -m lustre/dev build");
const names = existsSync(`${project}/dist`) ? readdirSync(`${project}/dist`) : [];
check("the release has the page, the app, and the styles", ["index.html", "my_app.js", "gleamfc.css"].every((name) => names.includes(name)), `${names}\n${release.output}`);

console.log(failures ? `${failures} checks failed.` : `The quick start works with the ${target} target.`);
process.exit(failures ? 1 : 0);
