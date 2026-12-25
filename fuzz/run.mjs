// Compares random components with plain HTML and CSS. See README.md.
//
//   node run.mjs [--seed=NUMBER] [--count=NUMBER] [--only=CHECK]
import { mkdirSync, writeFileSync } from "node:fs";
import { inBrowser } from "./browser.mjs";
import { edit } from "./editor.mjs";
import { boxSource } from "./expressions.mjs";
import { markup, mistakeMark } from "./markup.mjs";
import { build, componentFile, run } from "./project.mjs";
import { below, chance, pick, start, times } from "./random.mjs";
import { styles } from "./styles.mjs";

const options = Object.fromEntries(
  process.argv.slice(2).map((argument) => argument.replace(/^--/, "").split("=")),
);
const seed = Number(options.seed ?? Math.floor(Math.random() * 1e6));
const count = Number(options.count ?? 200);

/** Each case has its own seed, so `--count` does not change the cases. */
const cases = (make) =>
  times(count, (index) => {
    start(seed * 100003 + index);
    return make(index);
  });

const isSame = (a, b) => a.message === b.message && a.line === b.line && a.column === b.column;

const withStyles = (component) => ({ ...component, css: styles(component.html) });

/** The HTML of each component, from Node.js as the server. */
async function serverHtml(project) {
  const main = await project.load("fuzz/main.mjs");
  return main.views().toArray().map((view) => main.html(view));
}

