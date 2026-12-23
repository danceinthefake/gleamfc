// Makes sure that the habit tracker works in a browser. Start a static server
// first: python3 -m http.server 8000
import { chromium } from "playwright";

const base = process.env.URL ?? "http://localhost:8000/";
const browser = await chromium.launch();
const context = await browser.newContext({ timezoneId: "Asia/Jakarta" });
const errors = [];
let failed = 0;

async function open(start = "2026-12-23T21:00:00+07:00") {
  const page = await context.newPage();
  page.on("pageerror", (error) => errors.push(error.message));
  await page.clock.install({ time: new Date(start) });
  await page.goto(base);
  await page.locator("h1").waitFor();
  return page;
}

// Lustre renders on the next animation frame. Thus, a check tries again until
// its value is correct.
async function check(name, read, expected) {
  let value;
  for (let tries = 0; tries < 40; tries++) {
    value = JSON.stringify(await read().catch((error) => error.message.split("\n")[0]));
    if (value === JSON.stringify(expected)) return console.log(`ok: ${name}`);
    await page.clock.runFor(20);
    await new Promise((resolve) => setTimeout(resolve, 20));
  }
  failed++;
  console.log(`FAILED: ${name}: ${value}`);
}

let page = await open();
const texts = (selector) => async () =>
  (await page.locator(selector).allInnerTexts()).map((text) => text.replace(/\s+/g, " ").trim());
const text = (selector) => async () => (await texts(selector)()).join("|");
const names = texts("h2");
const inputs = () => page.locator("li input").evaluateAll((all) => all.map((one) => one.value));
const button = (name) => page.getByRole("button", { name, exact: true });
const focused = () => page.evaluate(() => document.activeElement.getAttribute("aria-label") ?? document.activeElement.id);
const add = async (name) => {
  await page.fill("#new-habit", name);
  await page.press("#new-habit", "Enter");
};
const today = (row) => page.locator("li").nth(row).locator(".week button").last();

await check("the list is empty first", text("li"), "Add your first habit, for example “Read 10 pages”.");
await page.keyboard.press("n");
await check("n goes to the field", focused, "new-habit");
await page.keyboard.type("n1? Read");
await check("a shortcut is text in a field", () => page.inputValue("#new-habit"), "n1? Read");
await page.press("#new-habit", "Enter");
await check("Enter adds the habit", names, ["n1? Read"]);
await check("the field is empty", () => page.inputValue("#new-habit"), "");
await add("Run <b>");
await add("Water");
await check("each habit is in the list", names, ["n1? Read", "Run <b>", "Water"]);
await check("the header has spaces", text("header p"), "Wednesday 23 December · 0 of 3 done");
await check("a habit shows seven days", texts("li:first-child .week span"), ["Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed"]);

await today(0).click();
await check("a click changes today", () => today(0).getAttribute("aria-pressed"), "true");
await check("the row starts", text("li:first-child p"), "1 day in a row");
await page.getByRole("group", { name: "Days of n1? Read" }).getByRole("button", { name: "Tuesday 22 December" }).click();
await check("the row grows", text("li:first-child p"), "2 days in a row");
await page.locator("h1").click();
await page.locator("body").press("2");
await check("2 changes the second habit", () => today(1).getAttribute("aria-pressed"), "true");
await check("the count is correct", text(".progress"), "2 of 3 done");

await page.keyboard.press("ArrowLeft");
await check("the left arrow shows the week before", text("nav p"), "7 days ago");
await check("the days are correct", texts("li:first-child .week b"), ["10", "11", "12", "13", "14", "15", "16"]);
await page.keyboard.press("ArrowRight");
await page.keyboard.press("ArrowRight");
await check("the last week is the end", text("nav p"), "Last 7 days");

