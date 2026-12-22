// Tests the TextMate grammar with the engine that VS Code uses.

import assert from "node:assert/strict";
import { readFileSync, globSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import oniguruma from "vscode-oniguruma";
import textmate from "vscode-textmate";
import { cases, locate } from "./cases.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const repository = join(here, "../..");
const extension = join(here, "../vscode");
const require = createRequire(import.meta.url);
const readJson = (path) => JSON.parse(readFileSync(path, "utf8"));

await oniguruma.loadWASM(readFileSync(require.resolve("vscode-oniguruma/release/onig.wasm")));

// The Gleam, CSS, and JavaScript grammars come from the tm-grammars package.
const grammars = join(here, "node_modules/tm-grammars/grammars");
const paths = {
  "source.gleamfc": join(extension, "syntaxes/gleamfc.tmLanguage.json"),
  "source.gleam": join(grammars, "gleam.json"),
  "source.css": join(grammars, "css.json"),
  "source.js": join(grammars, "javascript.json"),
};
const registry = new textmate.Registry({
  onigLib: Promise.resolve({
    createOnigScanner: (patterns) => new oniguruma.OnigScanner(patterns),
    createOnigString: (text) => new oniguruma.OnigString(text),
  }),
  loadGrammar: async (scope) => (paths[scope] ? readJson(paths[scope]) : null),
});
const grammar = await registry.loadGrammar("source.gleamfc");

function tokenize(source) {
  let state = textmate.INITIAL;
  const lines = source.split("\n").map((text) => {
    const result = grammar.tokenizeLine(text, state);
    state = result.ruleStack;
    return { text, tokens: result.tokens };
  });
  return { lines, state };
}

function scopesAt(lines, line, column) {
  return lines[line].tokens.find((t) => t.startIndex <= column && column < t.endIndex).scopes;
}

const fixture = readFileSync(join(here, "fixture.gleamfc"), "utf8");
const { lines: fixtureLines } = tokenize(fixture);

for (const entry of cases) {
  const [lineText, target, scope] = entry;
  test(`${lineText.trim()} -> ${target}`, () => {
    const { line, column } = locate(fixture.split("\n"), entry);
    const scopes = scopesAt(fixtureLines, line, column);
    if (scope === null) assert.deepEqual(scopes, ["source.gleamfc"]);
    else assert.ok(scopes.includes(scope), `${scope} is not in ${scopes.join(" ")}`);
  });
}

// If a rule does not end, the state at the end of the file is not the root.
for (const path of globSync("examples/**/src/**/*.gleamfc", { cwd: repository })) {
  test(`${path} ends in plain markup`, () => {
    const { state } = tokenize(readFileSync(join(repository, path), "utf8"));
    assert.equal(state.depth, 1);
  });
}

test("Gleam code that is not complete does not change the text after </script>", () => {
  const { lines } = tokenize('<script>\nfn a() { foo("x\n</script>\n<p>text</p>');
  assert.deepEqual(scopesAt(lines, 3, 3), ["source.gleamfc"]);
});

test("a script on one line is Gleam and ends at its closing tag", () => {
  const { lines } = tokenize("<script>const a = 1</script><p>text</p>");
  assert.ok(scopesAt(lines, 0, 8).includes("keyword.control.gleam"));
  assert.deepEqual(scopesAt(lines, 0, 31), ["source.gleamfc"]);
});

test("the problem matchers read the output of gleamfc", () => {
  const { problemPatterns } = readJson(join(extension, "package.json")).contributes;
  const pattern = (name) => problemPatterns.find((p) => p.name === name);
  const [first, second] = pattern("gleamfc-gleam").patterns.map((p) => new RegExp(p.regexp));
  assert.equal(first.exec("error: Unknown record field")[2], "Unknown record field");
  assert.deepEqual(
    second.exec("   ┌─ src/components/counter.gleamfc:42:33").slice(1),
    ["src/components/counter.gleamfc", "42", "33"],
  );
  const own = new RegExp(pattern("gleamfc").regexp).exec("src/a.gleamfc:3:5: error: Expected a tag name.");
  assert.deepEqual(own.slice(1), ["src/a.gleamfc", "3", "5", "error", "Expected a tag name."]);
  const warning = new RegExp(pattern("gleamfc").regexp).exec("src/a.gleamfc:3:5: warning: No element.");
  assert.deepEqual(warning.slice(1), ["src/a.gleamfc", "3", "5", "warning", "No element."]);
});
