// Writes random components into a Gleam project in `build/` and compiles it.
import { spawn } from "node:child_process";
import { cpSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { relative } from "node:path";
import { fileURLToPath } from "node:url";
import { boxSource, script } from "./expressions.mjs";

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

/**
 * Gives a project the packages of an example. With the manifest and the
 * downloads, Gleam sends no requests to Hex, which limits them.
 */
export function usePackages(example, to, name = example) {
  const from = new URL(`../examples/${example}/`, import.meta.url);
  mkdirSync(to, { recursive: true });
  for (const file of ["gleam.toml", "manifest.toml"]) {
    const text = readFileSync(new URL(file, from), "utf8").replaceAll('"../.."', JSON.stringify(pathToGleamfc(to)));
    writeFileSync(new URL(file, to), text.replace(/^name = .*$/m, `name = "${name}"`));
  }
  const packages = new URL("build/packages", from);
  if (!existsSync(packages)) return;
  cpSync(packages, new URL("build/packages", to), { recursive: true, force: true, verbatimSymlinks: true });
}

const pathToGleamfc = (project) => relative(fileURLToPath(project), fileURLToPath(new URL("..", import.meta.url)));

/** Writes and compiles the project. It gives an error if the compiler does. */
export async function build(name, cases) {
  const folder = new URL(`build/${name}/`, import.meta.url);
  const root = fileURLToPath(folder);
  rmSync(`${root}src`, { recursive: true, force: true });
  mkdirSync(`${root}src/fuzz`, { recursive: true });
  usePackages("timer", folder, "fuzz");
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
