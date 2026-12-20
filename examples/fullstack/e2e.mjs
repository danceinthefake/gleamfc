// Browser test for the three rendering modes: CSR, SSR, and SSG.
// It starts the SSR server and a static server for dist/, then uses Chromium.
// Build first: see README.md in this directory.
import { spawn } from "node:child_process";
import { createServer } from "node:http";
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

// Records each element with the class "counter" that the page removes. If
// hydration reuses the server HTML, the page removes none.
const watchRemovals = () => {
  window.__removed = 0;
  new MutationObserver((records) => {
    for (const r of records)
      for (const n of r.removedNodes)
        if (n.nodeType === 1 && (n.matches(".counter") || n.querySelector?.(".counter")))
          window.__removed++;
  }).observe(document, { childList: true, subtree: true });
};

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
  check(ssrHtml.includes('{"count":5}'), "SSR: the HTML has the model as JSON");
  const ssr = await browser.newPage();
  ssr.on("pageerror", (e) => errors.push(e.message));
  await ssr.addInitScript(watchRemovals);
  await ssr.goto(`http://localhost:${SSR_PORT}/?start=5`);
  check((await countText(ssr)) === "Count: 5", "SSR: the page shows Count: 5");
  check((await clickAndRead(ssr, "+1", "Count: 6")) === "Count: 6", "SSR: hydrated, +1 gives Count: 6");
  check((await ssr.evaluate(() => window.__removed)) === 0, "SSR: hydration reused the server HTML");

  // SSG: a static file, made at build time.
  const ssgHtml = await (await fetch(`http://localhost:${SSG_PORT}/ten/`)).text();
  check(ssgHtml.includes("Count: 10") && ssgHtml.includes("Double digits!"), "SSG: the file has Count: 10 and the badge");
  const ssg = await browser.newPage();
  ssg.on("pageerror", (e) => errors.push(e.message));
  await ssg.addInitScript(watchRemovals);
  await ssg.goto(`http://localhost:${SSG_PORT}/ten/`);
  check((await clickAndRead(ssg, "-1", "Count: 9")) === "Count: 9", "SSG: hydrated, -1 gives Count: 9");
  check((await ssg.locator(".badge").count()) === 0, "SSG: the badge goes away below 10");
  check((await ssg.evaluate(() => window.__removed)) === 0, "SSG: hydration reused the static HTML");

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
