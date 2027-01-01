// Tests the language server in the counter example: with a small client on
// both targets, and with Neovim.
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { basename, join } from "node:path";
import { test } from "node:test";
import { Client, applyEdits, textOf } from "./lsp_client.mjs";

const root = join(import.meta.dirname, "../../examples/counter");
const file = "src/components/counter.gleamfc";
const source = readFileSync(join(root, file), "utf8");
const lineOf = (text, range) => text.split("\n")[range.start.line];
const count = "Count: {int.to_string(model.count)}";
const edit = (text) => {
  assert.ok(source.includes(count));
  return source.replace(count, text);
};

for (const target of ["javascript", "erlang"]) {
  test(`the language server on ${target}`, async () => {
    const client = new Client(root, ["--target", target]);
    try {
      const { capabilities } = await client.start();
      assert.equal(capabilities.hoverProvider, true);

      // blessing-perf: allow the steps change the same open file in this order
      await opensFileWithError(client);

      // Gleam reports a wrong condition at the generated `True` and `False`.
      const condition = edit("{#if model.count + 1}a{/if}");
      client.change(file, condition);
      const messages = await client.waitFor(file, (items) => /Bool/.test(items[0]?.message));
      assert.equal(messages.length, 1);
      assert.match(messages[0].message, /Found type:\s+Int\s+Expected type:\s+Bool/);
      assert.equal(textOf(condition, messages[0].range), "model.count + 1");

      // An error of gleamfc, and then the correct file.
      const nested = edit("<div></div>");
      client.change(file, nested);
      const [found] = await client.waitFor(file, (items) => items[0]?.source === "gleamfc");
      assert.match(found.message, /<div> is not permitted in <p>/);
      client.change(file, source);
      await client.waitFor(file, (items) => items.length === 0);

      // A warning of gleamfc for a style that has no effect.
      const unused = source.replace(".badge.warn {", ".badge .wran {");
      client.change(file, unused);
      const [warning] = await client.waitFor(file, (items) => items[0]?.severity === 2);
      assert.match(warning.message, /for the class warn, but it has a rule for wran\./);
      const second = client.diagnostics.get(client.uri(file))[1];
      assert.match(second.message, /matches the selector \.badge \.wran\./);
      client.change(file, source);
      await client.waitFor(file, (items) => items.length === 0);

      const hover = await client.at("hover", file, source, "to_string(model.co|unt)}");
      assert.match(hover.contents, /Int/);
      assert.equal(textOf(source, hover.range), "count");
      const tag = await client.at("hover", file, source, "<panel.vi|ew");
      assert.match(tag.contents.value, /panel\.view\([^]*items: List\(item\)/);
      assert.equal(textOf(source, tag.range), "panel.view");
      const event = edit("<b on:click.debo|unce(9)={Reset}>é</b>").replace("|", "");
      client.change(file, event);
      const modifier = await client.at("hover", file, event, "click.debo|unce");
      assert.match(modifier.contents.value, /9 milliseconds/);
      assert.equal(textOf(event, modifier.range), "debounce(9)");
      client.change(file, source);

      // The outline has the items of the file, and not the generated functions.
      const textDocument = { uri: client.uri(file) };
      const outline = await client.request("textDocument/documentSymbol", { textDocument });
      assert.deepEqual(
        outline.result.map((item) => item.name),
        ["Model", "Msg", "init", "update", "step", "view", "style"],
      );

      // The definition is in the script, in another component, or in a package.
      const message = await client.at("definition", file, source, "{Decre|ment}");
      assert.equal(textOf(source, message.range), "Decrement");
      const panel = await client.at("definition", file, source, "<panel.vi|ew");
      assert.equal(basename(panel.uri), "panel.gleamfc");
      const int = await client.at("definition", file, source, "int.to_str|ing(step)");
      assert.equal(basename(int.uri), "int.gleam");

      // A class goes to its rules in the style.
      const rules = await client.at("definition", file, source, "class:nega|tive");
      assert.equal(rules.length, 1);
      assert.equal(lineOf(source, rules[0].range), ".count.negative {");
      assert.equal(textOf(source, rules[0].range), "negative");
      assert.equal((await client.at("definition", file, source, '"bad|ge warn')).length, 2);

      // A rename of a class changes the markup and the style.
      {
        const inStyle = await client.at("rename", file, source, ".cou|nt.negative", { newName: "total" });
        const total = applyEdits(source, inStyle.changes[client.uri(file)]);
        const byHand = source
          .replace('class="count"', 'class="total"')
          .replace(".count {", ".total {")
          .replace(".count.negative {", ".total.negative {");
        assert.equal(total, byHand);
        const uses = await client.at("references", file, source, '"cou|nt"');
        assert.equal(uses.length, 3);
        const noRule = await client.answerAt("rename", file, source, '"hi|nt"', { newName: "a" });
        assert.match(noRule.error.message, /has no rule for "hint"/);
      }

      // A small view in the same file, also if a value has its name.
      const views = source.replace(
        "</section>",
        '</section>\n{#view mark(text: String)}<b>{text}</b>{/view}\n{#each ["a"] as mark}<.mark text={mark} />{/each}\n<.line />\n{#view line()}<hr>{/view}\n',
      );
      client.change(file, views);
      const mark = await client.at("definition", file, views, "<.ma|rk text");
      assert.match(textOf(views, mark.range), /^mark/);
      assert.equal(lineOf(views, mark.range), "{#view mark(text: String)}<b>{text}</b>{/view}");
      const line = await client.at("definition", file, views, "<.li|ne");
      assert.equal(lineOf(views, line.range), "{#view line()}<hr>{/view}");
      assert.match((await client.at("hover", file, views, "<b>{te|xt}</b>")).contents, /String/);

      // A rename changes each file that uses the name. The panel is not open.
      const panelFile = "src/components/panel.gleamfc";
      const panelText = readFileSync(join(root, panelFile), "utf8");
      client.change(file, source);
      const newName = "values";
      const at = "<panel.view it|ems";
      const { changes } = await client.at("rename", file, source, at, { newName });
      assert.deepEqual(Object.keys(changes).sort(), [client.uri(file), client.uri(panelFile)]);
      const inPanel = applyEdits(panelText, changes[client.uri(panelFile)]);
      assert.equal(inPanel, panelText.replace(/\bitems\b/g, "values"));
      const inCounter = applyEdits(source, changes[client.uri(file)]);
      assert.equal(inCounter, source.replace("<panel.view items", "<panel.view values"));

      const word = await client.at("prepareRename", file, source, "</panel.vi|ew>");
      assert.equal(textOf(source, word), "view");
      const refused = await client.answerAt("rename", file, source, "<panel.vi|ew", { newName });
      assert.match(refused.error.message, /cannot rename this name/);
      const context = { includeDeclaration: true };
      const uses = await client.at("references", file, source, at, { context });
      assert.ok(uses.length >= 3);
      assert.ok(uses.every((use) => use.uri.endsWith(".gleamfc")));

      // The index comes before the pattern in the generated code.
      const pairs = edit("{#each [#(1, 2)] as #(a, b), place}{int.to_string(a + b + place)}{/each}");
      client.change(file, pairs);
      const place = await client.at("rename", file, pairs, "+ pla|ce", { newName });
      const inPairs = applyEdits(pairs, place.changes[client.uri(file)]);
      assert.equal(inPairs, pairs.replace(/\bplace\b/g, "values"));

      // Gleam omits a field in a guard, and it cannot start a rename there.
      const guard = edit("{#case model}{:is one if one.count == 1}{int.to_string(one.count)}{:is _}-{/case}");
      client.change(file, guard);
      for (const cursor of ["if one.cou|nt ==", "(one.cou|nt)"]) {
        const field = await client.at("rename", file, guard, cursor, { newName });
        const inGuard = applyEdits(guard, field.changes[client.uri(file)]);
        assert.match(inGuard, /if one\.values == 1}{int\.to_string\(one\.values\)}/);
      }
      client.change(file, source);

      // The formatter changes only the lines of the script that are different.
      const messy = source.replace("import gleam/int\n", "import   gleam/int\n");
      assert.notEqual(messy, source);
      client.change(file, messy);
      const [change, ...others] = await client.format(file);
      assert.deepEqual(others, []);
      assert.equal(textOf(messy, change.range), "import   gleam/int\n");
      assert.equal(change.newText, "import gleam/int\n");
      client.change(file, source);
      assert.deepEqual(await client.format(file), []);

      // An action adds an import that is not there, and one adds a pattern.
      const act = async (text, cursor, title) => {
        client.change(file, text);
        const { edit } = await client.action(file, text, cursor, title);
        return applyEdits(text, edit.changes[client.uri(file)]);
      };
      const lines = (text) => text.split("\n").sort();
      const noImport = source.replace("import gleam/int\n", "");
      const imported = await act(noImport, "{i|nt.to_string(model.count)", "Import `gleam/int`");
      assert.deepEqual(lines(imported), lines(source));
      const noName = source.replace("None, Some}", "None}");
      assert.notEqual(noName, source);
      client.change(file, noName);
      await client.waitFor(file, (items) => items.some((item) => item.message.includes("`Some`")));
      const withName = await act(noName, "So|me(", "Import `Some` from `gleam/option`");
      assert.equal(withName, source);
      client.change(file, withName);
      await client.waitFor(file, (items) => items.every((item) => item.severity !== 1));
      const typo = source.replace('class="count"', 'class="coutn"');
      client.change(file, typo);
      const [similar] = await client.waitFor(file, (items) => /has a rule for count\./.test(items[0]?.message));
      assert.equal(textOf(typo, similar.range), "coutn");
      assert.equal(await act(typo, 'class="cou|tn"', "Change `coutn` to `count`"), source);
      const wrongRule = source.replace(/^\.count\b/gm, ".coutn");
      assert.equal(await act(wrongRule, 'class="cou|nt"', "Change the rule `.coutn` to `.count`"), source);
      // blessing-perf: allow each step changes the same open file, so the steps need this order
      await addsMessages(client, act);
      // Code from another framework, with a warning and then with an error.
      const vue = source.replace("on:input={DraftChanged}", '@input="DraftChanged"');
      assert.notEqual(vue, source);
      assert.equal(await act(vue, "@|input", "Change `@input` to `on:input`"), source);
      const loop = edit("{#for item in model.history}{int.to_string(item)}{/for}");
      const each = await act(loop, "{#fo|r item", "Change `{#for` to `{#each`");
      assert.equal(each, edit("{#each model.history as item}{int.to_string(item)}{/each}"));
      // Both at the same time: the error does not hide the warning.
      const pasted = loop.replace("on:input={DraftChanged}", '@input="DraftChanged"');
      client.change(file, pasted);
      await client.waitFor(file, (items) => new Set(items.map((item) => item.severity)).size === 2);
      const correctAll = "Correct all 2 mistakes from other frameworks in this file";
      assert.equal(await act(pasted, "@|input", correctAll), each);
      const noPattern = edit("{#case model.count == 1}{:is True}one{/case}");
      const complete = await act(noPattern, "{#case mod|el.count", "Add missing patterns");
      assert.equal(complete, noPattern.replace("one{/case}", "one{:is False}{/case}"));
      // A block with an empty branch becomes an `{#if}`, but not if a pattern is missing.
      const toIf = "Change to `{#if model.note is Some(note)}`";
      const emptyBranch = edit("{#case model.note}{:is Some(note)}{note}{:is None}{/case}");
      client.change(file, emptyBranch);
      await client.waitFor(file, (items) => items.length === 0);
      const short = await act(emptyBranch, "{#ca|se model.note", toIf);
      assert.equal(short, edit("{#if model.note is Some(note)}{note}{/if}"));
      const isIncomplete = emptyBranch.replace("{:is None}", '{:is Some("a")}');
      client.change(file, isIncomplete);
      await client.waitFor(file, (items) => items.some((item) => item.message.startsWith("Inexhaustive")));
      assert.equal(await client.action(file, isIncomplete, "{#ca|se model.note", toIf), undefined);
      client.change(file, source);

      // Completion in the markup, also in text that is not complete.
      const labels = async (text, cursor) => {
        client.change(file, text);
        const { items } = await client.at("completion", file, text, cursor);
        return items.map((item) => item.label);
      };
      const call = edit("<panel.view  items={model.history} /> END");
      assert.deepEqual(await labels(call, "<panel.view | items"), ["title", "row"]);
      const noPanel = edit("<pan END").replace("import components/panel\n", "");
      assert.ok((await labels(noPanel, "<pan| END")).includes("panel.view"));
      const tags = await client.at("completion", file, noPanel, "<pan| END");
      const component = tags.items.find((item) => item.label === "panel.view");
      const added_import = applyEdits(noPanel, component.additionalTextEdits);
      assert.ok(added_import.includes("import components/panel\n"));
      // In Gleam code, the space that a person types opens no list.
      const typed = { context: { triggerKind: 2, triggerCharacter: " " } };
      client.change(file, source);
      assert.equal(await client.at("completion", file, source, "{Decr|ement}", typed), null);

      // Completion after a dot, and a name that needs an import.
      const half = edit("{model.}");
      client.change(file, half);
      const fields = await client.at("completion", file, half, "{model.|}");
      assert.deepEqual(
        (fields.items ?? fields).map((item) => item.label).sort(),
        ["count", "draft", "history", "note"],
      );

      await completesUnfinishedText(client, edit);

      const name = edit("{se}");
      client.change(file, name);
      const names = await client.at("completion", file, name, "{se|}");
      const item = (names.items ?? names).find((item) => item.label === "set.new");
      assert.equal(textOf(name, item.textEdit.range), "se");
      const [added] = item.additionalTextEdits;
      assert.equal(added.newText, "import gleam/set\n");
      assert.match(name.split("\n")[added.range.start.line], /^import /);
      assert.ok(!(names.items ?? names).some((item) => item.label.startsWith("gleamfc_")));

      assert.equal(await client.stop(), 0);
    } finally {
      // The server stops when its input ends. It is a child of `gleam run`.
      client.server.stdin.destroy();
      client.server.kill();
    }
  });
}

