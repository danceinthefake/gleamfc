// Browser test for the three rendering modes, CSR, SSR, and SSG, for a
// component with local state in each mode, and for server components.
// It starts the SSR server and a static server for dist/, then uses Chromium.
// Build first: see README.md in this directory.
import { spawn } from "node:child_process";
import { createServer, request } from "node:http";
import { readFile } from "node:fs/promises";
import { extname, join, normalize } from "node:path";
import { chromium } from "playwright";

const SSR_PORT = 3123;
const SSG_PORT = 3124;
let failed = false;

function check(condition, message) {
  console.log(`${condition ? "ok" : "FAIL"}: ${message}`);
  if (!condition) failed = true;
}

// The SSR server, in its own process group so that we can stop all of it.
const server = spawn("gleam", ["run", "--", String(SSR_PORT)], {
  cwd: "server",
  detached: true,
  stdio: "ignore",
});

// A minimal static file server for the SSG output.
const types = { ".html": "text/html", ".css": "text/css", ".mjs": "text/javascript" };
const statics = createServer(async (req, res) => {
  let path = normalize(decodeURIComponent(new URL(req.url, "http://x").pathname));
  if (path.endsWith("/")) path += "index.html";
  try {
    const body = await readFile(join("server/dist", path));
    res.writeHead(200, { "content-type": types[extname(path)] ?? "application/octet-stream" });
    res.end(body);
  } catch {
    res.writeHead(404).end("Not found");
  }
}).listen(SSG_PORT);

async function waitForServer(url) {
  for (let i = 0; i < 60; i++) {
    try {
      if ((await fetch(url)).ok) return;
    } catch {}
    await new Promise((r) => setTimeout(r, 500));
  }
  throw new Error(`No answer from ${url}`);
}

// Counts each node that the page adds or removes in #app during hydration.
// The observer starts when the HTML parser is done ("interactive"), which is
// before module scripts run. If hydration reuses the server HTML exactly,
// the count is 0.
const watchRemovals = () => {
  window.__removed = 0;
  document.addEventListener("readystatechange", () => {
    if (document.readyState !== "interactive") return;
    new MutationObserver((records) => {
      for (const r of records)
        if (r.target.closest?.("#app") || r.target.id === "app")
          window.__removed += r.removedNodes.length + r.addedNodes.length;
    }).observe(document, { childList: true, subtree: true });
  });
};

// Asks the server for a WebSocket as a page of `origin` does, and gives the
// status of the answer.
function webSocketStatus(origin) {
  return new Promise((resolve, reject) => {
    const req = request({
      port: SSR_PORT,
      path: "/live/own",
      headers: {
        origin,
        connection: "Upgrade",
        upgrade: "websocket",
        "sec-websocket-version": "13",
        "sec-websocket-key": "AAAAAAAAAAAAAAAAAAAAAA==",
      },
    });
    req.on("upgrade", (res, socket) => (socket.destroy(), resolve(res.statusCode)));
    req.on("response", (res) => (res.resume(), resolve(res.statusCode)));
    req.on("error", reject);
    req.end();
  });
}

async function countText(page) {
  await page.waitForFunction(() => document.querySelector(".count"));
  return (await page.locator(".count").textContent()).trim();
}

async function clickAndRead(page, name, expected) {
  await page.getByRole("button", { name }).click();
  await page.waitForFunction(
    (text) => document.querySelector(".count")?.textContent.trim() === text,
    expected,
    { timeout: 3000 },
  ).catch(() => {});
  return countText(page);
}