const checks = {
  /** The page from the server, in the browser, and after hydration. */
  async markup() {
    const all = cases((index) => ({
      ...markup({ calls: true, inlineStyles: true, events: true }),
      isLocal: index % 3 === 2,
    }));
    const project = await build("markup", all);
    const server = await serverHtml(project);
    const [{ problems, clicks }, erlang] = await Promise.all([
      inBrowser(project.root, "compareMarkup", [all, server]),
      run("gleam", ["run", "--no-print-progress", "--target", "erlang", "-m", "main"], project.root),
    ]);
    const other = erlang.out.split("\u0001\n");
    if (erlang.code !== 0) problems.push({ index: null, message: `Erlang: ${erlang.all.slice(-500)}` });
    server.forEach((html, index) => {
      if (erlang.code === 0 && html !== other[index]) {
        problems.push({ index, message: "Erlang and JavaScript give different HTML" });
      }
    });
    // The formatter does not change the generated modules.
    for (const command of ["format", "check"]) {
      const { code, all } = await run("gleam", ["run", "-m", "gleamfc", "--", command], project.root);
      if (code !== 0) problems.push({ index: null, message: `gleamfc ${command}: ${all.slice(-500)}` });
    }
    return { problems, summary: `${count} components and ${clicks} messages from clicks` };
  },

  /** The computed styles, and the warnings about unused selectors. */
  async styles() {
    const all = cases(() => withStyles(markup({})));
    const project = await build("styles", all);
    const parts = project.read("priv/static/gleamfc.css").split(/^\/\* src\/fuzz\/c_(\d+)\.gleamfc \*\/$/m);
    const scoped = all.map((_, index) => parts[parts.indexOf(String(index), 1) + 1] ?? "");
    const unused = all.map(() => []);
    const warning = /c_(\d+)\.gleamfc:\d+:\d+: warning: No element in this file matches the selector (.*)\. For an/g;
    for (const [, index, selector] of project.log.matchAll(warning)) {
      // The browser cannot read a selector that needs its outer rule.
      if (!/&|^[>+~]/.test(selector)) unused[index].push(selector);
    }
    const { problems } = await inBrowser(project.root, "compareStyles", [
      all, await serverHtml(project), scoped, unused,
    ]);
    return { problems, summary: `${count} components and ${unused.flat().length} warnings` };
  },

  /** The position of an error in the component file. */
  async positions() {
    const all = cases(() => markup({ calls: true, inlineStyles: true, marks: true }));
    const project = await build("positions", all);
    const [compiler, sourcemap, prelude] = await Promise.all([
      project.load("gleamfc/gleamfc/compiler.mjs"),
      project.load("gleamfc/gleamfc/sourcemap.mjs"),
      project.load("prelude.mjs"),
    ]);
    const characters = new Intl.Segmenter("en");
    const position = (text, index) => {
      const lines = text.slice(0, index).split("\n");
      return [lines.length, [...characters.segment(lines.at(-1))].length + 1];
    };
    const components = (name) =>
      name === "fuzz/box" ? prelude.Result$Ok(boxSource) : prelude.Result$Error(undefined);
    const problems = [];
    let marks = 0;
    all.forEach((one, index) => {
      const source = componentFile(one, index);
      const module = project.read(`src/fuzz/c_${index}.gleam`);
      const output = compiler.compile_in_project(source, "x", `fuzz/c_${index}`, components)[0];
      const map = sourcemap.new$(module, source, output.script, output.views);
      for (const { 0: mark, index: place } of source.matchAll(/~\d+~/g)) {
        marks += 1;
        const want = position(source, place);
        const found = sourcemap.lookup(map, ...position(module, module.indexOf(mark)));
        const got = found.isOk() ? found[0] : ["no position"];
        if (String([...got]) !== String(want)) {
          problems.push({ index, message: `${mark} is at ${want.join(":")}, not at ${[...got].join(":")}` });
        }
      }
    });
    return { problems, summary: `${marks} positions` };
  },

  /** Files with errors: the compiler must not crash and must give a position. */
  async broken() {
    const root = new URL("..", import.meta.url).pathname;
    const { code, all } = await run("gleam", ["build"], root);
    if (code !== 0) throw new Error(all);
    const compiler = await import(`${root}build/dev/javascript/gleamfc/gleamfc/compiler.mjs`);
    const files = cases((index) => componentFile(withStyles(markup({ calls: true })), index));
    mkdirSync(new URL("build/broken/", import.meta.url), { recursive: true });
    const input = new URL("build/broken/input.gleamfc", import.meta.url);
    const problems = [];
    const runs = count * 25;
    for (let index = 0; index < runs; index++) {
      const source = damage(pick(files));
      // If the compiler does not stop, this file has the reason.
      writeFileSync(input, source);
      const keep = (message) => {
        const name = `build/broken/${problems.length}.gleamfc`;
        writeFileSync(new URL(name, import.meta.url), source);
        problems.push({ index: null, message: `${message}. See ${name}` });
      };
      const before = performance.now();
      try {
        const result = compiler.compile(source, "x", "x");
        const lines = source.replaceAll("\r\n", "\n").split("\n");
        const errors = result.isOk() ? [] : compiler.errors(source, result[0]).toArray();
        if (!result.isOk() && !errors.some((error) => isSame(error, result[0]))) {
          keep("the first error is not in the list of all errors");
        }
        for (const { line, column, message } of errors) {
          if (!(line >= 1 && column >= 1 && column <= lines[line - 1]?.length + 1)) {
            keep(`the position ${line}:${column} is not in the file: ${message}`);
          }
        }
      } catch (error) {
        keep(`the compiler crashes: ${error.message}`);
      }
      if (performance.now() - before > 2000) keep("the compiler needs more than 2 seconds");
    }
    return { problems, summary: `${runs} files with errors` };
  },

  /** Files with known errors: the compiler must report these and no others. */
  async errors() {
    const root = new URL("..", import.meta.url).pathname;
    const { code, all } = await run("gleam", ["build"], root);
    if (code !== 0) throw new Error(all);
    const compiler = await import(`${root}build/dev/javascript/gleamfc/gleamfc/compiler.mjs`);
    const problems = [];
    const characters = new Intl.Segmenter("en");
    let expected = 0;
    mkdirSync(new URL("build/errors/", import.meta.url), { recursive: true });
    for (let index = 0; index < count * 5; index++) {
      start(seed * 100003 + index);
      const marked = componentFile(markup({ calls: true, mistakes: true }), index);
      const pieces = marked.split(mistakeMark);
      const source = pieces.join("");
      const want = pieces.slice(0, -1).map((_, last) => {
        const lines = pieces.slice(0, last + 1).join("").split("\n");
        return `${lines.length}:${[...characters.segment(lines.at(-1))].length + 1}`;
      });
      expected += want.length;
      const result = compiler.compile(source, "x", "x");
      const errors = result.isOk() ? [] : compiler.errors(source, result[0]).toArray();
      const got = errors.map(({ line, column }) => `${line}:${column}`);
      const extra = errors.filter((_, place) => !want.includes(got[place]));
      const missing = want.filter((place) => !got.includes(place));
      if (extra.length + missing.length > 0) {
        const name = `build/errors/${problems.length}.gleamfc`;
        writeFileSync(new URL(name, import.meta.url), source);
        const first = extra[0];
        const message = first
          ? `a false error at ${first.line}:${first.column}: ${first.message}`
          : `no error at ${missing[0]}`;
        problems.push({ index: null, message: `${message}. See ${name}` });
      }
    }
    return { problems, summary: `${expected} errors in ${count * 5} files` };
  },

  /** The language server, during random edits of one example. */
  async editor() {
    start(seed);
    const name = pick(["counter", "habits", "timer"]);
    const { problems, answers } = await edit(name, count);
    return { problems, summary: `${count} edits in ${name} and ${answers} answers` };
  },
};

