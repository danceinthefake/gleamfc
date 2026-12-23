// Runs a function of `page.mjs` in Chromium.
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { chromium } from "playwright";

/** Calls `name` in the page. `root` is the directory of the Gleam project. */
export async function inBrowser(root, name, args) {
  const server = createServer(async (request, response) => {
    if (request.url === "/") {
      response.writeHead(200, { "content-type": "text/html; charset=utf-8" });
      return response.end("<!doctype html><title>gleamfc</title><body></body>");
    }
    const file = request.url === "/page.mjs" ? new URL("page.mjs", import.meta.url) : root + request.url;
    try {
      const content = await readFile(file);
      response.writeHead(200, { "content-type": "text/javascript; charset=utf-8" }).end(content);
    } catch {
      response.writeHead(404).end();
    }
  });
  await new Promise((resolve) => server.listen(0, resolve));
  const browser = await chromium.launch(
    process.env.PW_CHROME ? { executablePath: process.env.PW_CHROME } : {},
  );
  try {
    const page = await browser.newPage();
    const errors = [];
    page.on("pageerror", (error) => errors.push({ index: null, message: `error in the page: ${error.message}` }));
    await page.goto(`http://localhost:${server.address().port}/`);
    const result = await page.evaluate(
      async ([name, args]) => (await import("/page.mjs"))[name](...args),
      [name, args],
    );
    return { ...result, problems: [...errors, ...result.problems] };
  } finally {
    await browser.close();
    server.close();
  }
}
