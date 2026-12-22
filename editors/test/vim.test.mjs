// Tests the Vim plugin in Vim and in Neovim. An editor that is not installed
// is skipped, and the test report shows it.

import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { cases, locate } from "./cases.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const plugin = join(here, "../vim");
const fixture = join(here, "fixture.gleamfc");
const quote = (text) => `'${text.replaceAll("'", "''")}'`;

// Errors and a warning as `gleamfc compile` prints them: one from gleamfc and one from Gleam.
const compilerOutput = `src/a.gleamfc:3:5: error: Expected a tag name.
src/a.gleamfc:9:1: warning: No element.
error: Unknown record field
   ┌─ src/components/counter.gleamfc:42:33
   │
42 │     Count: {int.to_string(model.cout)}
   │                                 ^^^^ Did you mean \`count\`?

The value being accessed has this type:
`;

const editors = {
  vim: ["-N", "-u", "NONE", "-i", "NONE", "-n", "-es"],
  nvim: ["--headless", "-u", "NONE", "-i", "NONE", "-n", "-es"],
};

for (const [editor, flags] of Object.entries(editors)) {
  const missing = spawnSync(editor, ["--version"]).error !== undefined;
  test(editor, { skip: missing && `${editor} is not installed` }, async (t) => {
    const folder = mkdtempSync(join(tmpdir(), "gleamfc-vim-"));
    try {
      const lines = readFileSync(fixture, "utf8").split("\n");
      const positions = cases.map((entry) => locate(lines, entry));
      writeFileSync(join(folder, "errors.txt"), compilerOutput);
      const script = [
        "set encoding=utf-8",
        `let &runtimepath = ${quote(plugin)} .. ',' .. &runtimepath`,
        "filetype plugin on",
        "syntax on",
        `execute 'edit' fnameescape(${quote(fixture)})`,
        `let g:places = ${JSON.stringify(positions.map((p) => [p.line + 1, p.column + 1]))}`,
        "let g:groups = map(copy(g:places), {_, p -> synIDattr(synID(p[0], p[1], 1), 'name')})",
        `execute 'cgetfile' fnameescape(${quote(join(folder, "errors.txt"))})`,
        "let g:errors = map(filter(getqflist(), 'v:val.valid'), {_, e -> [bufname(e.bufnr), e.lnum, e.col, e.type, e.text]})",
        "let g:result = {'filetype': &filetype, 'make': &makeprg, 'groups': g:groups, 'errors': g:errors}",
        `call writefile([json_encode(g:result)], ${quote(join(folder, "result.json"))})`,
        "qall!",
      ];
      writeFileSync(join(folder, "test.vim"), script.join("\n"));
      const run = spawnSync(editor, [...flags, "-S", join(folder, "test.vim")], { encoding: "utf8", timeout: 20000 });
      let result;
      try {
        result = JSON.parse(readFileSync(join(folder, "result.json"), "utf8"));
      } catch {
        assert.fail(`${editor} gave no result: ${run.stdout}${run.stderr}`);
      }

      assert.equal(result.filetype, "gleamfc");
      assert.equal(result.make, "gleam run -m gleamfc -- compile");
      for (const [index, [lineText, target, , group]] of cases.entries()) {
        await t.test(`${lineText.trim()} -> ${target}`, () => assert.equal(result.groups[index], group));
      }
      await t.test("the quickfix list has both kinds of errors", () => {
        assert.deepEqual(result.errors, [
          ["src/a.gleamfc", 3, 5, "e", "Expected a tag name."],
          ["src/a.gleamfc", 9, 1, "w", "No element."],
          ["src/components/counter.gleamfc", 42, 33, "E", "Unknown record field"],
        ]);
      });
    } finally {
      rmSync(folder, { recursive: true });
    }
  });
}
