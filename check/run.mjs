// Runs all checks of the repository in a clean copy. See "Proof" in
// docs/how-it-works.md.
import { spawn, spawnSync } from "node:child_process";
import { appendFileSync, copyFileSync, cpSync, existsSync, mkdirSync, readFileSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { cpus, homedir, userInfo } from "node:os";
import { dirname, extname, join, normalize } from "node:path";
import { setTimeout as wait } from "node:timers/promises";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("..", import.meta.url));
const work = join(root, "build/check");
const copy = join(work, "copy");
const logs = join(work, "logs");
const option = (name) => process.argv.find((arg) => arg.startsWith(`--${name}=`))?.slice(name.length + 3);
const gleamfc = "gleam run --no-print-progress -m gleamfc --";
/** The time limit for one command, in minutes. */
const limit = 6;

// JOBS

/** Each job has a name and a function. The jobs in `together` run at the same time. */
const together = {
  // The longest job comes first.
  // The seed stays the same if Hex refuses a request and the check starts again.
  fuzz: (job) => job.browser(`run.mjs --seed=${Math.floor(Math.random() * 1_000_000)}`, "fuzz"),
  private: noPrivateText,
  async documents(job) {
    fullLinks(job);
    if (spawnSync("docgraph", ["--version"]).error) return job.skip("docgraph is not installed");
    // In the repository, docgraph reads no ignored files.
    await job.run("docgraph check .", root);
  },
  async unit(job) {
    await job.run("gleam format --check src test");
    await job.run("gleam test");
    await job.run("gleam test --target erlang");
  },
  snippets: (job) => job.run("node check/snippets.mjs"),
  oldest: oldestPackages,
  common: commonPackages,
  async counter(job) {
    await example(job, "counter");
    // These tests use the build of the counter.
    await job.run("npm test", "editors/test");
  },
  habits: (job) => example(job, "habits"),
  timer: (job) => example(job, "timer"),
  tracker: (job) => example(job, "tracker"),
  async chat(job) {
    await project(job, "examples/chat");
    await job.run("gleam test", "examples/chat");
    await job.browser("e2e.mjs", "examples/chat");
  },
  async fullstack(job) {
    await project(job, "examples/fullstack/shared");
    for (const part of ["client", "server"]) await job.run("gleam format --check src", `examples/fullstack/${part}`);
    await job.run("gleam build", "examples/fullstack/client");
    await job.run("gleam run -m ssg", "examples/fullstack/server");
    await job.browser("e2e.mjs", "examples/fullstack");
  },
};

/** These jobs need almost all requests that Hex permits, and they measure the time. */
const alone = {
  tutorial: (job) => job.browser("tutorial.mjs", "quickstart"),
  pages: (job) => job.browser("pages.mjs", "quickstart"),
  quickstart: (job) => job.browser("run.mjs", "quickstart"),
  "quickstart-erlang": (job) => job.browser("run.mjs --target=erlang", "quickstart"),
};

/** The committed modules must be current, so `check` is before `compile`. */
async function project(job, path) {
  await job.run(`${gleamfc} check`, path);
  await job.run(`${gleamfc} format --check`, path);
  await job.run("gleam format --check src", path);
  await job.run(`${gleamfc} compile`, path);
}

async function example(job, name) {
  const path = `examples/${name}`;
  await project(job, path);
  await job.run("gleam test", path);
  const server = await serve(join(copy, path));
  try {
    await job.browser("browser_test.mjs", path, { URL: `http://localhost:${server.address().port}/` });
  } finally {
    server.close();
    server.closeAllConnections();
  }
}

/** gleamfc must also work with the oldest packages that `gleam.toml` permits. */
async function oldestPackages(job) {
  await withPackages(job, "oldest", (packages) => packages.replace(/">= ([\d.]+) and < [\d.]+"/g, '"$1"'));
}

