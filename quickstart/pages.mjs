// Follows docs/pages.md step by step. See README.md.
import { copyFileSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { chromium } from "playwright";
import { check, failures, follow, instructions, until } from "./tools.mjs";

const { text, project, url, isServed, run, makeProject, startDev, isFormatted } = follow({
  document: "docs/pages.md",
  name: "cookbook",
  target: "javascript",
  port: 1234,
});
const { steps, change } = instructions({ text, prefix: "pages", project });
const read = (path) => readFileSync(`${project}/${path}`, "utf8");

await makeProject();
const init = run("gleam run -m gleamfc -- init --router");
check("1. init makes the project", init.status === 0, init.output.slice(-1500));
if (failures.length) process.exit(1);
check("1. the new files have the format of Gleam", isFormatted());
const files = [...steps.files.matchAll(/^\| `(.+?)`/gm)].map(([, path]) => path);
check("2. the project has the files of the text", files.length === 5 && files.every((path) => existsSync(`${project}/${path}`)));
const before = files.map(read).join();
const second = run("gleam run -m gleamfc -- init --router");
check("1. a second init changes nothing", second.status === 0 && files.map(read).join() === before && !/Writing|Kept/.test(second.output), second.output);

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

  // Hex permits 100 requests in a minute, and `init` needs most of them.
  const add = () => run("gleam add rsvp");
  let added = add();
  for (let i = 0; i < 2 && added.output.includes("rate limit"); i++) {
    await page.waitForTimeout(61_000);
    added = add();
  }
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

// A different server during development.
const api = createServer((request, response) => response.end(`API ${request.url}`)).listen(3000);
const [, settings] = steps.api.match(/```toml\n([^]*?)\n```/);
writeFileSync(`${project}/gleam.toml`, `${readFileSync(`${project}/gleam.toml`, "utf8")}\n${settings}\n`);
// The server stops a short time after dev.
await until(async () => !(await isServed()), 10);
const other = startDev();
await until(isServed, 60);
const passed = await fetch(`${url}api/recipes`).then((response) => response.text(), String);
other.stop();
api.close();
api.closeAllConnections();
check("5. dev passes requests to a different server", passed === "API /api/recipes", `${passed}\n${other.output}`);

// The two kinds of server in the text. Both send files, and they answer an
// unknown address with one page.
const compile = run("gleam run -m gleamfc -- compile");
const build = run("gleam run -m lustre/dev build");
const dist = `${project}/dist`;
check("6. the dist folder has the app", compile.status === 0 && ["index.html", "cookbook.js", "gleamfc.css"].every((name) => existsSync(`${dist}/${name}`)), build.output);
copyFileSync(`${dist}/index.html`, `${dist}/404.html`);
for (const [name, fallback, status] of [["nginx", "index.html", 200], ["GitHub Pages", "404.html", 404]]) {
  let isMissing = false;
  const types = { js: "text/javascript", css: "text/css", html: "text/html", json: "application/json" };
  const server = createServer((request, response) => {
    const file = request.url === "/" ? "/index.html" : request.url;
    const isFile = existsSync(dist + file) && !(isMissing && file === "/recipes.json");
    response.writeHead(isFile ? 200 : status, { "content-type": types[(isFile ? file : fallback).split(".").at(-1)] ?? "text/plain" });
    response.end(readFileSync(isFile ? dist + file : `${dist}/${fallback}`));
  }).listen(0);
  await page.goto(`http://localhost:${server.address().port}/recipes/2`);
  check(`6. an address opens its page on a server such as ${name}`, (await heading("Pancakes")) && (await title("Recipe 2 - cookbook")));
  isMissing = true;
  await page.reload();
  check(`6. a missing data file shows an error on a server such as ${name}`, await isVisible(page.getByRole("alert")));
  server.close();
  server.closeAllConnections();
}
await browser.close();
check("the browser shows no error", problems.length === 0, problems.join("\n"));

console.log(failures.length ? `${failures.length} checks failed.` : "The tutorial with pages works.");
process.exit(failures.length ? 1 : 0);
