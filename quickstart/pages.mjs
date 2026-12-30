// Follows docs/pages.md and docs/testing.md step by step. See README.md.
import { spawn } from "node:child_process";
import { copyFileSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { chromium } from "playwright";
import { check, failures, follow, instructions, until } from "./tools.mjs";

const cookbook = { name: "cookbook", target: "javascript", port: 1234 };
const { text, project, url, isServed, run, makeProject, startDev, isFormatted } = follow({ document: "docs/pages.md", ...cookbook });
const { steps, change } = instructions({ text, prefix: "pages", project });
const read = (path) => readFileSync(`${project}/${path}`, "utf8");

await makeProject();
const init = run("gleam run -m gleamfc -- init --router");
check("1. init makes the project", init.status === 0, init.output.slice(-1500));
if (failures.length) process.exit(1);
check("1. the new files have the format of Gleam", isFormatted());
const files = [...steps.files.matchAll(/^\| `(.+?)`/gm)].map(([, path]) => path);
check("2. the project has the files of the text", files.length === 6 && files.every((path) => existsSync(`${project}/${path}`)));
const before = files.map(read).join();
const second = run("gleam run -m gleamfc -- init --router");
check("1. a second init changes nothing", second.status === 0 && files.map(read).join() === before && !/Writing|Kept/.test(second.output), second.output);

const firstTest = run("gleam test");
check("2. the first test passes", firstTest.status === 0 && firstTest.output.includes("2 passed, no failures"), firstTest.output);

const dev = startDev();
const browser = await chromium.launch();
const page = await browser.newPage();
const problems = [];
page.on("pageerror", (error) => problems.push(error.message));

const isVisible = (locator) => locator.waitFor({ timeout: 6000 }).then(() => true, () => false);
const heading = (name) => isVisible(page.getByRole("heading", { name, exact: true }));
const link = (name) => page.getByRole("link", { name, exact: true });
const path = () => new URL(page.url()).pathname;
const title = (text) => page.waitForFunction((text) => document.title === text, text, { timeout: 3000 }).then(() => true, () => false);
const focused = () => page.evaluate(() => document.activeElement.getAttribute("aria-label") ?? document.activeElement.textContent.trim());
const current = () => page.locator("nav [aria-current=page]").allTextContents().then((names) => names.join());

/** Hex permits 100 requests in a minute, and `init` needs most of them. */
async function addPackage(name) {
  const add = () => run(`gleam add ${name}`);
  let added = add();
  for (let i = 0; i < 2 && added.output.includes("rate limit"); i++) {
    await page.waitForTimeout(61_000);
    added = add();
  }
  return added;
}

/** Starts the server of the text. */
async function startServer() {
  const server = spawn("node", ["server.mjs"], { cwd: project, stdio: "inherit" });
  // If this program stops with an error, the server must stop too.
  process.once("exit", () => server.kill());
  const isReady = await until(() => fetch("http://localhost:3000").then(() => true, () => false), 10);
  const exit = new Promise((done) => server.on("exit", done));
  return { isReady, stop: () => (server.kill(), exit) };
}

try {
  const isStarted = await Promise.race([until(isServed, 90), dev.exit.then(() => false)]);
  check("1. the server starts", isStarted, dev.output.slice(-1500));
  if (!isStarted) {
    dev.stop();
    process.exit(1);
  }
  await page.goto(url);
  check("1. the app starts at the home page", (await heading("Hello from gleamfc")) && (await current()) === "Home");
  if (process.env.SHOT) await page.screenshot({ path: `${process.env.SHOT}-home.png` });
  check("1. the tab has the title of the home page", await title("cookbook"));
  // A new load of the page removes this value.
  await page.evaluate(() => (window.isSame = true));
  await page.getByRole("button", { name: "Count: 0" }).click();
  // In a low window, the page is longer than the window.
  await page.setViewportSize({ width: 1000, height: 200 });
  await link("About").click();
  check("1. a link opens a page", (await heading("About")) && path() === "/about" && (await current()) === "About");
  check("2. the title changes with the page", await title("About - cookbook"));
  check("2. the focus is on the new page", (await focused()) === "About - cookbook");
  check("2. the focus does not hide the menu", await page.evaluate(() => scrollY === 0 && document.documentElement.scrollHeight > innerHeight));
  await page.setViewportSize({ width: 1000, height: 600 });
  const inComponent = await page.evaluate(async () => {
    const { focus } = await import("/gleamfc/gleamfc_runtime_ffi.mjs");
    const host = document.body.appendChild(document.createElement("div"));
    const root = host.attachShadow({ mode: "open" });
    root.innerHTML = '<h1 id="page">Component</h1><button>Next</button>';
    focus(root, "page");
    const first = root.activeElement?.textContent;
    root.querySelector("button").focus();
    const isClean = !root.querySelector("h1").hasAttribute("tabindex");
    host.remove();
    return first === "Component" && isClean;
  });
  check("2. the focus finds an element in a component with local state", inComponent);
  await page.goBack();
  check("2. the title is correct after the Back button", await title("cookbook"));
  check("2. the Back button works, and the number stays", (await isVisible(page.getByRole("button", { name: "Count: 1" }))) && path() === "/");
  check("2. the browser loads the page only once", await page.evaluate(() => window.isSame === true));
  await page.goto(`${url}about`);
  check("2. an address opens its page directly", (await heading("About")) && (await title("About - cookbook")));
  await page.goto(`${url}wrong`);
  check("1. a wrong address has a page", (await heading("Page not found")) && (await current()) === "");
  await link("Go to the home page").click();
  check("1. the page has a link to the home page", (await heading("Hello from gleamfc")) && path() === "/");

  const start = dev.output.length;
  const output = () => dev.output.slice(start).replace(/\x1b\[[0-9;]*m/g, "");
  check("3. the first change is the type", change("add", 0, 1) === 1);
  check("3. the terminal shows the two functions", await until(() => /src\/cookbook\/route\.gleam:[^]*Recipe\(id:\)[^]*src\/cookbook\/route\.gleam:[^]*Recipe\(id:\)/.test(output()), 8), output());
  check("3. four changes complete the addresses and the title", change("add", 1, 5) === 4);
  const [, message] = steps.add.match(/```text\n([^]*?)\n```/);
  check("3. the terminal shows the message of the text", await until(() => output().includes(message), 8), output());
  check("3. the step has four more changes", change("add", 5) === 4);
  check("3. the menu has the new page", await isVisible(link("First recipe")), output().slice(-1500));
  await page.waitForTimeout(1200);
  await link("First recipe").click();
  check("3. the menu opens the first recipe", (await heading("Recipe 1")) && path() === "/recipes/1" && (await current()) === "First recipe");
  await page.keyboard.press("Tab");
  check("3. the Tab key continues in the page", (await focused()) === "Next recipe");
  await page.keyboard.press("Enter");
  check("3. the link opens the next recipe", (await heading("Recipe 2")) && path() === "/recipes/2" && (await title("Recipe 2 - cookbook")) && (await focused()) === "Recipe 2 - cookbook");
  await page.goto(`${url}recipes/7`);
  check("3. the address of a recipe opens it", await heading("Recipe 7"));
  await page.goto(`${url}recipes/soup`);
  check("3. an address with no number has no page", await heading("Page not found"));
  check("3. the changed files have the format of Gleam", isFormatted());

  await link("Home").click();
  check("4. the step has two changes", change("push") === 2);
  await page.waitForTimeout(3000);
  await page.getByRole("button", { name: "Count: 0" }).click();
  check("4. the button opens the first recipe", (await heading("Recipe 1")) && path() === "/recipes/1", output().slice(-1500));
  await page.goBack();
  check("4. the Back button shows the home page", await isVisible(page.getByRole("button", { name: "Count: 1" })));

  const added = await addPackage("rsvp");
  check("5. gleam add works while dev runs", added.status === 0, added.output);
  check("5. the step has nine changes", change("data") === 9);
  await page.goto(`${url}recipes/1`);
  const isLoaded = await until(async () => (await page.reload(), await page.getByRole("heading", { name: "Tomato soup" }).waitFor({ timeout: 900 }).then(() => true, () => false)), 3);
  check("5. the page shows the recipe", isLoaded && (await isVisible(page.getByText("Time: 30 minutes"))), output().slice(-2500));
  check("5. the changed files have the format of Gleam", isFormatted());
  await link("Next recipe").click();
  check("5. the next recipe needs no new request", await heading("Pancakes"));
  await link("Next recipe").click();
  check("5. a recipe that does not exist has a page", await heading("Recipe not found"));
  // A slow answer, and then an answer with a wrong comma.
  let answer;
  await page.route("**/recipes.json", async (route) => (await new Promise((done) => (answer = done)), route.fulfill({ contentType: "application/json", body: '[{ "id": 1, },]' })), { times: 1 });
  await page.goto(`${url}recipes/1`);
  check("5. the page shows that it loads", await isVisible(page.getByRole("status")));
  answer();
  check("5. the page shows an error", await isVisible(page.getByRole("alert")));
  await page.getByRole("button", { name: "Try again" }).click();
  check("5. the button loads the recipes again", await heading("Tomato soup"));
  check("there is no warning at the end", !/warning/.test(output().slice(output().lastIndexOf("Compiled"))), output());
} finally {
  dev.stop();
}

// The form needs a server program, and dev passes the requests to it.
const [, settings] = steps.form.match(/```toml\n([^]*?)\n```/);
writeFileSync(`${project}/gleam.toml`, `${read("gleam.toml")}\n${settings}\n`);
const added = await addPackage("gleam_json");
check("6. gleam add works", added.status === 0, added.output);
const changes = ["form", "form-draft", "form-page", "form-app"].map((step) => change(step));
check("6. the step has 17 changes", changes.join() === "3,1,5,8", changes.join());
check("6. the changed files have the format of Gleam", isFormatted());
let server = await startServer();
// The server of dev stops a short time after dev.
await until(async () => !(await isServed()), 10);
const lastDev = startDev();
try {
  check("6. the app starts again", server.isReady && (await until(isServed, 90)), lastDev.output);
  const requests = [];
  page.on("request", (request) => request.method() === "POST" && requests.push(request.postData()));
  const field = (name) => page.getByLabel(name, { exact: true });
  const save = page.getByRole("button", { name: "Save", exact: true });
  const inFocus = () => page.evaluate(() => document.activeElement.id);
  const send = () => page.evaluate(() => (document.querySelector("form").requestSubmit(), document.querySelector("form").requestSubmit()));

  await page.goto(`${url}recipes/1`);
  check("6. dev passes the request to the server", await heading("Tomato soup"), lastDev.output);
  await link("New recipe").click();
  check("6. the form has its own address", (await heading("New recipe")) && path() === "/recipes/new" && (await title("New recipe - cookbook")));
  check("6. a new form shows no error", (await page.locator(".error").allTextContents()).join("") === "");
  await save.click();
  check("6. an empty form shows two errors", (await isVisible(page.getByText("Write a name."))) && (await isVisible(page.getByText("Write a whole number, for example 30."))));
  check("6. the focus is in the first wrong field", await until(async () => (await inFocus()) === "name", 3), await inFocus());
  check("6. a screen reader gets the error of the field", (await field("Name").getAttribute("aria-invalid")) === "true" && (await page.locator(`#${await field("Name").getAttribute("aria-describedby")}`).textContent()) === "Write a name.");
  if (process.env.SHOT) await page.screenshot({ path: `${process.env.SHOT}-form.png` });
  await page.keyboard.type("Rice");
  await page.keyboard.press("Enter");
  check("6. the Enter key moves the focus to the next wrong field", await until(async () => (await inFocus()) === "minutes", 3), await inFocus());
  check("6. a correct field has no error", (await page.locator("#name-error").textContent()) === "");
  await field("Time in minutes").fill("-5");
  await page.keyboard.press("Enter");
  await page.waitForTimeout(300);
  check("6. the app sends no wrong recipe", requests.length === 0);
  await link("About").click();
  await heading("About");
  await page.goBack();
  check("6. the text stays while a different page is open", (await heading("New recipe")) && (await field("Name").inputValue()) === "Rice");

  await field("Time in minutes").fill("25");
  await server.stop();
  await save.click();
  check("6. a server that stopped gives an error", await isVisible(page.getByRole("alert")), lastDev.output.slice(-1500));
  check("6. the text stays after the error", (await field("Name").inputValue()) === "Rice" && (await field("Time in minutes").inputValue()) === "25");
  server = await startServer();

  // The answer waits, so the page shows that it saves.
  let pass;
  const wait = new Promise((done) => (pass = done));
  await page.route("**/api/recipes", async (route) => (await wait, route.continue()), { times: 1 });
  requests.length = 0;
  await send();
  check("6. the button shows that the app saves", await isVisible(page.getByRole("button", { name: "Saving..." })));
  await send();
  pass();
  check("6. the app opens the page of the new recipe", (await heading("Rice")) && path() === "/recipes/3" && (await isVisible(page.getByText("Time: 25 minutes"))));
  check("6. four fast tries send one request", requests.join() === '{"name":"Rice","minutes":25}', requests.join("\n"));
  await link("New recipe").click();
  check("6. the form is empty again", (await heading("New recipe")) && (await field("Name").inputValue()) === "");

  // The user opens a different page before the answer comes.
  await field("Name").fill("Bread");
  await field("Time in minutes").fill("90");
  const isSaved = page.waitForResponse((response) => response.request().method() === "POST");
  await page.route("**/api/recipes", async (route) => (await page.waitForTimeout(700), route.continue()), { times: 1 });
  await save.click();
  await link("About").click();
  await isSaved;
  await page.waitForTimeout(500);
  check("6. a late answer does not change the page", path() === "/about" && (await heading("About")));
  await page.goto(`${url}recipes/4`);
  check("6. the late recipe is saved", await heading("Bread"));
  const wrong = await fetch(`${url}api/recipes`, { method: "POST", body: '{"name":""}' });
  check("6. the server does not accept a wrong recipe", wrong.status === 400);
  check("6. there is no warning at the end", !/warning/.test(lastDev.output), lastDev.output);
} finally {
  lastDev.stop();
}

// The guide about tests uses this app.
const guide = follow({ document: "docs/testing.md", ...cookbook });
const tests = instructions({ text: guide.text, prefix: "testing", project });
const test = () => guide.run("gleam test");
const own = test();
check("tests: the test of init passes at the end of the tutorial", own.status === 0 && own.output.includes("2 passed, no failures"), own.output);
check("tests: the guide has three files", ["functions", "component", "app"].map((step) => tests.change(step)).join() === "1,1,1");
const passing = test();
check("tests: all tests pass", passing.status === 0 && passing.output.includes("7 passed, no failures"), passing.output);
check("tests: the files have the format of Gleam", isFormatted());
const example = readFileSync(new URL("../examples/timer/test/focus_timer_test.gleam", import.meta.url), "utf8");
check("tests: the timer has the example with local state", example.includes(tests.steps.state.match(/```gleam\n([^]*?)```/)[1]));
// A change with no compile, as in the text.
const component = read("src/cookbook/pages/recipe.gleamfc");
writeFileSync(`${project}/src/cookbook/pages/recipe.gleamfc`, component.replace("<h1>{recipe.name}</h1>", "<h1>Name</h1>"));
check("tests: with no compile, the tests use the old page", test().status === 0);
const old = guide.run("gleam run -m gleamfc -- check");
check("tests: check finds the old module", old.status === 1 && old.output.includes("src/cookbook/pages/recipe.gleam"), old.output);
guide.run("gleam run -m gleamfc -- compile");
const failing = test();
check("tests: a failed test shows the message of the text", failing.status === 1 && failing.output.replace(/\x1b\[[0-9;]*m/g, "").includes(tests.steps.app.match(/```text\n([^]*?)```/)[1]), failing.output);
writeFileSync(`${project}/src/cookbook/pages/recipe.gleamfc`, component);

// The two kinds of server in the text. Both send files, and they answer an
// unknown address with one page. Only the first one passes requests to the
// server program.
const compile = run("gleam run -m gleamfc -- compile");
const build = run("gleam run -m lustre/dev build");
const dist = `${project}/dist`;
check("7. the dist folder has the app", compile.status === 0 && ["index.html", "cookbook.js", "gleamfc.css"].every((name) => existsSync(`${dist}/${name}`)), build.output);
copyFileSync(`${dist}/index.html`, `${dist}/404.html`);
for (const [name, fallback, status, hasProgram] of [["nginx", "index.html", 200, true], ["GitHub Pages", "404.html", 404, false]]) {
  const types = { js: "text/javascript", css: "text/css", html: "text/html", json: "application/json" };
  const web = createServer(async (request, response) => {
    if (hasProgram && request.url.startsWith("/api")) {
      const answer = await fetch(`http://localhost:3000${request.url}`).catch(() => new Response("Bad gateway", { status: 502 }));
      response.writeHead(answer.status, { "content-type": answer.headers.get("content-type") });
      return response.end(await answer.text());
    }
    const file = request.url === "/" ? "/index.html" : request.url;
    const isFile = existsSync(dist + file);
    response.writeHead(isFile ? 200 : status, { "content-type": types[(isFile ? file : fallback).split(".").at(-1)] ?? "text/plain" });
    response.end(readFileSync(isFile ? dist + file : `${dist}/${fallback}`));
  }).listen(0);
  await page.goto(`http://localhost:${web.address().port}/recipes/2`);
  check(`7. an address opens its page on a server such as ${name}`, await title("Recipe 2 - cookbook"));
  if (hasProgram) {
    check(`7. the page has its data on a server such as ${name}`, await heading("Pancakes"));
    await server.stop();
    await page.reload();
  }
  check(`7. a missing program shows an error on a server such as ${name}`, await isVisible(page.getByRole("alert")));
  web.close();
  web.closeAllConnections();
}
await browser.close();
check("the browser shows no error", problems.length === 0, problems.join("\n"));

console.log(failures.length ? `${failures.length} checks failed.` : "The tutorial with pages works.");
process.exit(failures.length ? 1 : 0);