const has_neovim = spawnSync("nvim", ["--version"]).status === 0;

// With an error in the panel, Gleam does not read a new text of the counter.
// An action for the earlier text damages the file, so there must be none.
async function offersNoOldPlaces(t, client) {
  const panel = "src/components/panel.gleamfc";
  const text = readFileSync(join(root, panel), "utf8");
  const broken = (code) => text.replace("import gleam/list\n", `import gleam/list\n${code}\n`);
  const unread = /new text of (counter|panel)\.gleamfc/;
  const errors = {
    "a syntax error": [broken("fn probe( {"), /syntax error in panel\.gleamfc/],
    "an import cycle": [broken("import components/counter"), /import cycle in/],
    "a wrong type": [broken('fn probe() { 1 + "" }'), unread],
    "an unknown module": [broken("import no/such"), unread],
    "two functions with one name": [broken("fn probe() { 1 }\nfn probe() { 2 }"), unread],
    "two types with one name": [broken("type One { One }\ntype One { Two }"), unread],
    "an alias of itself": [broken("type One = Two\ntype Two = One"), unread],
  };
  const changed = source.replace("model.count + 1", "1 + model.count");
  const cursor = "step(model, |0)";
  const extracts = (content) => client.action(file, content, cursor, "Extract variable");
  const hasError = (items) => items.some((item) => item.severity === 1);
  const check = async ([wrong, reason]) => {
    client.change(panel, wrong);
    await Promise.any([panel, file].map((path) => client.waitFor(path, hasError)));
    // Gleam knows this text from the time before the error.
    assert.ok(await extracts(source));
    client.change(file, changed);
    assert.equal(await extracts(changed), undefined);
    const at = ["rename", file, changed, "mod|el.count", { newName: "a" }];
    const answer = await client.answerAt(...at);
    assert.match(answer.error?.message ?? "", reason);
    client.change(panel, text);
    assert.ok(await extracts(changed));
    client.change(file, source);
    assert.ok(await extracts(source));
  };
  client.open(panel, text);
  client.change(file, source);
  assert.ok(await extracts(source));
  for (const [name, error] of Object.entries(errors)) {
    // blessing-perf: allow the cases change the same open files in this order
    await t.test(`${name} in an import`, () => check(error));
  }
}

