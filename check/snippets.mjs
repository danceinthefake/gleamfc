// Compiles the code examples of the documents. See "Proof" in
// docs/how-it-works.md.
//
//   node check/snippets.mjs
//
// Each example becomes a module in build/snippets. The name of the module has
// the document and the line of the example. If the text also shows the generated
// code, the program compares it with the code that gleamfc generates.
import { spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { closed, examples, modules, names, tables } from "./snippets_context.mjs";

const root = fileURLToPath(new URL("..", import.meta.url));
const project = join(root, "build/snippets");
const problems = [];
const comparisons = [];
let compiled = 0;

// DOCUMENTS

/** The Markdown files. The complete check runs in a copy with no git, so this reads the folders. */
function documentsIn(folder) {
  return readdirSync(join(root, folder), { withFileTypes: true }).flatMap((entry) => {
    const path = join(folder, entry.name);
    if (entry.isDirectory()) return /^(\.|build$|node_modules$)/.test(entry.name) ? [] : documentsIn(path);
    return entry.name.endsWith(".md") ? [path] : [];
  });
}

/** The code blocks and the table rows of a document, with the last anchor before each one. */
function read(document) {
  const blocks = [];
  const rows = [];
  let anchor = "";
  let block = null;
  readFileSync(join(root, document), "utf8").split("\n").forEach((line, index) => {
    const fence = line.match(/^( *)```(\w*)$/);
    if (block && fence) {
      blocks.push(block);
      block = null;
    } else if (block) {
      block.code += `${line.slice(block.indent)}\n`;
    } else if (fence) {
      block = { document, anchor, line: index + 2, language: fence[2], indent: fence[1].length, code: "" };
    } else if (line.startsWith("| ")) {
      const cells = line.slice(1, -1).split(" | ").map((cell) => cell.trim());
      rows.push({ document, anchor, line: index + 1, cells: cells.map((text) => ({ text, codes: codes(text) })) });
    }
    anchor = line.match(/^<a id="([^"]+)"/)?.[1] ?? anchor;
  });
  return { blocks: blocks.filter(({ language }) => ["html", "gleam"].includes(language)), rows };
}

const codes = (text) => [...text.matchAll(/`([^`]+)`/g)].map(([, code]) => code);

/** True for markup with a value or an end tag. The name of a tag or of a block, such as `<style>` or `{#each}`, is not an example. */
const isMarkup = (code) => /^<(?!script|style)[a-z.].*(\{|<\/)/.test(code) || /^\{[#@.]\w* .*\}/.test(code);

// COMPONENTS

/** The definitions, the messages, and the imports that the code of an example needs. */
function scriptFor(code, own = {}) {
  const has = (name) => new RegExp(`(?<!\\w|(?<!\\.)\\.)${name}\\b`).test(code);
  const values = Object.entries({ ...names.values, ...own.values }).filter(([name]) => has(name));
  const definitions = values.map(([, definition]) => definition);
  const messages = Object.entries({ ...names.messages, ...own.messages })
    .filter(([name]) => has(name))
    .map(([name, fields]) => `  ${name}${fields}`);
  if (messages.length) definitions.push(`pub type Msg {\n${messages.join("\n")}\n}`);
  const all = `${code}\n${definitions.join("\n")}`;
  const imports = Object.entries({ ...names.imports, ...own.imports })
    .filter(([name]) => new RegExp(`(?<![\\w./])${name}\\b${/^[a-z]/.test(name) ? "\\." : ""}`).test(all))
    .map(([, path]) => `import ${path}`);
  return [...new Set(imports), ...definitions].join("\n");
}

/** A component file with the markup of an example. */
function component(markup, own) {
  const args = own.args ? ` args='${own.args}'` : "";
  return `<script${args}>\n${scriptFor(markup, own)}\n</script>\n${markup}\n`;
}

const moduleOf = ({ document, line }) =>
  `${document.replace(/\.md$/, "").replace(/\W+/g, "_").toLowerCase()}_line_${line}`;

function write(path, content) {
  mkdirSync(dirname(join(project, path)), { recursive: true });
  writeFileSync(join(project, path), content);
  compiled += 1;
}

// COMPARISONS

/** The code with no layout, and with no difference that the documents leave out. */
const plain = (code) =>
  code
    .replace(/\/\/.*$/gm, "")
    .replace(/gleamfc_/g, "")
    .replace(/\s+/g, "")
    .replace(/,([\])}])/g, "$1")
    // The compiler puts braces around an expression, also around one name.
    .replace(/\{([\w.]+)\}/g, "$1");

/** In the documents, `...` is code that the text leaves out. */
function contains(code, expected) {
  const parts = plain(expected).split("...").map((part) => part.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
  return new RegExp(parts.join("[^]*?")).test(plain(code));
}

/** Compares later, because the generated code does not exist yet. */
const compare = (module, expected, { document, line }) =>
  comparisons.push({ path: `src/${module}.gleam`, expected, place: `${document}:${line}` });

// EXAMPLES

function addBlock(block, entry, previous) {
  const extension = entry.kind === "gleam" ? "gleam" : "gleamfc";
  const path = entry.path ?? `src/${moduleOf(block)}.${extension}`;
  const { code } = block;
  if (entry.kind === "generated") {
    const expected = entry.replace ? code.replace(...entry.replace) : code;
    for (const part of expected.split(entry.separator ?? /$/)) compare(previous, part, block);
    return previous;
  }
  const body = `${entry.before ?? ""}${code}${entry.after ?? ""}`;
  const content = {
    file: () => body,
    markup: () => component(body, entry),
    tags: () => component(code.trim().split("\n").map(closed).join("\n"), entry),
    gleam: () => `${scriptFor(body, entry)}\n${body}`,
  };
  write(path, content[entry.kind]());
  return path.replace(/^src\/|\.\w+$/g, "");
}

function addRow(row, table) {
  const result = table(row);
  if (!result) return problems.push(`${row.document}:${row.line}: The table row has no example.`);
  for (const [index, { markup, generated, script, ...own }] of [result].flat().entries()) {
    const module = `${moduleOf(row)}_${index + 1}`;
    write(`src/${module}.gleamfc`, script ?? component(markup, own));
    if (generated) compare(module, generated, row);
  }
}

// START

rmSync(project, { recursive: true, force: true });
// The packages of the timer are sufficient. With its manifest and its downloads,
// Gleam sends no requests to Hex, which limits them.
const timer = join(root, "examples/timer");
write("gleam.toml", readFileSync(join(timer, "gleam.toml"), "utf8").replace(/^name = .*$/m, 'name = "snippets"'));
write("manifest.toml", readFileSync(join(timer, "manifest.toml"), "utf8"));
if (existsSync(join(timer, "build/packages"))) {
  cpSync(join(timer, "build/packages"), join(project, "build/packages"), { recursive: true, verbatimSymlinks: true });
}
for (const [path, content] of Object.entries(modules)) write(path, content);
compiled = 0;

for (const document of documentsIn("")) {
  // The programs in quickstart/ do each step of these documents.
  if (["docs/tutorial.md", "docs/pages.md", "docs/testing.md"].includes(document)) continue;
  const { blocks, rows } = read(document);
  // A copy, because the loop removes the entries that it uses.
  const entries = structuredClone(examples[document] ?? {});
  let previous = "";
  for (const block of blocks) {
    const entry = entries[block.anchor]?.shift();
    if (entry) previous = addBlock(block, entry, previous);
    else problems.push(`${document}:${block.line}: The example has no entry in check/snippets_context.mjs.`);
  }
  for (const [anchor, rest] of Object.entries(entries)) {
    if (rest.length) problems.push(`${document}: The text after the anchor ${anchor} has fewer examples than check/snippets_context.mjs.`);
  }
  for (const [anchor, table] of Object.entries(tables[document] ?? {})) {
    const own = rows.filter((row) => row.anchor === anchor && table.accepts(row));
    if (own.length === 0) problems.push(`${document}: There is no table after the anchor ${anchor}.`);
    for (const row of own) addRow(row, table.example);
  }
  // The plan only names the features. The other documents teach them.
  const unknown = document !== "docs/plan.md" && rows.find((row) => !tables[document]?.[row.anchor] && row.cells.some(({ codes }) => codes.some(isMarkup)));
  if (unknown) problems.push(`${document}:${unknown.line}: This table has markup. Add it to check/snippets_context.mjs.`);
}

const { status, stdout, stderr } = spawnSync(
  "gleam",
  ["run", "--no-print-progress", "-m", "gleamfc", "--", "compile"],
  { cwd: project, encoding: "utf8", maxBuffer: 1 << 28 },
);
const output = `${stdout}${stderr}`.replace(/\x1b\[[0-9;]*m/g, "");
if (status !== 0) problems.push(errorsOf(output));

for (const { path, expected, place } of comparisons) {
  let code = "";
  try {
    code = readFileSync(join(project, path), "utf8");
  } catch {
    // The compiler already reported the component.
    continue;
  }
  if (!contains(code, expected)) problems.push(`${place}: gleamfc does not generate this code:\n${expected}\nIt generates:\n${code}`);
}

/** The errors without the warnings, because an example does not use all names. */
function errorsOf(output) {
  const isError = (part) => /^(src\/\S+ )?error\b|^error:|^\S+:\d+:\d+: error/.test(part) || /rate limit/.test(part);
  const parts = output.split(/\n(?=(?:\S+:\d+:\d+: )?(?:error|warning)\b)/);
  return parts.filter(isError).join("\n") || output.slice(-3000);
}

for (const problem of problems) console.log(`${problem}\n`);
console.log(`${problems.length === 0 ? "ok" : "FAIL"}: ${compiled} examples and ${comparisons.length} comparisons`);
process.exit(problems.length === 0 ? 0 : 1);