// The browser sends the event a moment after the details open, and Lustre
// renders on the next frame. Both must be done before the next key.
await page.locator("details").evaluate((one) => {
  window.toggled = new Promise((resolve) => one.addEventListener("toggle", resolve, { once: true }));
});
await page.locator("summary").click();
await page.evaluate(() => window.toggled.then(() => {}));
await page.clock.runFor(50);
await check("a click opens the help", () => page.locator("details").evaluate((one) => one.open), true);
await page.keyboard.press("?");
await check("? closes it", () => page.locator("details").evaluate((one) => one.open), false);
await page.keyboard.press("?");
await check("? opens it again", () => page.locator("details").evaluate((one) => one.open), true);

await button("Edit").click();
await check("the edit mode shows the names", inputs, ["n1? Read", "Run <b>", "Water"]);
await page.locator("li input").first().fill("");
await page.locator("li input").first().pressSequentially("Read");
await check("typing keeps the focus", focused, "Name");
await check("the name changes", inputs, ["Read", "Run <b>", "Water"]);
await button("Move Read down").focus();
await page.keyboard.press("Enter");
await check("a habit moves down", inputs, ["Run <b>", "Read", "Water"]);
await check("the focus moves with the habit", focused, "Move Read down");
await check("the first habit cannot go up", () => button("Move Run <b> up").isDisabled(), true);

// Drag with real mouse moves, because each move can change the list.
const place = async (locator) => {
  const box = await locator.boundingBox();
  return [box.x + box.width / 2, box.y + box.height / 2];
};
await page.mouse.move(...(await place(page.locator(".handle").nth(2))));
await page.mouse.down();
await page.mouse.move(...(await place(page.locator(".handle").nth(1))), { steps: 4 });
await check("the list changes during the drag", inputs, ["Run <b>", "Water", "Read"]);
await check("the row shows the drag", () => page.locator(".dragged input").inputValue(), "Water");
await page.mouse.move(...(await place(page.locator(".handle").nth(0))), { steps: 4 });
await page.mouse.up();
await check("a drag to the top works", inputs, ["Water", "Run <b>", "Read"]);
await check("the drag ends", () => page.locator(".dragged").count(), 0);

await button("Remove Run <b>").click();
await check("a remove shows a message", text(".undo span"), "“Run <b>” is removed.");
await button("Undo").click();
await check("undo brings it back to its place", inputs, ["Water", "Run <b>", "Read"]);
await button("Done").click();
await check("the edit mode ends", names, ["Water", "Run <b>", "Read"]);

await page.reload();
await check("a reload keeps the habits", names, ["Water", "Run <b>", "Read"]);
await check("a reload keeps the days", text("li:last-child p"), "2 days in a row");

const first = page;
const second = await open();
page = second;
await today(0).click();
await check("the second tab changes a habit", text(".progress"), "3 of 3 done");
page = first;
await check("the first tab shows the change", text(".progress"), "3 of 3 done");

await page.clock.runFor(3 * 60 * 60 * 1000 + 60_000);
await check("the day changes at midnight", text("header p"), "Thursday 24 December · 0 of 3 done");
await check("the row does not end at midnight", text("li:last-child p"), "2 days in a row");
await second.close();

await page.setViewportSize({ width: 320, height: 700 });
const overflow = () => page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
await check("the page fits on a narrow screen", overflow, 0);
await button("Edit").click();
await page.getByRole("textbox", { name: "Name" }).first().waitFor();
await check("the edit mode fits too", overflow, 0);

await page.evaluate(() => localStorage.setItem("gleamfc-habits", "broken"));
await page.reload();
await check("text that is not readable shows a message", text(".problem"), "The app cannot read the saved habits. A copy of them stays in the browser.");
await check("the text stays", () => page.evaluate(() => localStorage.getItem("gleamfc-habits-copy")), "broken");
await page.evaluate(() => (Storage.prototype.setItem = () => { throw new Error("full"); }));
await add("Lost");
await check("a storage error shows a message", text(".problem"), "The browser does not save the habits. They are gone when you close the page.");

await check("the browser has no errors", async () => errors, []);
await browser.close();
process.exit(failed === 0 ? 0 : 1);