// Runs a script in Neovim. The result is the JSON line that it prints.
async function runNeovim(name) {
  const vim = join(import.meta.dirname, "../vim");
  const script = join(import.meta.dirname, name);
  const args = ["--headless", "-u", "NONE", "-n", "--cmd", `set rtp^=${vim}`];
  args.push("--cmd", "filetype plugin on", "-S", script);
  const neovim = spawn("nvim", args, { cwd: root, stdio: ["ignore", "pipe", "inherit"] });
  let output = "";
  neovim.stdout.on("data", (chunk) => (output += chunk));
  await new Promise((resolve) => neovim.on("exit", resolve));
  const result = JSON.parse(output);
  assert.equal(result.failed, undefined);
  return result;
}

// Opens a file that has an error from the start, and then makes another error.
async function opensFileWithError(client) {
  const started = edit("{model.CUT").replace(/CUT[^]*/, "");
  client.open(file, started);
  const names = await client.at("completion", file, started, "{model.|");
  assert.equal((names.items ?? names).length, 4);

  // An error of Gleam, with characters that are not ASCII before it.
  const wrong = edit("é😀 {model.count}");
  client.change(file, wrong);
  const isMismatch = (items) => /Type mismatch/.test(items[0]?.message);
  const [error] = await client.waitFor(file, isMismatch);
  assert.equal(textOf(wrong, error.range), "model.count");
}

