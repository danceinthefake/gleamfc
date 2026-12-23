// Writes random components into a Gleam project in `build/` and compiles it.
import { spawn } from "node:child_process";
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { boxSource, script } from "./expressions.mjs";

const gleamToml = `name = "fuzz"
target = "javascript"

[dependencies]
gleamfc = { path = "../../.." }
gleam_json = ">= 3.0.0 and < 4.0.0"
gleam_stdlib = ">= 1.0.0 and < 2.0.0"
lustre = ">= 5.8.0 and < 6.0.0"
`;

/** A component with local state sends each message to the page as an event. */
const localScript = `import gleam/json
import lustre/effect.{type Effect}
import lustre/event

pub fn init(_flags: Nil) -> #(Nil, Effect(String)) {
  #(Nil, effect.none())
}

pub fn update(_model: Nil, message: String) -> #(Nil, Effect(String)) {
  #(Nil, event.emit("fuzz", json.string(message)))
}
`;

/** The text of a component file. */
export function componentFile({ source, css, isLocal }, index) {
  // With `args`, the file has a view also if the markup has only a comment.
  const attributes = isLocal ? ` component="fuzz-c-${index}" args="model: Nil"` : ' args=""';
  const style = css ? `<style>\n${css}\n</style>\n` : "";
  return `<script${attributes}>${script}${isLocal ? localScript : ""}</script>\n${source}\n${style}`;
}

/** The module that the page and the server HTML use. */
function indexModule(cases) {
  const views = cases.map(({ isLocal }, index) =>
    isLocal ? `fn() { c_${index}.element([], []) }` : `fn() { c_${index}.view() }`,
  );
  const locals = cases.flatMap(({ isLocal }, index) => (isLocal ? [`c_${index}.register()`] : []));
  return `import gleam/io
import gleam/list
import lustre
import lustre/element.{type Element}
${cases.map((_, index) => `import fuzz/c_${index}`).join("\n")}

pub fn views() -> List(fn() -> Element(String)) {
  [${views.join(", ")}]
}

pub fn html(view: fn() -> Element(String)) -> String {
  element.to_string(view())
}

pub fn register() {
  [${locals.join(", ")}]
}

pub fn start(view: fn() -> Element(String), at: String, log: fn(String) -> Nil) {
  let update = fn(model, message) {
    log(message)
    model
  }
  let app = lustre.simple(fn(_) { Nil }, update, fn(_) { view() })
  let assert Ok(_) = lustre.start(app, at, Nil)
  Nil
}

pub fn main() {
  list.each(views(), fn(view) { io.println(html(view) <> "\\u{1}") })
}
`;
}

/** Runs a program. The result has its exit code and its output. */
export function run(command, args, cwd) {
  return new Promise((resolve) => {
    const child = spawn(command, args, { cwd });
    let [out, all] = ["", ""];
    child.stdout.setEncoding("utf8").on("data", (text) => ((out += text), (all += text)));
    child.stderr.setEncoding("utf8").on("data", (text) => (all += text));
    child.on("error", (error) => resolve({ code: 127, out, all: error.message }));
    child.on("close", (code) => resolve({ code, out, all: all.replace(/\x1b\[[0-9;]*m/g, "") }));
  });
}

/** Writes and compiles the project. It gives an error if the compiler does. */
export async function build(name, cases) {
  const root = new URL(`build/${name}/`, import.meta.url).pathname;
  rmSync(`${root}src`, { recursive: true, force: true });
  mkdirSync(`${root}src/fuzz`, { recursive: true });
  writeFileSync(`${root}gleam.toml`, gleamToml);
  writeFileSync(`${root}src/fuzz/box.gleamfc`, boxSource);
  writeFileSync(`${root}src/main.gleam`, indexModule(cases));
  cases.forEach((one, index) =>
    writeFileSync(`${root}src/fuzz/c_${index}.gleamfc`, componentFile(one, index)),
  );
  const { code, all } = await run("gleam", ["run", "-m", "gleamfc", "--", "compile"], root);
  if (code !== 0) {
    const start = all.search(/^(\S+: )?error/m);
    const reason = start < 0 ? all.slice(-1500) : all.slice(start, start + 1500);
    console.log(`FAIL: ${name}: the project does not compile\n${reason}`);
    process.exit(1);
  }
  return {
    log: all,
    read: (path) => readFileSync(root + path, "utf8"),
    load: (module) => import(`${root}build/dev/javascript/${module}`),
    root,
  };
}