try {
  await waitForServer(`http://localhost:${SSR_PORT}/spa`);
  const browser = await chromium.launch();
  const errors = [];

  // CSR: the server sends an empty #app. The browser renders all.
  const csrHtml = await (await fetch(`http://localhost:${SSR_PORT}/spa`)).text();
  check(csrHtml.includes('<div id="app"></div>'), "CSR: the HTML has an empty #app");
  const csr = await browser.newPage();
  csr.on("pageerror", (e) => errors.push(e.message));
  await csr.goto(`http://localhost:${SSR_PORT}/spa`);
  check((await countText(csr)) === "Count: 0", "CSR: the browser renders Count: 0");
  check((await clickAndRead(csr, "+1", "Count: 1")) === "Count: 1", "CSR: +1 gives Count: 1");

  // SSR: the server renders the count from the request.
  const ssrHtml = await (await fetch(`http://localhost:${SSR_PORT}/?start=5`)).text();
  check(ssrHtml.includes("Count: 5"), "SSR: the HTML has Count: 5 before JavaScript");
  check(ssrHtml.includes('{"count":5,"swapped":false}'), "SSR: the HTML has the model as JSON");
  const ssr = await browser.newPage();
  ssr.on("pageerror", (e) => errors.push(e.message));
  await ssr.addInitScript(watchRemovals);
  await ssr.goto(`http://localhost:${SSR_PORT}/?start=5`);
  check((await countText(ssr)) === "Count: 5", "SSR: the page shows Count: 5");
  await ssr.evaluate(() => customElements.whenDefined("gleamfc-clicker"));
  await ssr.waitForTimeout(200);
  const ssrChanges = await ssr.evaluate(() => window.__removed);
  check(ssrChanges === 0, `SSR: hydration changed no node in #app (${ssrChanges})`);
  check((await clickAndRead(ssr, "+1", "Count: 6")) === "Count: 6", "SSR: hydrated, +1 gives Count: 6");

  // SSG: a static file, made at build time.
  const ssgHtml = await (await fetch(`http://localhost:${SSG_PORT}/ten/`)).text();
  check(ssgHtml.includes("Count: 10") && ssgHtml.includes("Double digits!"), "SSG: the file has Count: 10 and the badge");
  const ssg = await browser.newPage();
  ssg.on("pageerror", (e) => errors.push(e.message));
  await ssg.addInitScript(watchRemovals);
  await ssg.goto(`http://localhost:${SSG_PORT}/ten/`);
  await ssg.evaluate(() => customElements.whenDefined("gleamfc-clicker"));
  await ssg.waitForTimeout(200);
  const ssgChanges = await ssg.evaluate(() => window.__removed);
  check(ssgChanges === 0, `SSG: hydration changed no node in #app (${ssgChanges})`);
  check((await clickAndRead(ssg, "-1", "Count: 9")) === "Count: 9", "SSG: hydrated, -1 gives Count: 9");
  check((await ssg.locator(".badge").count()) === 0, "SSG: the badge goes away below 10");

  // A component with local state: the clicker, a Lustre custom element.
  check(ssrHtml.includes('<template shadowrootmode="open">'), "component: SSR renders a declarative shadow root");
  check(/Local clicks: 3/.test(ssrHtml), "component: SSR renders the start attribute");
  check(/Local clicks: 3/.test(ssgHtml), "component: SSG renders it too");

  // Hold back the client script, so that we can look at the page before
  // JavaScript runs and mark the server-rendered button.
  const comp = await browser.newPage();
  comp.on("pageerror", (e) => errors.push(e.message));
  let release;
  const held = new Promise((r) => (release = r));
  await comp.route("**/js/client/client.mjs", async (route) => {
    await held;
    await route.continue();
  });
  await comp.goto(`http://localhost:${SSR_PORT}/?start=5`, { waitUntil: "commit" });
  await comp.waitForFunction(() => document.querySelector("gleamfc-clicker")?.shadowRoot?.querySelector("button"));
  const shadowButton = () => document.querySelector("gleamfc-clicker").shadowRoot.querySelector("button");
  const preStyle = await comp.evaluate(
    (f) => getComputedStyle(eval(f)()).backgroundColor,
    `(${shadowButton})`,
  );
  check(preStyle === "rgb(239, 231, 251)", "component: styled before JavaScript runs");
  await comp.evaluate((f) => { eval(f)().__server = true; }, `(${shadowButton})`);
  release();
  // Wait until the client defines the custom element and Lustre hydrates it.
  await comp.evaluate(() => customElements.whenDefined("gleamfc-clicker"));
  await comp.waitForTimeout(100);
  const clicker = comp.locator("gleamfc-clicker button").first();
  await clicker.click();
  await comp.waitForFunction(
    (f) => eval(f)().textContent.includes("Local clicks: 4"),
    `(${shadowButton})`,
    { timeout: 3000 },
  ).catch(() => {});
  check((await clicker.textContent()).includes("Local clicks: 4"), "component: hydrated, a click gives 4");
  check(await comp.evaluate((f) => eval(f)().__server === true, `(${shadowButton})`), "component: hydration kept the server button");
  check((await clickAndRead(comp, "+1", "Count: 6")) === "Count: 6", "component: the app count changes alone");
  check((await clicker.textContent()).includes("Local clicks: 4"), "component: local state stays after the parent renders");

  // A keyed list: {#each ... as name (name)}. Each clicker must keep its
  // element and its local state when the order of the list changes.
  const keyedA = comp.locator("#clicker-a button");
  await keyedA.click();
  await keyedA.click();
  await comp.waitForFunction(
    () => document.getElementById("clicker-a").shadowRoot.textContent.includes("Local clicks: 2"),
    null,
    { timeout: 3000 },
  ).catch(() => {});
  await comp.evaluate(() => { document.getElementById("clicker-a").__mark = "a"; });
  await comp.getByRole("button", { name: "Swap a and b" }).click();
  await comp.waitForFunction(() => document.querySelector(".pair li")?.textContent.startsWith("b"), null, { timeout: 3000 }).catch(() => {});
  const order = await comp.evaluate(() => [...document.querySelectorAll(".pair gleamfc-clicker")].map((e) => e.id).join(","));
  check(order === "clicker-b,clicker-a", `keyed: the swap changes the order (${order})`);
  check(await comp.evaluate(() => document.getElementById("clicker-a").__mark === "a"), "keyed: clicker a is the same element after the swap");
  check((await keyedA.textContent()).includes("Local clicks: 2"), "keyed: clicker a keeps its 2 clicks after the swap");
  check((await comp.locator("#clicker-b button").textContent()).includes("Local clicks: 0"), "keyed: clicker b keeps its 0 clicks after the swap");

  // CSR: the browser renders the component in its shadow root.
  const csrClicker = csr.locator("gleamfc-clicker button").first();
  await csrClicker.click();
  await csr.waitForFunction(() => document.querySelector("gleamfc-clicker").shadowRoot.textContent.includes("Local clicks: 4"), null, { timeout: 3000 }).catch(() => {});
  check((await csrClicker.textContent()).includes("Local clicks: 4"), "component: CSR renders and reacts");

  // Server components: the state of the clicker is on the server.
  const liveHtml = await (await fetch(`http://localhost:${SSR_PORT}/live`)).text();
  check(liveHtml.includes("Local clicks: 3"), "live: the HTML has the component before the browser connects");
  const openLive = async () => {
    const page = await browser.newPage();
    page.on("pageerror", (e) => errors.push(e.message));
    page.requests = [];
    page.on("request", (r) => page.requests.push(new URL(r.url()).pathname));
    await page.goto(`http://localhost:${SSR_PORT}/live`);
    await page.locator("#shared button").waitFor();
    return page;
  };
  const shows = async (page, id, count) => {
    const button = page.locator(`#${id} button`, { hasText: new RegExp(`Local clicks: ${count}$`) });
    return button.waitFor({ timeout: 3000 }).then(() => true, () => false);
  };
  const live = await openLive();
  const other = await openLive();
  check(await shows(live, "own", 3), "live: the component gets its start attribute from the browser");
  await live.locator("#own button").click();
  check(await shows(live, "own", 4), "live: a click changes the component on the server");
  check(await shows(other, "own", 3), "live: another visitor has a different component");
  await live.locator("#shared button").click();
  await live.locator("#shared button").click();
  check(await shows(live, "shared", 2), "live: two clicks change the shared component");
  check(await shows(other, "shared", 2), "live: the other window shows the change");
  await live.close();
  await other.close();
  const later = await openLive();
  check(await shows(later, "shared", 2), "live: the shared component stays after all windows close");
  check(!later.requests.some((path) => path.startsWith("/js/")), "live: the browser does not load the compiled app");
  const liveStyle = await later.locator("#shared button").evaluate((n) => getComputedStyle(n).backgroundColor);
  check(liveStyle === "rgb(239, 231, 251)", "live: the scoped CSS applies in the component");
  check((await webSocketStatus(`http://localhost:${SSR_PORT}`)) === 101, "live: a page of this server can connect");
  check((await webSocketStatus("http://example.com")) === 403, "live: a page of another site cannot connect");

  const background = await ssg.locator(".counter").evaluate((n) => getComputedStyle(n).backgroundColor);
  check(background === "rgb(244, 246, 251)", "the scoped CSS applies");
  check(errors.length === 0, `no page errors ${errors.join("; ")}`);
  await browser.close();
} catch (error) {
  console.error(error);
  failed = true;
} finally {
  try { process.kill(-server.pid); } catch {}
  statics.close();
}
process.exit(failed ? 1 : 0);