// Asks for the names after a dot in text that a person still types: an end
// tag, a bracket, or an argument of a call is missing.
async function completesUnfinishedText(client, edit) {
  const file = "src/components/counter.gleamfc";
  const cases = [
    "<b>{model.|", "<b title={model.|", "{#if model.|", "{#each model.|", "{#case model.|",
    "{@let count = model.|", "{int.to_string(model.|", "<panel.view items={model.|",
    "<panel.view items={model.|} />",
    // An error above the cursor, in a finished part or in an open item.
    "{#if a and b}é{/if}<i>{f(</i>}</i><b>{model.|", "{#if a and b}<b title={c and}>{model.|",
  ];
  for (const typed of cases) {
    const text = edit(`${typed.replace("|", "")}CUT`).replace(typed.endsWith("/>") ? "CUT" : /CUT[^]*/, "");
    client.change(file, text);
    // blessing-perf: allow each case changes the same open file
    const list = await client.at("completion", file, text, typed);
    const names = (list?.items ?? list ?? []).map((item) => item.label).sort();
    assert.deepEqual(names, ["count", "draft", "history", "note"], typed);
  }
  await answersTheNewestQuestion(client, file, edit);
  // `int` is a module and a value, and the module has the name after the dot.
  const both = edit("{#each [model] as int}{int.to_string(1)}{/each}");
  client.change(file, both);
  const names = await client.at("completion", file, both, "{int.|to_string(1)");
  const labels = (names.items ?? names).map((item) => item.label);
  assert.ok(labels.includes("draft") && labels.includes("int.to_string"), labels.join(" "));
  await completesPatterns(client, file, edit);
  const call = edit("Now: {int.to_string(CUT").replace(/CUT[^]*/, "");
  client.change(file, call);
  const help = await client.at("signatureHelp", file, call, "Now: {int.to_string(|");
  assert.match(help.signatures[0].label, /^int\.to_string\(Int\)/);
}

