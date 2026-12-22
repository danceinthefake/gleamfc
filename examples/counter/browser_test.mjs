// Opens the counter example in Chromium, clicks the buttons, and makes sure
// that the page changes. Start a static server in this directory first:
//   python3 -m http.server 8000
import { chromium } from "playwright";

const url = process.env.GLEAMFC_EXAMPLE_URL ?? "http://localhost:8000/";
const browser = await chromium.launch();
const page = await browser.newPage();
const errors = [];
page.on("pageerror", (error) => errors.push(error.message));

function check(condition, message) {
  if (!condition) {
    console.error(`FAIL: ${message}`);
    process.exitCode = 1;
  } else {
    console.log(`ok: ${message}`);
  }
}

// Lustre renders on the next animation frame. Wait for the text to appear.
async function shows(locator, text) {
  try {
    await locator.filter({ hasText: text }).first().waitFor({ timeout: 3000 });
    return true;
  } catch {
    return false;
  }
}

await page.goto(url);
const count = page.locator(".count");
await count.waitFor();
check(await shows(count, "Count: 0"), "the count starts at 0");

// Without the SVG namespace, a browser gives the path no size.
const icon = await page.locator(".icon path").evaluate((node) => node.getBoundingClientRect().width);
check(icon > 0, "the SVG icon has a size");

const plus = page.getByRole("button", { name: "+1" });
for (let i = 0; i < 10; i++) await plus.click();
check(await shows(count, "Count: 10"), "ten clicks give 10");
check(await shows(page.locator(".badge"), "Double digits!"), "the badge shows at 10");
check((await page.locator("li").count()) === 5, "the history shows 5 steps");
check(await shows(page.locator("li").first(), "Step 1: the count was 9"), "the slot shows the first step");

await page.getByRole("button", { name: "Reset" }).click();
await page.getByRole("button", { name: "-1" }).click();
check(await shows(page.locator(".badge"), "Below zero"), "the warning shows below 0");

check((await count.getAttribute("class")).includes("negative"), "the conditional class is on below 0");

const hint = page.locator(".hint");
check(await hint.isHidden(), "the hint is hidden without a draft");
await page.locator("input").fill("hello");
await hint.waitFor({ timeout: 3000 }).catch(() => {});
check(await hint.isVisible(), "the hint shows with a draft");
await page.getByRole("button", { name: "Save" }).click();
check(await shows(page.locator("p"), "Saved note: hello"), "the note is saved");
await page.waitForFunction(() => document.querySelector("input").value === "");
check((await page.locator("input").inputValue()) === "", "the input is cleared");

const background = await page
  .locator(".counter")
  .evaluate((node) => getComputedStyle(node).backgroundColor);
check(background === "rgb(244, 246, 251)", "the scoped style applies");

const border = await page
  .locator(".panel > header")
  .evaluate((node) => getComputedStyle(node).borderBottomWidth);
check(border === "1px", "the nested style of the panel applies");

const buttonClass = await plus.getAttribute("class");
check(buttonClass === "button gleamfc-components-button", "the button has its scope class");

if (process.env.GLEAMFC_SCREENSHOT) {
  await page.screenshot({ path: process.env.GLEAMFC_SCREENSHOT, fullPage: true });
}
check(errors.length === 0, `no page errors ${errors.join("; ")}`);
await browser.close();