const pieces = [
  "{", "}", "<", ">", '"', "'", "{#if ", "{/if}", "{:else}", "{#each x as ", "{/each}", "{#slot a}", "{/slot}",
  "{@let ", "{@render ", "<!--", "-->", "</", "/>", "<script>", "</script>", "<style>", "</style>", "/*", "*/",
  "\\", "(", ")", "[", "]", ":", ";", ",", "&", "&#99999999;", "&#xD800;", "&#0;", "@media", "=", ".", "\n",
  "\r\n", "\u0000", "\u{1F44D}\u{1F3FD}", "\u200d", "\t", "<pre>", "<a.view>", ":global(", "@keyframes ", "//",
  "{//", "|", "<svg>", "args='a: Int = '",
];

/** Makes one to four random changes in a component file. */
function damage(file) {
  // Without the script, the changes are in the markup and the styles.
  let text = chance(0.7) ? file.slice(file.indexOf("</script>") + 9) : file;
  for (let changes = 1 + below(4); changes > 0; changes--) {
    const [place, length] = [below(text.length), below(40)];
    const [before, after] = [text.slice(0, place), text.slice(place)];
    text = pick([
      () => before + after.slice(length),
      () => before + pick(pieces) + after,
      () => before + after.slice(0, length) + after,
      () => (chance(0.25) ? before : text),
    ])();
  }
  return text;
}

if (options.only) {
  if (!checks[options.only]) throw new Error(`Unknown check: ${options.only}`);
  const { problems, summary } = await checks[options.only]();
  console.log(`${problems.length === 0 ? "ok" : "FAIL"}: ${options.only}: ${summary}`);
  for (const { index, message } of problems.slice(0, 10)) {
    const file = index === null ? "" : `fuzz/build/${options.only}/src/fuzz/c_${index}.gleamfc: `;
    console.log(`  ${file}${message}`);
  }
  if (problems.length > 10) console.log(`  … and ${problems.length - 10} more`);
  process.exit(problems.length === 0 ? 0 : 1);
}

// Each check has its own process, so they run at the same time.
console.log(`seed ${seed}, ${count} components for each check`);
const results = await Promise.all(
  Object.keys(checks).map(async (name) => {
    const args = [...process.execArgv, "run.mjs", `--seed=${seed}`, `--count=${count}`, `--only=${name}`];
    const { code, all } = await run(process.execPath, args, new URL(".", import.meta.url).pathname);
    console.log(all.trimEnd());
    return code;
  }),
);
process.exit(results.every((code) => code === 0) ? 0 : 1);