/** `string.drop_start` of this version counts bytes on JavaScript, and many projects still have it. */
async function commonPackages(job) {
  await withPackages(job, "common", (packages) => packages.replace(/(gleam_stdlib = )"[^"]*"/, '$1"1.1.0"'));
}

async function withPackages(job, name, change) {
  const path = join(work, name);
  mkdirSync(path, { recursive: true });
  for (const folder of ["src", "test", "docs"]) cpSync(join(copy, folder), join(path, folder), { recursive: true });
  const [before, after] = readFileSync(join(copy, "gleam.toml"), "utf8").split("[dependencies]");
  const [packages, rest] = after.split("[dev_dependencies]");
  writeFileSync(join(path, "gleam.toml"), `${before}[dependencies]${change(packages)}[dev_dependencies]${rest}`);
  await job.run("gleam test", path);
}

/** Finds the name, the email address, or the home directory of the user in the files. */
async function noPrivateText(job) {
  const email = spawnSync("git", ["config", "user.email"], { cwd: root, encoding: "utf8" }).stdout.trim();
  const texts = [homedir(), userInfo().username, email].filter((text) => text.length > 3).map((text) => text.toLowerCase());
  for (const file of files()) {
    const lines = readFileSync(join(root, file), "utf8").toLowerCase().split("\n");
    lines.forEach((line, index) => {
      const isPrivate = texts.some((text) => line.includes(text)) || /\/(home|users)\/\w/.test(line);
      if (isPrivate) job.fail(`${file}:${index + 1} has personal information`);
    });
  }
}

/** The README is also on Hex, so it has full links to this repository. docgraph reads only their anchors. */
function fullLinks(job) {
  const [, user, repo] = readFileSync(join(root, "gleam.toml"), "utf8").match(/user = "(.+?)", repo = "(.+?)"/);
  const link = new RegExp(`(?:github\\.com/${user}/${repo}/(?:blob|tree)|githubusercontent\\.com/${user}/${repo})/main/([^)#"\\s]+)(?:#([\\w-]+))?`, "g");
  for (const file of files().filter((file) => file.endsWith(".md"))) {
    const text = readFileSync(join(root, file), "utf8");
    for (const [url, path, anchor] of text.matchAll(link)) {
      const target = join(root, path);
      // blessing-perf: allow there are only some links with an anchor
      const isCorrect = existsSync(target) && (!anchor || readFileSync(target, "utf8").includes(`<a id="${anchor}"></a>`));
      if (!isCorrect) job.fail(`${file} has a wrong link: ${url}`);
    }
    if (file === "README.md" && /\]\((?!https?:|#)/.test(text)) job.fail("README.md has a link that is not complete, so it does not work on Hex");
  }
}

// RUNNING

const processes = new Set();
const failures = [];

function makeJob(name) {
  const log = join(logs, `${name}.log`);
  const write = (text) => appendFileSync(log, text);
  let isSkipped = false;
  const job = {
    fail(message) {
      write(`${message}\n`);
      failures.push({ name, message });
    },
    skip(reason) {
      isSkipped = true;
      console.log(`skip ${name}: ${reason}`);
    },
    async run(command, path = "", env = {}) {
      const cwd = path.startsWith("/") ? path : join(copy, path);
      for (let attempt = 1; ; attempt++) {
        write(`\n$ ${command}\n`);
        const { code, output } = await start(command, cwd, env, write);
        if (code === 0) return;
        if (attempt < 4 && output.includes("rate limit for the Hex API")) {
          write("Wait one minute for Hex.\n");
          await wait(61_000);
          continue;
        }
        const reason = code === null ? `needs more than ${limit} minutes` : `has the exit code ${code}`;
        const message = `"${command}" ${reason}`;
        job.fail(message);
        throw new Error(message);
      }
    },
    /** Runs a program that uses Playwright. */
    async browser(command, path, env = {}) {
      await job.run(`node ${command}`, path, { ...env, NODE_OPTIONS: process.env.CHECK_NODE_OPTIONS ?? "" });
    },
  };
  return { job, log, isSkipped: () => isSkipped };
}

function start(command, cwd, env, write) {
  const [program, ...args] = command.split(" ");
  return new Promise((done) => {
    // A command can start a server, so it has its own process group.
    const child = spawn(program, args, { cwd, env: { ...process.env, ...env }, detached: true });
    processes.add(child);
    let output = "";
    let isLate = false;
    const timer = setTimeout(() => {
      isLate = true;
      stop(child);
    }, limit * 60_000);
    for (const stream of [child.stdout, child.stderr]) {
      stream.on("data", (data) => {
        output += data;
        write(String(data));
      });
    }
    const end = (code) => {
      clearTimeout(timer);
      processes.delete(child);
      done({ code: isLate ? null : code, output });
    };
    child.on("error", (error) => {
      write(`${error.message}\n`);
      end(127);
    });
    child.on("close", (code) => end(code ?? 1));
  });
}

function stop(child) {
  try {
    process.kill(-child.pid, "SIGKILL");
  } catch {
    // The process is already gone.
  }
}

async function runJob([name, body]) {
  const { job, log, isSkipped } = makeJob(name);
  const from = Date.now();
  const before = failures.length;
  await body(job).catch((error) => {
    if (!failures.some((failure) => failure.name === name)) job.fail(error.message);
  });
  if (isSkipped()) return;
  const seconds = Math.round((Date.now() - from) / 1000);
  const own = failures.slice(before).filter((failure) => failure.name === name);
  if (own.length === 0) return console.log(`ok   ${name} (${seconds} s)`);
  console.log(`FAIL ${name} (${seconds} s)`);
  for (const { message } of own) console.log(`     ${message}`);
  console.log(readFileSync(log, "utf8").trimEnd().split("\n").slice(-20).map((line) => `     | ${line}`).join("\n"));
  console.log(`     All text: ${log.slice(root.length)}`);
}

/** Runs the jobs with a number of them at the same time. */
async function runAll(jobs, count) {
  const next = [...jobs];
  const worker = async () => {
    while (next.length) await runJob(next.shift());
  };
  await Promise.all(Array.from({ length: count }, worker));
}

// FILES

/** The files of the repository, also new ones. */
function files() {
  const list = spawnSync("git", ["ls-files", "-co", "--exclude-standard"], { cwd: root, encoding: "utf8" });
  return list.stdout.trim().split("\n").filter((file) => statSync(join(root, file), { throwIfNoEntry: false })?.isFile());
}

/**
 * Makes the copy. It gets only two things that git ignores: the downloaded
 * packages of Gleam, because Hex limits the requests, and those of npm.
 */
async function makeCopy() {
  rmSync(work, { recursive: true, force: true });
  mkdirSync(logs, { recursive: true });
  const all = files();
  for (const file of all) {
    mkdirSync(dirname(join(copy, file)), { recursive: true });
    copyFileSync(join(root, file), join(copy, file));
  }
  for (const file of all) {
    const directory = dirname(file);
    const packages = join(directory, file.endsWith("gleam.toml") ? "build/packages" : "node_modules");
    if (file.endsWith("gleam.toml") && existsSync(join(root, packages))) {
      cpSync(join(root, packages), join(copy, packages), { recursive: true, verbatimSymlinks: true });
    }
    if (!file.endsWith("package.json") || directory === "editors/vscode") continue;
    if (existsSync(join(root, packages))) symlinkSync(join(root, packages), join(copy, packages));
    else await makeJob("npm").job.run("npm install --no-audit --no-fund", directory);
  }
}

/** A small static file server. */
function serve(directory) {
  const types = { ".html": "text/html", ".css": "text/css", ".mjs": "text/javascript", ".json": "application/json" };
  const server = createServer((request, response) => {
    const path = normalize(decodeURIComponent(new URL(request.url, "http://localhost").pathname));
    try {
      const body = readFileSync(join(directory, path.endsWith("/") ? `${path}index.html` : path));
      response.writeHead(200, { "content-type": types[extname(path) || ".html"] ?? "application/octet-stream" }).end(body);
    } catch {
      response.writeHead(404).end("Not found");
    }
  });
  return new Promise((done) => server.listen(0, () => done(server)));
}

// START

const all = { ...together, ...alone };
const only = option("only")?.split(",");
const unknown = only?.filter((name) => !all[name]) ?? [];
if (unknown.length) {
  console.error(`Unknown check: ${unknown.join(", ")}. Use ${Object.keys(all).join(", ")}.`);
  process.exit(1);
}
const isQuick = process.argv.includes("--quick");
const selected = (jobs) => Object.entries(jobs).filter(([name]) => !only || only.includes(name));

for (const signal of ["SIGINT", "SIGTERM"]) {
  process.on(signal, () => {
    processes.forEach(stop);
    process.exit(1);
  });
}
await makeCopy();
await runAll(selected(together), Math.max(1, Math.min(3, Math.floor(cpus().length / 2))));
if (!isQuick) await runAll(selected(alone), 1);
const names = new Set(failures.map((failure) => failure.name));
console.log(names.size ? `${names.size} checks failed: ${[...names].join(", ")}.` : "All checks passed.");
process.exitCode = names.size ? 1 : 0;
