// Edits the files of an example as a person does, and asks the language server
// for everything at random places.
import { cpSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { setTimeout as sleep } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { Client } from "../editors/test/lsp_client.mjs";
import { usePackages } from "./project.mjs";
import { below, chance, pick, restore, save, times } from "./random.mjs";

const methods = [
  "hover", "definition", "typeDefinition", "completion", "signatureHelp", "documentSymbol",
  "formatting", "codeAction", "codeAction", "prepareRename", "rename", "references",
];
const pieces = [
  "{", "}", "<", ">", '"', "'", "{#if ", "{/if}", "{:else}", "{#each x as ", "<!--", "-->", "</", "/>",
  "<script>", "</script>", "<style>", "</style>", "\\", "(", ")", ":", ",", ".", "\n", "\r\n", "😀é",
  ' class="', "case ", "fn a() {",
];

/** Copies an example, so that the test does not change it. */
function copy(name) {
  const [from, to] = [`../examples/${name}/`, `build/editor/${name}/`].map((path) => new URL(path, import.meta.url));
  rmSync(new URL("src/", to), { recursive: true, force: true });
  cpSync(new URL("src/", from), new URL("src/", to), { recursive: true });
  usePackages(name, to);
  return fileURLToPath(to).replace(/\/$/, "");
}

const isBefore = (a, b) => a.line < b.line || (a.line === b.line && a.character <= b.character);

function position(text, offset) {
  const lines = text.slice(0, offset).split("\n");
  return { line: lines.length - 1, character: lines.at(-1).length };
}

function isInText(text, { start, end }) {
  const lines = text.split("\n");
  const isIn = ({ line, character }) =>
    line >= 0 && character >= 0 && (line < lines.length ? character <= lines[line].length : line === lines.length && character === 0);
  return isIn(start) && isIn(end) && isBefore(start, end);
}

/** Each range in an answer, with the address of its file. */
function ranges(value, uri, found = []) {
  if (Array.isArray(value)) value.forEach((item) => ranges(item, uri, found));
  else if (value && typeof value === "object") {
    const file = value.uri ?? value.targetUri ?? uri;
    for (const [key, item] of Object.entries(value)) {
      if (key === "changes") Object.entries(item).forEach(([file, edits]) => ranges(edits, file, found));
      else if (item?.start && item?.end) found.push([item, file]);
      else ranges(item, file, found);
    }
  }
  return found;
}

/** The answer without the order of its lists. */
function sorted(answer) {
  const list = Array.isArray(answer) ? answer : answer?.items;
  return JSON.stringify(list ? list.map((item) => JSON.stringify(item)).sort() : answer);
}

/** The text without spaces and commas, because Gleam formats the code that it moves. */
const compact = (text) => text.replace(/[\s,]/g, "");

const partOf = (text, { start, end }) => {
  const lines = text.split("\n");
  const offset = ({ line, character }) => lines.slice(0, line).join("\n").length + (line && 1) + character;
  return text.slice(offset(start), offset(end));
};

export async function edit(name, steps) {
  const root = copy(name);
  const original = {};
  for (const file of readdirSync(`${root}/src`, { recursive: true })) {
    if (file.endsWith(".gleamfc")) original[`src/${file}`] = readFileSync(`${root}/src/${file}`, "utf8");
  }
  const files = Object.keys(original);
  const texts = { ...original };
  const client = new Client(root);
  const problems = [];
  let answers = 0;

  const fail = (message, file, offset) => {
    const text = texts[file] ?? "";
    const near = `${text.slice(Math.max(0, offset - 40), offset)}|${text.slice(offset, offset + 30)}`;
    problems.push({ index: null, message: `${name}/${file}: ${message}, at ${JSON.stringify(near)}` });
  };
  const change = (file, text) => {
    texts[file] = text;
    client.change(file, text);
  };
  const textOf = (uri) => {
    const file = files.find((file) => client.uri(file) === uri);
    return file ? texts[file] : readFileSync(new URL(uri), "utf8");
  };

  /** Asks for something, and makes sure that each place of the answer is possible. */
  async function ask(file, method, offset) {
    const [text, uri] = [texts[file], client.uri(file)];
    const at = position(text, offset);
    const params = { textDocument: { uri }, position: at };
    if (method === "codeAction") {
      params.range = { start: at, end: position(text, offset + below(20)) };
      params.context = { diagnostics: [] };
    }
    if (method === "rename") params.newName = pick(["fresh_name", "Fresh", "zz-new", "a b"]);
    if (method === "references") params.context = { includeDeclaration: true };
    if (method === "formatting") params.options = { tabSize: 2, insertSpaces: true };
    const { result, error } = await client.request(`textDocument/${method}`, params);
    answers += 1;
    // After a change, the answer is for the previous text.
    if (texts[file] !== text) return null;
    for (const [range, uri] of ranges(result, client.uri(file))) {
      if (files.some((file) => client.uri(file) === `${uri}fc`)) fail(`${method} goes to a generated module`, file, offset);
      else if (!isInText(textOf(uri), range)) fail(`${method} has a range that is not in its file`, file, offset);
    }
    if (method === "rename") {
      const word = /[\w-]*$/.exec(text.slice(0, offset))[0] + /^[\w-]*/.exec(text.slice(offset))[0];
      for (const [uri, edits] of Object.entries(result?.changes ?? {})) {
        for (const { range, newText } of edits) {
          const old = textOf(uri).split("\n")[range.start.line].slice(range.start.character, range.end.character);
          if (old !== word && old !== "" && !/ as |:/.test(newText)) fail(`rename replaces ${old}`, file, offset);
        }
      }
    }
    if (method === "codeAction") {
      // "Extract function" changes the code, because it gives a name to `fn(a) { ... }`.
      const moved = (result ?? []).filter(({ title }) => /^(Extract variable|Extract constant|Wrap in block)$/.test(title));
      for (const { title, edit } of moved) {
        for (const [uri, edits] of Object.entries(edit?.changes ?? {})) {
          const old = edits.map(({ range }) => compact(partOf(textOf(uri), range))).join("");
          const added = compact(edits.map(({ newText }) => newText).join(""));
          // blessing-perf: allow the texts of one action are short
          if (!added.includes(old)) fail(`"${title}" replaces ${old}`, file, offset);
        }
      }
    }
    // For an import, Gleam replaces the module name, also if the cursor is not on it.
    if (method === "completion" && !text.split("\n")[at.line].startsWith("import")) {
      for (const { label, textEdit } of result?.items ?? result ?? []) {
        const range = textEdit?.range;
        if (range && !(isBefore(range.start, at) && isBefore(at, range.end))) {
          fail(`the completion ${label} is not at the cursor`, file, offset);
          break;
        }
      }
    }
    return result ?? error?.message ?? null;
  }

  /** True if no file has an error in 15 seconds. */
  async function hasNoErrors() {
    const errors = () => [...client.diagnostics.values()].flat().filter((item) => item.severity === 1).length;
    for (let end = Date.now() + 15000, quiet = 0; Date.now() < end; await sleep(50)) {
      quiet = errors() === 0 ? quiet + 1 : 0;
      if (quiet === 10) return true;
    }
    return false;
  }

  const actions = [
    // Writes a part of the file again, one character after the other.
    async (file, text, offset) => {
      const typed = [...text.slice(offset, offset + 3 + below(18))];
      const after = text.slice(offset + typed.join("").length);
      for (let length = 0; length <= typed.length; length++) {
        const before = text.slice(0, offset) + typed.slice(0, length).join("");
        change(file, before + after);
        if (chance(0.6)) await ask(file, chance(0.7) ? "completion" : pick(methods), before.length);
      }
    },
    async (file, text, offset) => {
      change(file, text.slice(0, offset) + text.slice(offset + below(60)));
      await ask(file, pick(methods), offset);
    },
    async (file, text, offset) => {
      change(file, text.slice(0, offset) + pick(pieces) + text.slice(offset));
      await ask(file, pick(methods), offset);
    },
    async (file) => {
      change(file, original[file]);
      await Promise.all(times(4, () => ask(file, pick(methods), below(original[file].length))));
    },
    // Closes the file without saving it, and opens it again.
    async (file) => {
      client.send({ method: "textDocument/didClose", params: { textDocument: { uri: client.uri(file) } } });
      texts[file] = original[file];
      client.open(file, texts[file]);
    },
    // Changes the file while a request has no answer.
    async (file, text, offset) => {
      const answer = ask(file, pick(["rename", "references", "codeAction", "completion"]), offset);
      change(file, original[file]);
      await answer;
    },
  ];

  await client.start();
  files.forEach((file) => client.open(file, original[file]));
  if (!(await hasNoErrors())) throw new Error(`${name} has an error before the first edit`);
  // The same questions before and after the edits must have the same answers.
  const questions = times(60, () => {
    const file = pick(files);
    return [file, pick(methods.filter((method) => method !== "rename")), below(original[file].length)];
  });
  // A question can have random parts, so start each time from the same state.
  const start = save();
  const answerAll = async () => {
    const [kept, all] = [save(), []];
    restore(start);
    for (const question of questions) all.push(sorted(await ask(...question)));
    restore(kept);
    return all;
  };
  const before = await answerAll();
  for (let step = 0; step < steps; step++) {
    const file = pick(files);
    await pick(actions)(file, texts[file], below(texts[file].length));
    if (chance(0.1)) files.forEach((file) => change(file, original[file]));
  }
  files.forEach((file) => change(file, original[file]));
  if (!(await hasNoErrors())) {
    const messages = [...client.diagnostics.values()].flat().map((item) => item.message);
    problems.push({ index: null, message: `${name}: an error stays in correct files: ${messages.join("; ").slice(0, 300)}` });
  }
  (await answerAll()).forEach((answer, index) => {
    const [file, method, offset] = questions[index];
    if (answer !== before[index]) fail(`${method} has a different answer after the edits`, file, offset);
  });
  await client.stop();
  return { problems, answers };
}
