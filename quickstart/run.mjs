// Follows the Quick start of the README in an empty folder. See README.md.
import { spawn } from "node:child_process";
import { existsSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { cpus } from "node:os";
import { setTimeout as wait } from "node:timers/promises";
import { chromium } from "playwright";
import { check, failures, follow, until } from "./tools.mjs";

const target = process.argv.includes("--target=erlang") ? "erlang" : "javascript";
const port = target === "erlang" ? 1235 : 1234;
const { project, url, isServed, run, makeProject, startDev, isFormatted } = follow({ document: "README.md", name: "my_app", target, port });
const component = `${project}/src/my_app/app.gleamfc`;

const files = () =>
  ["gleam.toml", "src/my_app.gleam", "src/my_app/app.gleamfc", "src/my_app/app.gleam", "test/my_app/app_test.gleam", "assets/gleamfc.css"]
    .map((file) => readFileSync(`${project}/${file}`, "utf8"))
    .join("\n");

// A NEW PROJECT

await makeProject();
const first = run("gleam run -m gleamfc -- init");
check("init makes the project", first.status === 0 && existsSync(component), first.output.slice(-1500));
if (failures.length) process.exit(1);
check("the new files have the format of Gleam", isFormatted());
const before = files();
const second = run("gleam run -m gleamfc -- init");
check("a second init changes nothing", second.status === 0 && files() === before && !/Writing|Kept/.test(second.output), second.output);

/** The test of `init` finds a wrong page, and a changed component gives it no type error. */
const original = readFileSync(component, "utf8");
const plain = ({ output }) => output.replace(/\x1b\[[0-9;]*m/g, "");
const passing = run("gleam test");
check("the first test passes", passing.status === 0 && plain(passing).includes("2 passed, no failures"), passing.output);
writeFileSync(component, original.replace("count + 1", "count + 2").replace("  ResetPressed\n", "").replace(/ *ResetPressed -> 0\n/, "").replace(/  \{#if[^]*?\{\/if\}\n/, ""));
run("gleam run -m gleamfc -- compile");
const failing = run("gleam test");
check("the first test finds a mistake", failing.status === 1 && plain(failing).includes("The page does not show: Count: 1"), failing.output);
writeFileSync(component, original);

// DEV

let dev = startDev();
const browser = await chromium.launch();
try {
  const isStarted = await Promise.race([until(isServed, 90), dev.exit.then(() => false)]);
  check("the server starts", isStarted, dev.output.slice(-1500));
  if (!isStarted) {
    dev.stop();
    process.exit(1);
  }
  const page = await browser.newPage();
  await page.goto(url);
  await page.getByRole("button", { name: "Count: 0" }).click();
  check("the first component works", await page.getByRole("button", { name: "Count: 1" }).waitFor({ timeout: 5000 }).then(() => true, () => false));

  const source = readFileSync(component, "utf8");
  const missed = [];
  // The server compares files by their size and their time in seconds. Thus,
  // the text and the styles of each change have a different size. Some
  // changes come during the build of the change before. On a busy computer,
  // the server can see the files of one build in a different order.
  const load = [];
  for (let i = 0; i < 20; i++) {
    if (i === 8) {
      for (let n = 1; n < cpus().length; n++) load.push(spawn(process.execPath, ["-e", "setTimeout(() => process.exit(), 60000); (function run() { for (let i = 0; i < 1e8; i++); setImmediate(run); })()"]));
    }
    const title = `Change${"!".repeat(i)}`;
    await wait(50 + ((i * 137) % 400));
    writeFileSync(component, source.replace("Hello from gleamfc", title).replace("radius: 8px", `radius: ${i}px; --size: ${"a".repeat(i + 1)}`));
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
  load.forEach((busy) => busy.kill());
  check("the browser shows each of 20 fast changes", missed.length === 0, `Missed: ${missed}\n${dev.output}`);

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
    check("the page works after the correction", await page.getByRole("heading", { name: "Hello from gleamfc" }).waitFor({ timeout: 6000 }).then(() => true, () => false));
  }
} finally {
  await browser.close();
  dev.stop();
}
check("the server stops with dev", await until(async () => !(await isServed()), 10));

const other = createServer().listen(port);
dev = startDev();
const code = await Promise.race([dev.exit, wait(30_000)]);
check("a used port has a short message", code === 1 && /port of the server is in use/.test(dev.output) && !/shutdown/.test(dev.output), dev.output);
if (code === undefined) dev.stop();
other.close();

// ERRORS IN TWO FILES

const main = `${project}/src/my_app.gleam`;
const correct = [component, main].map((path) => [path, readFileSync(path, "utf8")]);
const [[, app], [, start]] = correct;
writeFileSync(main, `${start}\npub fn wrong() -> Int {\n  "a"\n}\n`);
writeFileSync(component, app.replace("</h1>", "</h2>").replace("<main", "<main className=\"a\""));
const both = run("gleam run -m gleamfc -- compile");
check("compile shows the errors of gleamfc and of Gleam", both.status === 1 && /Use class, not className/.test(both.output) && /Expected <\/h1>/.test(both.output) && /my_app\.gleam:\d+:\d+[^]*Expected type/.test(both.output), both.output);
// The main module can have a wrong message now, so compile does not show it.
writeFileSync(component, app.replace("</h1>", "</h2>").replace("pub fn update(", "pub fn wrong() { 1 }\n\npub fn update("));
const one = run("gleam run -m gleamfc -- compile");
check("compile tells which messages it does not show", one.status === 1 && /use a component that has an error[^]*src\/my_app\.gleam/.test(one.output) && !/Expected type/.test(one.output), one.output);
for (const [path, text] of correct) writeFileSync(path, text);

// RELEASE

run("gleam run -m gleamfc -- compile");
const release = run("gleam run -m lustre/dev build");
const names = existsSync(`${project}/dist`) ? readdirSync(`${project}/dist`) : [];
check("the release has the page, the app, and the styles", ["index.html", "my_app.js", "gleamfc.css"].every((name) => names.includes(name)), `${names}\n${release.output}`);

console.log(failures.length ? `${failures.length} checks failed.` : `The quick start works with the ${target} target.`);
process.exit(failures.length ? 1 : 0);