// A person types faster than the server answers. Each question gets an answer,
// and the last one has the list.
async function answersTheNewestQuestion(client, file, edit) {
  const typed = "Now: {int.to_string(model.";
  const answers = [...typed].map((_, index) => {
    const text = edit(`${typed.slice(0, index + 1)}CUT`).replace(/CUT[^]*/, "");
    client.change(file, text);
    return client.at("completion", file, text, `${typed.slice(0, index + 1)}|`);
  });
  const lists = await Promise.all(answers);
  const last = lists.at(-1).items ?? lists.at(-1);
  assert.deepEqual(last.map((item) => item.label).sort(), ["count", "draft", "history", "note"]);
}

// The script gets the messages that the markup uses.
async function addsMessages(client, act) {
  const buttons = edit("<b on:click={Named}>a</b><i on:click={Sent(1, model.draft)}>a</i>")
    .replace("  DraftChanged(String)\n", "").replace(/    DraftChanged\(.*\n/, "");
  assert.doesNotMatch(buttons, /DraftChanged\(/);
  client.change(file, buttons);
  await client.waitFor(file, (items) => items.length > 1);
  const both = await act(buttons, "{Na|med", "Add all 3 missing messages");
  assert.match(both, /    DraftChanged\(draft\) -> Model\(\.\.model, draft:\)\n/);
  assert.match(both, /  Named\n  Sent\(Int, String\)\n/);
  assert.match(both, /    Named -> todo\n    Sent\(_, _\) -> todo\n/);
  client.change(file, both);
  const warnings = await client.waitFor(file, (items) => items.some((item) => /todo/i.test(item.message)));
  assert.deepEqual(warnings.filter((item) => item.severity === 1), []);
}

// gleamfc reads some messages of Gleam to add a hint or an action. If a new
// version of Gleam changes such a message, the hint disappears without an
// error. Each row has a mistake and the hint or the action for it.
const replace = (from, to) => {
  assert.ok(source.includes(from), from);
  return source.replace(from, to);
};
const script = (code) => replace("</script>", `${code}\n</script>`);
const importing = (text, line) => text.replace("import gleam/int\n", `import gleam/int\n${line}\n`);
const hints = {
  "a condition that is always true": [
    edit("{#if #(model.count, 1) is #(a, b)}{int.to_string(a + b)}{/if}"),
    /so the condition is always\s+true/,
  ],
  "a list of attributes": [
    edit('<b {[attribute.class("a")]}>a</b>'),
    /write \{\.\.attributes\}/,
  ],
  "an element as text": [
    importing(edit("{html_element.none()}"), "import lustre/element as html_element"),
    /write \{@render \.\.\.\}/,
  ],
  "a handler with no arguments": [
    edit("<button on:click={DraftChanged}>a</button>"),
    /An event handler in this markup is a function/,
  ],
  "the event of a text field on a checkbox": [
    edit('<input type="checkbox" on:change={switched}>')
      .replace("</script>", 'fn switched(_: Bool) -> Msg {\n  DraftChanged("")\n}\n</script>'),
    /For a checkbox, write on:check=\{\.\.\.\}/,
  ],
  "a function of JavaScript": [
    edit("<button on:click={() => save()}>a</button>"),
    /A function in\s+Gleam is fn\(value\)/,
  ],
  // The action for a missing message reads this text.
  "a message that another module does not have": [
    edit("<button on:click={int.Probe}>a</button>"),
    /The module `gleam\/int` does not have a\s+`Probe` value/,
  ],
  "an event of Vue": [
    edit("<button on:click={$emit('close')}>a</button>"),
    /Gleam has no \$emit/,
  ],
  "a view with no model": [
    `${source}\n{#view probe()}<p>{int.to_string(model.count)}</p>{/view}\n`,
    /A view gets only its own arguments/,
  ],
  "an option with no import": [
    replace("import gleam/option.{type Option, None, Some}\n", ""),
    /import gleam\/option\.\{type Option, None, Some\}/,
  ],
  "a number as an element": [
    edit("{@render model.count}"),
    /\n\s*(List\()?element\.Element\(/,
  ],
  "a private type": [
    script('fn hidden(_: Hidden) -> String {\n  ""\n}\n\ntype Hidden {\n  Hidden\n}')
      + "\n{#view probe(a: Hidden)}<p>{hidden(a)}</p>{/view}\n",
    /so this type must be too:\s+pub type Hidden/,
  ],
};
const names = "{type Option, None, Some}";
const actions = {
  "a new message": [
    edit("<button on:click={Probed(1)}>a</button>"),
    "{Prob|ed",
    "Add the message `Probed(Int)`",
  ],
  "the first message": [
    "<button on:click={Probed}>a</button>\n",
    "{Prob|ed",
    "Add the type `Msg` with `Probed`",
  ],
  "a type": [
    replace(names, "{None, Some}"),
    "note: Opt|ion",
    "Import type `Option` from `gleam/option`",
  ],
  "a constructor": [
    replace(names, "{type Option, None}"),
    "note: So|me(",
    "Import `Some` from `gleam/option`",
  ],
  "a constructor with the name of its type": [
    importing(
      script('pub fn probe() -> Uri {\n  Uri(None, None, None, None, "", None, None)\n}'),
      "import gleam/uri.{type Uri}",
    ),
    "  U|ri(None",
    "Import `Uri` from `gleam/uri`",
  ],
};

test("gleamfc knows the messages of this version of Gleam", async (t) => {
  const client = new Client(root);
  try {
    await client.start();
    client.open(file, source);
    const correct = async () => {
      client.change(file, source);
      await client.waitFor(file, (items) => items.length === 0);
    };
    for (const [name, [text, hint]] of Object.entries(hints)) {
      await t.test(name, async () => {
        client.change(file, text);
        const items = await client.waitFor(file, (items) => items.length > 0);
        assert.match(items.map((item) => item.message).join("\n"), hint);
      });
      await correct();
    }
    for (const [name, [text, marked, title]] of Object.entries(actions)) {
      await t.test(name, async () => {
        client.change(file, text);
        await client.waitFor(file, (items) => items.length > 0);
        assert.ok(await client.action(file, text, marked, title), title);
      });
      await correct();
    }
    await t.test("a syntax error", async () => {
      const text = script("fn probe( {");
      client.change(file, text);
      await client.waitFor(file, (items) => items.length > 0);
      const answer = await client.answerAt("rename", file, text, "mod|el.count", { newName: "a" });
      assert.match(answer.error?.message ?? "", /syntax error/);
    });
    await offersNoOldPlaces(t, client);
  } finally {
    await client.stop();
  }
});

test("Neovim completes the markup", { skip: !has_neovim }, async () => {
  assert.deepEqual(await runNeovim("nvim_completion.lua"), {
    tag: "<panel.viewXYZ",
    argument: '<button.view label="XYZ"',
    event: "<button on:click={XYZ}",
    block: "{#if XYZ}{/if}",
    class: '<p class="warnXYZ',
  });
});

test("Neovim uses the language server", { skip: !has_neovim }, async () => {
  const result = await runNeovim("nvim_lsp.lua");
  assert.equal(result.error.text, "model.count");
  assert.match(result.error.message, /Type mismatch/);
  assert.match(JSON.stringify(result.hover), /Int/);
  assert.equal(result.definition, "panel.gleamfc");
  assert.equal(result.rule, ".count.negative {");
  assert.deepEqual(result.classRenamed, ['  <p class="total"', ".total {", ".total.negative {"]);
  assert.ok(result.outline.some((text) => /\bMsg\b/.test(text)), result.outline.join());
  assert.equal(result.formatted, true);
  assert.equal(result.imported, true);
  assert.equal(result.moved, true);
  assert.deepEqual(result.renamed, { "counter.gleamfc": true, "panel.gleamfc": true });
});

async function completesPatterns(client, file, edit) {
  const cases = [
    ["{#case model.history}{:is |", "[] [_, ..]"],
    ["{#case model.history}{:is []}a{:is |}b{/case}", "[_, ..]"],
    ["{#if int.parse(model.draft) is |", "Ok(_) Error(_)"],
    ["<b {#if int.compare(1, 2) is |}id=\"a\"{/if}>b</b>", "order.Lt order.Eq order.Gt"],
    ["{#case Ok(model.count > 1)}{:is Ok(|", "True False"],
    ["{#case model.draft}{:is |}a{/case}", ""],
  ];
  for (const [typed, expected] of cases) {
    const whole = edit(`${typed.replace("|", "")}CUT`);
    const text = /\/(case|if)/.test(typed) ? whole.replace("CUT", "") : whole.replace(/CUT[^]*/, "");
    client.change(file, text);
    // blessing-perf: allow each case changes the same open file
    const list = await client.at("completion", file, text, typed);
    assert.equal(list.map((item) => item.label).join(" "), expected, typed);
  }
}
