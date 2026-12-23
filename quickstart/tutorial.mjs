// Follows docs/tutorial.md step by step. See README.md.
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { setTimeout as wait } from "node:timers/promises";
import { chromium } from "playwright";
import { check, failures, follow, until } from "./tools.mjs";

const { text, project, url, isServed, run, makeProject, startDev } = follow({
  document: "docs/tutorial.md",
  name: "shopping",
  target: "javascript",
  port: 1234,
});
const app = "src/shopping/app.gleamfc";
const read = (path) => readFileSync(`${project}/${path}`, "utf8");
const write = (path, content) => writeFileSync(`${project}/${path}`, content);

/** The steps of the document: the text after each anchor. */
const steps = Object.fromEntries(
  text
    .split('<a id="tutorial-')
    .slice(1)
    .map((step) => [step.slice(0, step.indexOf('"')), step]),
);

/** Does the changes that the text of a step tells the reader to do. */
function change(step) {
  let count = 0;
  const instruction = /^(Replace the (script|markup|style) of|Make the file|Add this import at the start of the script of) `(.+?)`.*:\n\n```\w+\n([^]*?)\n```$/gm;
  for (const [, action, part, path, code] of steps[step].matchAll(instruction)) {
    count += 1;
    if (action === "Make the file") {
      write(path, `${code}\n`);
      continue;
    }
    const source = read(path);
    const [script] = source.match(/<script[^]*<\/script>/);
    const [style] = source.match(/<style>[^]*<\/style>/);
    const markup = source.slice(source.indexOf(script) + script.length, source.indexOf(style)).trim();
    const parts = { script, markup, style };
    if (part) parts[part] = code;
    else parts.script = script.replace(">\n", `>\n${code}\n`);
    write(path, `${parts.script}\n\n${parts.markup}\n\n${parts.style}\n`);
  }
  return count;
}

await makeProject();
const init = run("gleam run -m gleamfc -- init");
check("init makes the project", init.status === 0, init.output.slice(-1500));
if (failures.length) process.exit(1);

const dev = startDev();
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
  const isVisible = (locator) => locator.waitFor({ timeout: 5000 }).then(() => true, () => false);
  const row = (name) => page.getByRole("button", { name, exact: true });
  const line = (name) => row(name).evaluate((element) => getComputedStyle(element).textDecorationLine);
  check("1. the page has a button that counts", await isVisible(page.getByRole("button", { name: "Count: 0" })));
  check("2. the first component has the parts of the text", [...'count: Int|{int.to_string(count)}|on:click={Pressed}'.split("|")].every((code) => read(app).includes(code) && steps.parts.includes(code)));

  check("3. the step has three changes", change("list") === 3);
  check("3. the page shows the list", await isVisible(row("Apples")), dev.output.slice(-1500));
  await wait(1200);
  await row("Apples").click();
  check("3. a click draws a line through the item", await until(async () => (await line("Apples")) === "line-through", 5));

  let start = dev.output.length;
  check("4. the step has three changes", change("component") === 3);
  check("4. the page uses the second component", await until(() => row("Bread").evaluate((element) => getComputedStyle(element).textAlign === "left").catch(() => false), 5), dev.output.slice(start));
  await wait(1200);
  check("4. a click still works", (await line("Bread")) === "line-through" && (await row("Bread").click(), await until(async () => (await line("Bread")) === "none", 5)));
  const warning = /app\.gleamfc:\d+:\d+: warning: .* button\.[^]*app\.gleamfc:\d+:\d+: warning: .*\.bought/;
  check("4. the terminal shows the two warnings", await until(() => warning.test(dev.output.slice(start)), 5), dev.output.slice(start));
  await wait(1000);
  start = dev.output.length;
  write(app, read(app).replace(/^(button|\.bought) .*\n/gm, ""));
  await until(() => dev.output.length > start, 5);
  await wait(1000);
  check("4. the warnings go away", dev.output.length > start && !dev.output.slice(start).includes("warning"), dev.output.slice(start));

  start = dev.output.length;
  check("5. the step has three changes", change("form") === 3);
  const field = page.getByLabel("New item");
  check("5. the page shows the form", await isVisible(field), dev.output.slice(start));
  await wait(1200);
  await field.pressSequentially("Milk");
  await field.press("Enter");
  check("5. Enter adds the item and empties the field", (await isVisible(row("Milk"))) && (await field.inputValue()) === "" && page.url() === url);
  await field.fill("Rice");
  await row("Add").click();
  await field.fill("  ");
  await row("Add").click();
  check("5. the button adds an item, but not an empty one", (await page.getByRole("listitem").count()) === 2);

  start = dev.output.length;
  check("6. the step has two changes", change("conditions") === 2);
  check("6. the page shows that the list is empty", await isVisible(page.getByText("The list is empty.")), dev.output.slice(start));
  await wait(1200);
  await field.fill("Milk");
  await field.press("Enter");
  check("6. the page counts the items", await isVisible(page.getByText("Items to buy: 1")));
  await row("Milk").click();
  check("6. the page shows that nothing is left", await isVisible(page.getByText("You have everything.")));
  check("there is no warning at the end", !dev.output.slice(start).includes("warning"), dev.output.slice(start));

  start = dev.output.length;
  const correct = read(app);
  write(app, correct.replace("name={item.name}", "name={item.id}"));
  const [, message] = steps.errors.match(/```text\n([^]*?)\n```/);
  const plain = () => dev.output.slice(start).replace(/\x1b\[[0-9;]*m/g, "");
  check("7. the terminal shows the message of the text", await until(() => plain().includes(message), 6), plain());
  check("7. the browser shows it too", await isVisible(page.getByText("app.gleamfc:")));
  write(app, correct);
  check("7. the app works again", await isVisible(page.getByText("The list is empty.")));
  if (process.env.SHOT) {
    await wait(1200);
    for (const name of ["Milk", "Bread", "Apples"]) await field.fill(name), await field.press("Enter");
    await row("Bread").click();
    await page.screenshot({ path: process.env.SHOT });
  }
} finally {
  await browser.close();
  dev.stop();
}

const compile = run("gleam run -m gleamfc -- compile");
const build = run("gleam run -m lustre/dev build");
check("8. the dist folder has the app", compile.status === 0 && ["index.html", "shopping.js", "gleamfc.css"].every((name) => existsSync(`${project}/dist/${name}`)), build.output);

console.log(failures.length ? `${failures.length} checks failed.` : "The tutorial works.");
process.exit(failures.length ? 1 : 0);
