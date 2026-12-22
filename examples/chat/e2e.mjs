// Browser test for the chat. It starts the server and opens two windows.
// Build first: see README.md in this directory.
import { spawn } from "node:child_process";
import { request } from "node:http";
import { chromium } from "playwright";

const PORT = 3125;
const URL = `http://localhost:${PORT}/`;
let failed = false;

function check(condition, message) {
  console.log(`${condition ? "ok" : "FAIL"}: ${message}`);
  if (!condition) failed = true;
}

/** Waits until `read` gives `expected`, then checks it. */
async function eventually(read, expected, message) {
  let value;
  for (let i = 0; i < 60; i++) {
    value = await read().catch((error) => error.message.split("\n")[0]);
    if (JSON.stringify(value) === JSON.stringify(expected)) break;
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
  const isEqual = JSON.stringify(value) === JSON.stringify(expected);
  check(isEqual, isEqual ? message : `${message}: ${JSON.stringify(value)}`);
}

// The server is in its own process group so that we can stop all of it.
const server = spawn("gleam", ["run", "--", String(PORT)], {
  detached: true,
  stdio: "ignore",
});

/** The status that the server gives to a WebSocket from `origin`. */
function socketStatus(origin) {
  return new Promise((resolve, reject) => {
    const headers = {
      connection: "Upgrade",
      upgrade: "websocket",
      "sec-websocket-version": "13",
      "sec-websocket-key": "dGhlIHNhbXBsZSBub25jZQ==",
      ...(origin && { origin }),
    };
    const req = request(`${URL}chat`, { headers });
    req.on("response", (res) => resolve(res.resume().statusCode));
    req.on("upgrade", (res, socket) => {
      socket.destroy();
      resolve(res.statusCode);
    });
    req.on("error", reject).end();
  });
}

let browser;
try {
  for (let i = 0; i < 100; i++) {
    if (await fetch(URL).then((res) => res.ok, () => false)) break;
    await new Promise((resolve) => setTimeout(resolve, 200));
  }
  browser = await chromium.launch(
    process.env.PW_CHROME ? { executablePath: process.env.PW_CHROME } : {},
  );
  const errors = [];
  // Each message takes 40 ms in each direction, as on a real network.
  const later = (send) => (message) => setTimeout(() => send(message), 40);
  const open = async () => {
    const page = await (await browser.newContext()).newPage();
    await page.routeWebSocket(/\/chat$/, (socket) => {
      const server = socket.connectToServer();
      socket.onMessage(later((message) => server.send(message)));
      server.onMessage(later((message) => socket.send(message)));
    });
    page.on("pageerror", (error) => errors.push(error.message));
    page.on("console", (message) => {
      if (message.type() === "error" && !message.text().includes("404")) {
        errors.push(message.text());
      }
    });
    await page.goto(URL);
    return page;
  };
  const join = async (page, name) => {
    await page.getByLabel("Your name").fill(name);
    await page.getByRole("button", { name: "Join" }).click();
    await page.getByLabel("Message", { exact: true }).waitFor();
  };
  const text = (page, selector) => async () =>
    (await page.locator(selector).innerText()).trim();
  const messages = (page) => () => page.locator(".entry p").allInnerTexts();
  const online = (page) => () => page.locator("header span").allInnerTexts();
  const field = (page) => page.getByLabel("Message", { exact: true });

  const ann = await open();
  await ann.getByRole("button", { name: "Join" }).click();
  await eventually(text(ann, ".error"), "Write a name.", "an empty name is refused");
  await join(ann, "Ann");
  await eventually(online(ann), ["Ann"], "Ann is online");
  await eventually(text(ann, "header p"), "1 online: Ann", "the header has spaces");
  await eventually(text(ann, ".empty"), "No messages yet. Say hello!", "the list is empty");
  await ann.getByRole("button", { name: "Send" }).click();

  const ben = await open();
  await join(ben, "Ann");
  await eventually(online(ben), ["Ann 2", "Ann"], "a used name gets a number");
  await eventually(online(ann), ["Ann 2", "Ann"], "Ann sees the other person");

  await field(ann).fill("Hello <b>you</b>");
  await eventually(text(ben, ".typing"), "Ann is typing…", "Ben sees that Ann types");
  await eventually(text(ann, ".typing"), "", "Ann does not see her own name");
  await field(ann).press("Enter");
  await eventually(messages(ben), ["Hello <b>you</b>"], "Ben gets the message as text");
  await eventually(() => field(ann).inputValue(), "", "the field is empty after a send");
  await eventually(text(ben, ".typing"), "", "Ann does not type now");
  await field(ann).pressSequentially("Second", { delay: 5 });
  await field(ann).press("Enter");
  await eventually(() => field(ann).inputValue(), "", "the field is empty after a second send");
  await eventually(messages(ben), ["Second", "Hello <b>you</b>"], "the newest message is first");

  // Ben writes while Ann changes the page of Ben.
  await field(ben).focus();
  const writes = field(ben).pressSequentially("I write a long answer to you", { delay: 15 });
  for (const word of ["one", "two", "three"]) {
    await field(ann).fill(word);
    await field(ann).press("Enter");
  }
  await writes;
  await eventually(
    () => field(ben).inputValue(),
    "I write a long answer to you",
    "messages of Ann do not change the text of Ben",
  );
  await field(ben).press("Enter");
  await eventually(
    async () => (await messages(ann)())[0],
    "I write a long answer to you",
    "Ann gets the answer",
  );

  const first = (page) => page.locator(".entry").first();
  await eventually(() => first(ben).locator(".delete").count(), 1, "Ben can delete his message");
  check((await first(ann).locator(".delete").count()) === 0, "Ann cannot delete it");
  const like = (page) => first(page).locator("button").first();
  await like(ann).click();
  await eventually(() => like(ben).innerText(), "👍 1", "a like shows its number");
  await eventually(() => like(ann).getAttribute("aria-pressed"), "true", "the like of Ann is pressed");
  await like(ann).click();
  await eventually(() => like(ben).innerText(), "👍", "a second click removes the like");
  await first(ben).locator(".delete").click();
  await eventually(async () => (await messages(ann)())[0], "three", "a deleted message goes away");

  await eventually(
    () => first(ben).evaluate((node) => getComputedStyle(node).borderRadius),
    "12px",
    "the scoped styles apply in the shadow root",
  );

  await ben.setViewportSize({ width: 320, height: 600 });
  const [send, room] = await Promise.all(
    [".composer button", ".room"].map((selector) => ben.locator(selector).boundingBox()),
  );
  check(send.x + send.width <= room.x + room.width, "the form fits on a narrow screen");

  await field(ben).fill("unfinished");
  await eventually(text(ann, ".typing"), "Ann 2 is typing…", "Ann sees that Ben types");
  await ben.context().close();
  await eventually(online(ann), ["Ann"], "a closed window removes the person");
  await eventually(text(ann, ".typing"), "", "a closed window stops the typing text");

  check((await socketStatus("http://evil.example")) === 403, "another site gets status 403");
  check((await socketStatus()) === 403, "a connection with no origin gets status 403");
  check((await socketStatus(`http://localhost:${PORT}`)) === 101, "the own page can connect");
  check(errors.length === 0, `the browser has no errors ${errors.join(" | ")}`);
} finally {
  await browser?.close();
  try {
    process.kill(-server.pid);
  } catch {}
}
process.exit(failed ? 1 : 0);
