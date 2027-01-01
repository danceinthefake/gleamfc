# Random components

A test with a fixed example finds only the errors that its author expects. This program writes random components and compares each one with plain HTML and CSS in Chromium.

The generator makes two texts at the same time: the `.gleamfc` file, and the HTML that the [specification](../docs/spec.md) promises for it. It does not make one from the other. Thus, an error in the compiler gives a difference.

| Check | What it compares |
| --- | --- |
| `markup` | The HTML from the server, the page that the browser renders, and the page after hydration. It makes sure that hydration changes no node, that each click sends the correct messages, and that Erlang and JavaScript give the same HTML. It also makes sure that `format` accepts each file and does not change the generated modules. One third of the components have local state. |
| `styles` | The computed style of each element with the original CSS and with the generated CSS. It also makes sure that no element matches a selector that has an "unused" warning. |
| `positions` | The place of each string in the component file and the place that the source map gives for it. |
| `broken` | Files with random errors. The compiler must not crash, must stop in 2 seconds, and must give each error a position in the file. |
| `errors` | Files with a known set of errors. The compiler must report each of them at the correct place, and no other error. |
| `editor` | The language server, during random edits of a copy of one example. Each place in an answer must be in its file, a rename must replace only the name, and an action that moves code must keep that code. After the edits, the correct files must have no errors, and the answers must be the same as before. |

## Run it

Run `mise install` in the repository root and `npm install` in this directory first. Then run:

```sh
node run.mjs
```

The program prints a seed. The same seed always gives the same components.

| Option | Meaning |
| --- | --- |
| `--seed=NUMBER` | Use the components of an earlier run. |
| `--count=NUMBER` | The number of components for each check, or the number of edits in `editor`. The default is 200. |
| `--only=CHECK` | Run only one check. |

If a check fails, it prints the component file in `build/` and the first difference. Make the file smaller by hand, and then add a unit test for the problem.

## Files

| File | Job |
| --- | --- |
| `run.mjs` | The command and the checks. |
| `editor.mjs` | Edits the files of an example and asks the language server. |
| `markup.mjs`, `expressions.mjs`, `styles.mjs` | The generators. |
| `random.mjs` | Random numbers with a seed. |
| `project.mjs` | Writes the Gleam project in `build/` and compiles it. |
| `browser.mjs`, `page.mjs` | Start Chromium, and compare the pages in it. |

## Limits

`errors` uses only mistakes that do not hide the text after them. The unit tests in `test/errors_test.gleam` have the others.

In `editor`, the time of each answer can change the result. Thus, run a seed that fails more than one time.

The generator uses no `[class]` selector, because the scope class changes its meaning. It does not use `{@let}` in a `<pre>`, debounce, or throttle.

If an expression has a comment, `gleam format` can move the comment across an operator. The source map then has no position. Thus, `positions` uses no comments.
