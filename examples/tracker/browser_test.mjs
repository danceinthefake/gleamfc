// Makes sure that the tracker works in a browser. Start a static server first:
// python3 -m http.server 8000
import { chromium } from "playwright";

const base = process.env.URL ?? "http://localhost:8000/";
const browser = await chromium.launch();
const page = await browser.newPage();
const errors = [];
page.on("pageerror", (error) => errors.push(error.message));
page.on("console", (message) => message.type() === "error" && errors.push(message.text()));
let failed = 0;
// Lustre renders on the next animation frame. Thus, a check tries again until
// its value is correct.
const check = async (name, read, correct) => {
  let value;
  for (let tries = 0; tries < 40; tries++) {
    value = await read().catch((error) => error.message);
    if (correct(value)) return console.log(`ok: ${name}`);
    await page.waitForTimeout(50);
  }
  failed++;
  console.log(`FAILED: ${name} ${JSON.stringify(value)}`);
};
const texts = (selector) => page.locator(selector).allInnerTexts();
const titles = () => texts("tbody td > a");

const text = async (selector) => (await texts(selector)).join("|");
const is = (expected) => (value) => value === expected;
const has = (...parts) => (value) => parts.every((part) => value.includes(part));
const length = (expected) => (value) => value.length === expected;
const rows = () => page.locator("tbody tr").count();
const search = "input[type=search]";

await page.goto(base);
await check("the list shows all issues", titles, length(5));
await check("the tab shows the title of the app", () => page.title(), is("Issue tracker"));
await check("markup in a title is text", titles, (all) => all[1].includes("<script>"));

await page.fill(search, "PAGE");
await check("the search filters the list", titles, (all) => all.join() === "Login page is slow");
await page.press(search, "Enter");
await page.waitForTimeout(300);
await check("Enter in the search keeps the page", () => page.inputValue(search), is("PAGE"));
await page.fill(search, "nothing");
await check("an empty list shows a text", () => text("tbody"), has("No issue"));
await page.fill(search, "");
await check("an empty search shows all issues", titles, length(5));

await page.selectOption("select", "done");
await check("the status filter works", titles, length(2));
await check("the count is correct", () => text("output"), is("2 of 5"));
await page.selectOption("select", "");
await check("the filter goes off", titles, length(5));

await page.click("th button:text('Priority')");
await check("the list is in the order of the priority", titles, (all) => all[0].startsWith("Export"));
await page.click("th button:text('Priority')");
await check("a second click changes the order", titles, (all) => all[0] === "Add a dark theme");
await check("the header tells the order", () => page.getAttribute("th:nth-child(4)", "aria-sort"), is("descending"));

await page.click("text=Export is empty");
await check("the link opens the issue", async () => page.url(), (url) => url.endsWith("?id=2"));
const focused = () => page.evaluate(() => document.activeElement.getAttribute("aria-label"));
await check("the title and the focus change with the page", async () => [await page.title(), await focused()].join(), is("Issue 2 - Issue tracker,Issue 2 - Issue tracker"));
await check("the comments show", () => texts("li"), length(2));
await check("the status is selected", () => page.isChecked("input[value=doing]"), is(true));
await page.check("input[value=done]");
await check("the status changes", () => page.isChecked("input[value=done]"), is(true));
await check("only one status is selected", () => page.locator("input[type=radio]:checked").count(), is(1));
await check("Send is off without text", () => page.isDisabled("text=Send"), is(true));
await page.fill("textarea", "Thank you");
await page.click("text=Send");
await check("the comment is in the list", () => texts("li"), (all) => all.at(-1) === "You: Thank you");
await check("the comment field is empty", () => page.inputValue("textarea"), is(""));

await page.click("text=Delete the issue");
await check("the dialog opens", () => text(".dialog p"), has("Export is empty"));
await page.click(".dialog p");
await page.waitForTimeout(100);
await check("a click in the dialog keeps it open", () => page.locator(".dialog").count(), is(1));
await page.mouse.click(5, 5);
await check("a click outside the dialog closes it", () => page.locator(".dialog").count(), is(0));
await page.click("text=Delete the issue");
await page.click(".dialog >> text=/^Delete$/");
await check("the issue is deleted", titles, length(4));
await page.goBack();
await check("Back shows a text for a deleted issue", () => text("h1"), is("No issue has this number."));

await page.click("nav >> text=New issue");
await page.click("text=Create the issue");
await check("an empty title shows an error", () => text(".error"), is("Write a title."));
await check("the field is invalid", () => page.getAttribute("#title", "aria-invalid"), is("true"));
await page.fill("#title", "abc");
await check("a short title shows an error", () => text(".error"), has("Use 4"));
await page.fill("#title", "A new problem");
await check("a correct title has no error", () => text(".error"), is(""));
await check("the field keeps the focus", () => page.evaluate(() => document.activeElement.id), is("title"));
await page.fill("#body", "First.\n\nSecond.");
await page.selectOption("#priority", "high");
await page.check("input[type=checkbox]");
await page.click("text=Create the issue");
await check("the new issue shows", () => text("article"), has("A new problem", "high priority", "urgent", "First."));
await check("each paragraph is separate", () => page.locator("article > p").count(), is(3));

await page.click("nav >> text=New issue");
await check("the title is empty again", () => page.inputValue("#title"), is(""));
await check("the description is empty again", () => page.inputValue("#body"), is(""));
await check("the checkbox is off again", () => page.isChecked("input[type=checkbox]"), is(false));
await check("the priority is medium again", () => page.inputValue("#priority"), is("medium"));

await page.click("nav >> text=Statistics");
await check("the chart has three bars", () => page.$$eval("rect", (all) => all.map((bar) => bar.getBBox().width)), (all) => all.length === 3 && all[0] > 0);
await check("the bar has the correct width", () => page.locator(".bar").evaluate((bar) => Math.round((bar.offsetWidth / bar.parentElement.offsetWidth) * 100)), is(40));
await check("the current page is marked", () => text("nav .current"), is("Statistics"));

await page.route("**/issues.json", (route) => route.fulfill({ status: 500, body: "" }), { times: 1 });
await page.goto(base);
await check("a server error shows a text", () => text("[role=alert]"), has("did not load"));
await page.click("text=Try again");
await check("Try again loads the issues", titles, length(5));

const unexpected = errors.filter((error) => !error.includes("500"));
await check("no page errors", async () => unexpected, length(0));
if (process.env.SHOTS) {
  for (const [name, query] of [["issues", ""], ["detail", "?id=2"], ["new", "?page=new"], ["statistics", "?page=statistics"]]) {
    await page.goto(base + query);
    await page.waitForSelector("h1");
    await page.screenshot({ path: `${process.env.SHOTS}/${name}.png` });
  }
}
await browser.close();
process.exit(failed === 0 ? 0 : 1);
