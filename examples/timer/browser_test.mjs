// Makes sure that the focus timer works in a browser. Start a static server
// first: python3 -m http.server 8000
import { chromium } from "playwright";

const base = process.env.URL ?? "http://localhost:8000/";
const browser = await chromium.launch();
const page = await browser.newPage();
const errors = [];
let failed = 0;
page.on("pageerror", (error) => errors.push(error.message));

// Counts the notes. The test computer can have no sound card.
await page.addInitScript(() => {
  window.notes = [];
  const start = OscillatorNode.prototype.start;
  OscillatorNode.prototype.start = function (...when) {
    window.notes.push(this.frequency.value);
    return start.apply(this, when);
  };
});
await page.clock.install({ time: new Date("2026-12-23T09:00:00Z") });
await page.goto(base);
await page.locator("h1").waitFor();
// Without this, the clock also continues with the real time, and the checks
// after a slow step can see one second less.
await page.clock.pauseAt(new Date("2026-12-23T09:05:00Z"));

// Lustre renders on the next animation frame. Thus, a check tries again until
// its value is correct.
async function check(name, read, expected) {
  let value;
  for (let tries = 0; tries < 40; tries++) {
    value = JSON.stringify(await read().catch((error) => error.message.split("\n")[0]));
    if (value === JSON.stringify(expected)) return console.log(`ok: ${name}`);
    await page.clock.runFor(1);
    await new Promise((resolve) => setTimeout(resolve, 20));
  }
  failed++;
  console.log(`FAILED: ${name}: ${value}`);
}

/** Waits for an element. The clock must move, or Lustre does not render. */
async function shown(locator) {
  for (let tries = 0; tries < 100 && !(await locator.isVisible()); tries++) {
    await page.clock.runFor(1);
    await new Promise((resolve) => setTimeout(resolve, 20));
  }
  await locator.waitFor({ timeout: 2000 });
}

/** Clicks an element, and lets the page render the result. */
async function click(locator) {
  await shown(locator);
  await locator.click();
  await page.clock.runFor(50);
}

const button = (name) => page.getByRole("button", { name, exact: true });
const time = () => page.getByRole("timer").innerText();
const title = () => page.title();
const texts = (selector) => async () =>
  (await page.locator(selector).allInnerTexts()).map((text) => text.replace(/\s+/g, " ").trim());
const pressed = () => page.locator("[aria-pressed=true]").innerText();
const notes = () => page.evaluate(() => window.notes);
const ring = () =>
  page.locator("circle.left").evaluate((one) => one.style.strokeDashoffset);
const ticks = (seconds) => page.clock.runFor(seconds * 1000);

await check("the clock shows the length", time, "25:00");
await check("the tab shows the time", title, "25:00 Focus");
await check("the ring is full", ring, "0");

await page.getByLabel("Task").fill("Write the report");
await click(button("Start"));
await shown(button("Pause"));
await ticks(60);
await check("the clock runs", time, "24:00");
await check("the tab shows the new time", title, "24:00 Focus");
await check("the ring shows the part that is left", ring, "4");

await click(button("Pause"));
await shown(button("Continue"));
await ticks(30);
await check("a pause stops the clock", time, "24:00");
await click(button("Continue"));
await shown(button("Pause"));
await ticks(30);
await check("the clock continues", time, "23:30");
await click(button("Pause"));
await click(button("Reset"));
await check("a reset starts again", time, "25:00");
await check("a reset fills the ring", ring, "0");

await click(button("Start"));
await shown(button("Pause"));
// A computer that sleeps runs no timer. The clock must use the real time.
await page.clock.fastForward(24 * 60 * 1000);
await check("the clock is correct after a sleep", time, "01:00");
await ticks(61);
await check("the session is in the list", texts("li span"), ["Write the report 25 min"]);
await check("the total is correct", texts(".total"), ["25 minutes of focus"]);
await check("a sound plays", notes, [660, 880]);
await check("the break is next", pressed, "Short break");
await check("the break has its length", time, "05:00");
await check("the tab shows the break", title, "05:00 Short break");

await click(button("Start"));
await shown(button("Pause"));
await ticks(301);
await check("focus is next after a break", pressed, "Focus");

await click(page.locator("summary"));
await page.getByLabel("Focus (minutes)").fill("10");
await page.getByLabel("Focus (minutes)").press("Enter");
await check("a new length changes the clock", time, "10:00");
await page.getByLabel("Focus (minutes)").fill("500");
await page.getByLabel("Focus (minutes)").press("Enter");
await check("a length has a maximum", time, "90:00");
await check("the field shows the maximum", () => page.getByLabel("Focus (minutes)").inputValue(), "90");
await page.getByLabel("Focus (minutes)").fill("600");
await page.getByLabel("Focus (minutes)").press("Enter");
await check("the field shows the maximum again", () => page.getByLabel("Focus (minutes)").inputValue(), "90");
await page.getByLabel("Focus (minutes)").fill("1");
await page.getByLabel("Focus (minutes)").press("Enter");
await check("a length of one minute", time, "01:00");

await page.getByLabel("Play a sound at the end").uncheck();
await check("without sound, the volume has no effect", () => page.getByLabel("Volume").isDisabled(), true);
for (const next of ["Short break", "Long break"]) {
  await click(button("Focus"));
  for (const _ of next === "Long break" ? [1, 2] : [1]) {
    await click(button("Focus"));
    await click(button("Start"));
    await shown(button("Pause"));
    await ticks(61);
    await shown(button("Start"));
  }
  await check(`the next session is: ${next}`, pressed, next);
}
await check("no sound plays", async () => (await notes()).length, 4);

await click(button("Remove").first());
await check("a session can go away", async () => (await texts("li")()).length, 3);
await click(button("Focus"));
await click(button("Start"));
await shown(button("Pause"));
await ticks(10);
await click(button("Long break"));
await check("a new kind starts a new clock", time, "15:00");
await ticks(120);
await check("the old clock is gone", title, "15:00 Long break");
await check("the old clock adds nothing", async () => (await texts("li")()).length, 3);

await page.setViewportSize({ width: 320, height: 700 });
await check("the page fits on a narrow screen", () => page.evaluate(() => document.documentElement.scrollWidth - innerWidth), 0);
await check("the browser has no errors", async () => errors, []);
await browser.close();
process.exit(failed === 0 ? 0 : 1);
