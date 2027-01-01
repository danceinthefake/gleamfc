# gleamfc plan

<a id="plan-goal"></a>
## Goal

gleamfc (Gleam file components) is a community tool for Gleam. It lets you author Lustre views as single-file components. A single-file component is one `.gleamfc` file that looks like HTML: markup, a Gleam script, and a style. The [spec](spec.md#spec-problem) gives the reasons.

<a id="plan-constraints"></a>
## Constraints

1. Official Gleam tools load only `.gleam` files. Thus, gleamfc writes a real `.gleam` module for each `.gleamfc` file.
2. Ordinary Gleam logic stays in `.gleam` files.
3. The compiler is original. It contains no Svelte source code. The markup syntax is similar to Svelte, which is permitted for a public syntax.
4. The project does not use the Lucy mascot or the Gleam logo. The package names do not start with `gleam_`.
5. The front-end build uses the JavaScript target.

<a id="plan-phases"></a>
## Phases

| Phase | Result | Status |
| --- | --- | --- |
| 0. Project | A Gleam project named `gleamfc`, with git. `mise.toml` pins Gleam, Node.js, Erlang, and rebar3. | Done |
| 1. File format | The `.gleamfc` format, version 0. See [File structure](spec.md#spec-file). | Done |
| 2. Script extraction | The file parser takes the script out of the file. gleamfc writes it into a real `.gleam` module. | Done |
| 3. Markup compiler | Elements, attributes, events, text, `{#if}`, `{#each}`, `{#case}`, and component calls. | Done |
| 4. Scoped styles | The CSS scoper and one CSS file for all components. | Done |
| 5. Example | `examples/counter`: two components in a Lustre app, with render tests and a browser test. | Done |
| 5a. Rendering modes | CSR, SSR, and SSG. The CLI runs on both targets. Nested `<script>` and `<style>` are raw text elements. `gleamfc/hydration` passes the model to the client. `examples/fullstack` proves each mode in a browser. See [Rendering modes: CSR, SSR, and SSG](rendering-modes.md). | Done |
| 6. Component model | Stateless views by default. Opt-in local state with `<script component="tag-name">`: a Lustre component that renders on the server in a declarative shadow root and hydrates in the browser. See [Components with local state](spec.md#spec-stateful). | Done |
| 7. Developer comfort | `compile` shows Gleam errors at their place in the `.gleamfc` file. `watch` compiles again on each change. `{#each items as item (key)}` makes a keyed list. See [Error mapping](spec.md#spec-errors). | Done |
| 8. Editor support | Syntax highlighting and error lists for VS Code, Vim, and Neovim. See [Concepts](editors.md#editors-concepts) in the editor guide. | Done |
| 8c. Short syntax | Event modifiers, for example `on:input.debounce(300)`, `{:else}` for an empty `{#each}`, and `{@let name = value}`. See [Names for values](spec.md#spec-template-let). | Done |
| 8d. Server components | `examples/fullstack` runs a component file on the server, with one component for each visitor and one for all visitors. The compiler needed no change. See [Server components](rendering-modes.md#modes-live). | Done |
| 8a. Language server | Errors, hover, go to definition, and completion while you type, with a setup for Neovim. See [Language server](editors.md#editors-lsp). | Done |
| 8f. A larger example | `examples/tracker`: an issue tracker. The work on it found problems in form controls, events, and styles. Each of them is now fixed or is an error with a clear message. See [Values of form controls](spec.md#spec-template-forms). | Done |
| 8g. Optional arguments | `kind: String = "plain"` in `args` gives a default, and a component call can omit the argument. See [Optional arguments](spec.md#spec-template-optional). | Done |
| 8h. A server component app | `examples/chat`: a chat for more than one person, with one Erlang package. The work on it found that gleamfc removed spaces between words. See [Text and expressions](spec.md#spec-template-text). | Done |
| 8i. A search with random components | The program in `fuzz/` writes random components, and Chromium compares each one with plain HTML and with the original CSS. The problems that it found are fixed. See [Contracts](spec.md#spec-contracts). | Done |
| 8j. A habit tracker | `examples/habits`: an app that a person can use each day. It needed no change of the compiler. Typical mistakes of a new user showed messages that pointed to generated code, and they now point to the component file. See [Error mapping](spec.md#spec-errors). | Done |
| 8k. Short forms | The habit tracker and `examples/timer` showed code that was long or easy to get wrong. A form or a drag event takes a message, an ARIA attribute takes a `Bool`, a key has any type, `{#key}` starts markup again, and `element` registers its component. See [Events](spec.md#spec-template-events). | Done |
| 8l. The first hour of a new user | `init` prepares a project, and `dev` shows each change and each error in the browser. The program in `quickstart/` follows the README from an empty folder. See [A new project](spec.md#spec-cli-init). | Done |
| 8m. A tutorial | [Tutorial](tutorial.md): a shopping list in eight steps. A program in `quickstart/` does each step and compares the result with the text. | Done |
| 8n. An app of another person | We moved an open-source Lustre app with three pages to component files, and both versions gave the same pages. The work found SVG elements without their namespace, imports with a wrong position, and a Lustre version that was too new. See [Move a Lustre app to gleamfc](migrate.md). | Done |
| 8o. Small views in one file | `{#view name(args)}` and `<.name />`. See [Small views in one file](spec.md#spec-template-views). With one file for each part, the app of 8n went from 33 component files to 5 and gave the same pages. | Done |
| 8p. A second app of another person | We moved a project management app with two large forms, and both versions gave the same pages and sent the same requests. The work found version limits that were too high for older projects, and an import of the type `Element` that each component with `children` needed. See [Move a Lustre app to gleamfc](migrate.md). | Done |
| 8q. A formatter | `format` gives the script of each component file to `gleam format`, and the language server does the same in the editor. It also breaks long arguments. See [Format the component files](spec.md#spec-cli-format). The markup is not formatted. | Done |
| 8r. Rename and references | The language server renames a view, an argument, a slot, or another Gleam name in each file that uses it, and it lists the uses. It refuses a name that generated code needs. See [Rename a name](editors.md#editors-rename). | Done |
| 8s. Code actions | The language server offers the actions of `gleam lsp` in component files, for example to add an import, a pattern, or a function. See [Correct code with an action](editors.md#editors-actions). | Done |
| 8t. Completion in the markup | The language server completes components, arguments, HTML attributes, events, classes, and blocks. See [Complete the markup](editors.md#editors-completion). | Done |
| 8u. Hover in the markup | The language server explains components, arguments, HTML attributes, events, modifiers, classes, and blocks. See [Read about a name](editors.md#editors-hover). | Done |
| 8v. Outline of a file | The language server lists the types, the functions, the views, and the style rules of a component file. See [See the outline of a file](editors.md#editors-outline). | Done |
| 8w. Definition of a class | Go to definition works from a class in the markup to its rules in the style. See [Go to a definition](editors.md#editors-definition). | Done |
| 8x. Rename of a class | A rename changes a class in the markup and in the style of a component file. See [Rename a class](editors.md#editors-rename-class). | Done |
| 8y. A search with random edits | The program in `fuzz/` also edits the files of an example at random and asks the language server for everything. The problems that it found are fixed. See [Limits](editors.md#editors-limits). | Done |
| 8z. Import of one name | A code action imports a missing type or constructor from the project or from a dependency. See [Correct code with an action](editors.md#editors-actions). | Done |
| 8aa. Misspelled classes | The compiler shows a warning for a class that is one typing error away from a class of the style. See [Style block](spec.md#spec-style). | Done |
| 8bb. A full check | All programs in [Proof](how-it-works.md#how-proof) pass in a clean copy of the repository. The check found two problems, which are fixed: `dev` missed a change on a busy computer, and Gleam gave a warning for a file with only styles. | Done |
| 8cc. One command for all checks | `node check/run.mjs` runs all programs in a clean copy. See [Proof](how-it-works.md#how-proof). | Done |
| 8dd. A third app | We moved an app with a large SVG drawing. It showed that `format` damaged files with characters such as `—` if the project had an older standard library. The formatter is correct now, and it does not write a file if the result has a different meaning. The language server is also faster in large files. See [Proof](migrate.md#migrate-proof). | Done |
| 8ee. Attributes with a condition | `{#if}` in a tag, as in the markup. The app of step 8dd needed a helper function for this in six places. An absent attribute is an empty list and not `attribute.none()`, so it leaves nothing in the HTML. See [Attributes with a condition](spec.md#spec-template-attribute-if). | Done |
| 8ff. Default values and lists of attributes | `default_value`, `default_checked`, and `default_selected` give a field its first value, and `{..attributes}` adds a list. We needed both for an app of another person that a server renders. See [Values of form controls](spec.md#spec-template-forms). | Done |
| 8gg. A check of the examples in the documents | `node check/snippets.mjs` compiles them and compares the generated code that the text shows. The first run found five wrong examples and one wrong error position. See [Proof](how-it-works.md#how-proof). | Done |
| 8hh. All errors at once | `compile`, `watch`, and `dev` show the errors of Gleam also if a component file has a syntax error. They leave out the messages that can be wrong. See [Errors in more than one file](spec.md#spec-cli-errors). | Done |
| 8ii. All errors of one file | gleamfc shows all errors of a component file, not only the first one. One mistake gives one message. See [Errors in one file](spec.md#spec-cli-errors-one-file). | Done |
| 8jj. Missing quotes | If a string or a value has no closing quote, the message is at its first quote, not at a later line. See [Errors in one file](spec.md#spec-cli-errors-one-file). | Done |
| 8kk. Local state in a library | A component with local state can omit `args` if its view does not use the model. A style with only `:host` adds no scope class. An element in `{...}` and a missing `model` have a message with the correct syntax. See [Components with local state](spec.md#spec-stateful). | Done |
| 8ll. Patterns in conditions | `{#if user is Some(name)}` matches a pattern, in the markup and in a tag. Many views need only one of the two values of an `Option`, and `{#case}` then has an empty branch. See [Control blocks](spec.md#spec-template-blocks). | Done |
| 8mm. Action for a short condition | An editor action changes a `{#case}` with an empty branch to an `{#if}` with a pattern. Components from before step 8ll can use the short form with no work by hand. See [Correct code with an action](editors.md#editors-actions). | Done |
| 8nn. Action for a new view | An editor action moves selected markup into a `{#view}`. `gleam lsp` gives the arguments and their types. By hand, this is the slowest part of the work on a long file. See [Move markup to a new view](editors.md#editors-new-view). | Done |
| 8oo. Test with Gleam 1.20.0-rc1 | The complete check passes with the release candidate. gleamfc reads some messages of Gleam, and a test now fails if a version changes one of them. The test found two hints that did not appear in the editor. | Done |
| 8pp. Move a sixth app of another person | A server component on Erlang, moved in parts. The editor now also completes and explains the ordinary Gleam functions that a tag calls. The guide has a part about a move in parts. See [Move a large app in parts](migrate.md#migrate-parts). | Done |
| 8qq. Gleam functions with no import | The completion after `<` also offers the functions of modules that the file does not import, and adds the import. It leaves out each module that makes an import cycle. See [Complete the markup](editors.md#editors-completion). | Done |
| 8rr. Faster answers in large files | In a component file with 33,000 characters, a change and a completion need about 0.1 seconds together, less than half of the time before. Most of the time was in the split of a text into characters. | Done |
| 8ss. An app with a router | A seventh app of another person works in gleamfc, with a router, translations, forms, and web components. It showed three gaps: a handler that a call returns, generated names in messages, and no hint for `Option` with no import. | Done |
| 8tt. A new project with pages | `init --router` writes an app with two pages, their addresses, and a page for a wrong address. A [tutorial](pages.md) adds a page to it, and a program does each step. The files of `init` now pass `gleam format --check`. | Done |
| 8uu. A title for each page | `gleamfc/document.set_title` changes the title of the browser tab. Lustre has no function for it, and many apps have their own JavaScript. A `<title>` with no effect gives a warning. See [A title with loaded data](pages.md#pages-title). | Done |
| 8vv. The focus after a page change | `gleamfc/document.focus` moves the keyboard focus to the new page, so that a screen reader reads it and the Tab key continues there. See [Effects for the document](spec.md#spec-document). | Done |
| 8ww. Data from a server in the tutorial | The [tutorial](pages.md) loads the recipes, with a view for the wait, for an error, and for the data. The program does this step too, also with a slow and with a wrong answer. | Done |
| 8xx. A form in the tutorial | The [tutorial](pages.md) sends a new recipe to a small server. The form checks its fields, stops a second request, and keeps the text after an error. The program does this step too, also with a server that stopped. See [6. Send a form to a server](pages.md#pages-form). | Done |
| 8yy. Tests for an app | The guide [Test an app](testing.md) tests a function, a component, and the full app with the test functions of Lustre. These work with gleamfc components on both targets, so gleamfc has no test functions of its own. A program does each step of the guide. | Done |
| 8zz. A first test from `init` | `init` also writes a test for the first page, so `gleam test` works in a new project. The [tutorial](tutorial.md#tutorial-test) replaces it with a test for the shopping list. See [A new project](spec.md#spec-cli-init). | Done |
| 8aaa. Syntax of other frameworks | A warning tells the gleamfc form for `v-if`, `@click`, `key` on an element, `disabled="false"`, and similar mistakes that a browser hides. Errors and hints explain code from Svelte, React, and JavaScript. See [Attributes from other frameworks](spec.md#spec-template-other-syntax). | Done |
| 8bbb. Correct the syntax of other frameworks | A code action writes the gleamfc form for code from Svelte, React, or Vue, for example `on:click={save}` for `@click="save"`. A compile of the new text proves that the message is gone. See [Correct code with an action](editors.md#editors-actions). | Done |
| 8ccc. Correct all syntax of other frameworks | One code action corrects all these mistakes in a file, for example in a component that you paste from a different project. A file with an error also shows its warnings about them. See [Correct code with an action](editors.md#editors-actions). | Done |
| 8ddd. Real components of other frameworks | A test with 373 components of open-source Svelte and Vue projects showed which mistakes had no correction. The actions now also write `{#if}` for `v-if`, `{#each}` for `v-for`, and the call of a component with an uppercase name. A script in JavaScript has one clear message. See [Attributes from other frameworks](spec.md#spec-template-other-syntax). | Done |
| 8eee. A guide for Svelte and Vue | [Come from Svelte or Vue](from-svelte-or-vue.md) shows one app in the three forms and the steps to move a component. The work on it showed five messages that did not help, for example for `v-model` and `on:change` on a checkbox. They now name the correct form. | Done |
| 8fff. Bindings of Svelte and Vue | The actions also change `bind:value`, `bind:checked`, and `v-model` to the value and the event. The name of the message comes from the name of the state. A test with 65 components of open-source projects showed where the change is not clear, for example for a prop, and there is no action there. | Done |
| 8ggg. Missing messages | An action adds the messages that the markup uses to `Msg` and to `update`, with the types from Gleam. `Msg` can be in the script or in another module. In a test, messages were removed from five apps, and the action gave back the same types. | Done |
| 8hhh. Code of simple branches | For a message such as `DraftChanged(String)`, the action also writes the code of the branch, if the model has a field `draft: String`. If the script has a `Model` and no `update`, the action writes the function. In the examples and the moved apps, the rule fits nine messages, and the original code does the same for each one. | Done |
| 8iii. Text that is not complete | While a person types, the editor lists the names in Gleam code, although an end tag, a bracket, or an argument is missing. For code such as `name <>` or `f(a`, gleamfc gives its own message at the exact place. Before, Gleam reported the generated code. | Done |
| 8jjj. File with an error from the start | The editor lists the names in Gleam code also if the file has an error when you open it. The base is the generated module on the disk, or a module with only the script. | Done |
| 8kkk. Error above the cursor | The editor lists the names in Gleam code also if there is an error above the cursor. The question to Gleam has only the parts that can give names to the code at the cursor, so the answer is also faster in a large file. | Done |
| 8lll. Fast typing | The language server asks Gleam only one question about unfinished code at a time, and only the newest one waits. It also skips a text if a newer one is already there. Before, each list waited for all older ones, up to 15 seconds in a large file. | Done |
| 8mmm. Time of one list | The language server compiles a complete text only one time for a list of names, not two times. It also finds the positions in a file faster. A list takes about 120 ms in a small app, before 150 to 180 ms. `gleam lsp` needs about 70 ms of that to check the project. | Done |
| 8nnn. Module and value with one name | If a module and a value have the same name, such as `issue`, the list after the dot has the names of both. Before, a finished `{issue.status_name(status)}` gave only the names of the module. | Done |
| 8ooo. List in patterns | After `{:is ` and after ` is ` in an `{#if}`, the editor lists the patterns that fit, for example `Todo` and `Done`. The list leaves out the patterns of the other branches. It also works in a pattern, such as `{:is Ok(`. `gleam lsp` has no such list, so gleamfc uses its action "Add missing patterns". | Done |
| 8ppp. No edits for an earlier text | After some errors, `gleam lsp` does not compile a changed module, but it still offers actions with the places of the earlier text. Such an action damages the file. gleamfc now follows which text Gleam compiled. It offers an action, and permits a rename, only if that is the newest text. | Done |
| 8qqq. Test with Gleam 1.20.0 | The complete check passes with the final version of 1.20.0 and with 1.19.2. | Done |
| 8e. Language server in VS Code | The VS Code extension starts the language server. | Open |
| 8b. Slots | `{#slot name}` gives markup to an argument of a component call. The compiler scopes nested CSS rules, and it reports markup that a browser changes. See [Slots](spec.md#spec-template-slots). | Done |
| 9. Release | [gleamfc](https://hex.pm/packages/gleamfc) 0.1.0 is on Hex since 2027-01-01. See the [changelog](../CHANGELOG.md). | Done |

<a id="plan-decisions"></a>
## Decisions for version 0

| Topic | Decision | Reason |
| --- | --- | --- |
| File shape | Like HTML: top-level markup, with `<script>` and `<style>` blocks. No `<template>` wrapper. | The file reads like an HTML page, as in Svelte. |
| View signature location | The `args` attribute of `<script>`. | Svelte also configures a component in script attributes. |
| Template syntax | `{expr}`, `{#if}`, `{#each}`, `{#case}`, `{@render}`, `on:event`. | Similar to Svelte. `{#case}` adds Gleam pattern matching. |
| View parameters | gleamfc adds a label to each parameter. | The author controls the types. Calls can use labels. |
| Components | A tag with a dot, for example `<button.view />`, calls a function. | It is explicit and needs no name lookup. |
| Styles | Scoped by default, with `:global(...)` and `<style global>`. | Single-file components usually have scoped styles. |
| Output | Formatted with `gleam format`. Committed to git. | `gleam format --check` passes, and a fresh clone builds. |
| Runtime | No gleamfc runtime for views. The output calls Lustre only. gleamfc depends on Lustre for its small helpers, for example `gleamfc/hydration` and `gleamfc/document`. | Lustre stays the single runtime. |
| Targets | The views and the CLI work on JavaScript and Erlang. | SSR on the BEAM needs the same views on the server. |
| SSR server | `mist` on the BEAM, in the example. | It is the main Gleam server stack. |
| SSG | A small Gleam build module that writes `dist/`. No new dependency. | Static pages need only `to_document_string` and file writes. |
| Component model | Stateless by default. Local state is opt-in with the `component` attribute, as a Lustre component. | Stateless views are the Lustre way. Lustre components add local state and still work with SSR and SSG through declarative shadow DOM. |
| Error mapping | Find each markup expression in both files with white space ignored. Map script lines by text. | Positions stay exact after `gleam format`, with no change to the Gleam compiler. |
| Watch mode | Compare the files by content, each 300 milliseconds. | The standard library has no file events. A content check also finds two saves in the same second. |
| Keyed lists | A key in parentheses at the end of the `{#each}` header, as in Svelte. It generates `keyed.fragment`. | A component with local state must keep its state when a list changes order. |
| License | MIT. | Lustre and Svelte use MIT. It is short, and Hex accepts it. |
| Slots | Each slot is a labeled argument. A slot with parameters is a function. | A component stays an ordinary Gleam function, and the Gleam compiler makes sure that the slots are complete. |
| Small views in one file | `{#view pill(text: String)}`, called as `<.pill />`, as a public function. | The tag form keeps named arguments, slots, and `children`, so there is one way to call a component. The dot keeps a view apart from an HTML element. |
| Markup that a browser changes | An error, not a warning. | Without it, hydration replaces all rows of a table that has no `<tbody>`. |
| Event modifiers | The names of the Lustre functions, for example `prevent_default`. | The Lustre documentation then explains each modifier. |
| Place of `{@let}` | Only before all other content of its element or block. | The name is then valid in all of the content, and the tag adds no node. |
| Editor grammars | Define only the markup. Embed the Gleam, CSS, and JavaScript grammars of the editor. | The colors of Gleam code are the same as in a `.gleam` file, and there is no second Gleam grammar to maintain. |
| Language server | A program between the editor and `gleam lsp`. It changes only the positions. | The types and the errors come from the Gleam compiler, and gleamfc needs no type checker. |
| `value` of `<select>` | An error. | HTML ignores it, and a browser then selects the wrong option. `selected` on each option works in each rendering mode. |
| Defaults of arguments | A public function for each default, in the module of the component. | The default can use private names, and the Gleam compiler still makes sure that each call is complete. |
| Scope class in nested rules | `:where(.class)`, not `.class`. | The class of the outer rule already counts. A second one lets a nested rule win against a rule that must win. |
| Names of keyframes | Scoped, with `:global(name)` for the old behavior. | Two components with the same name changed each other's animation. |
| Line breaks in text | A line break next to text is one space. A line break between two tags is nothing. | Words on two lines must not join. A space between all tags adds nodes that no reader sees. |
| Unused selectors | A warning, only if no element can match. | A wrong warning is worse than a missing one. |
| Boolean attributes | An expression for `disabled`, `hidden`, and similar attributes is a `Bool`. | In HTML, `disabled="false"` still disables the element. A type error is better than this trap. |
| ARIA attributes | `aria-pressed={on}` and the other attributes that are true or false take a `Bool`. With quotes, the value is a `String`. | Three of the five examples needed a `case` expression that changes a `Bool` to `"true"` or `"false"`. |
| Event handlers | A handler is a message for each event that has no usual value. `on:submit={Sent(_)}` gets the fields of the form, and `.decode` marks a decoder. | A new user writes `on:submit={Saved}` and `on:dragend={Ended}` first. `_` has the same meaning in Gleam. |
| Development server | `dev` uses the server of Lustre Dev Tools and puts gleamfc in its build. | The server is good, and a second one is more code to maintain. With `watch` and the server at the same time, the browser missed 12 of 16 fast changes. With one build, it missed none. gleamfc writes the styles before the modules, because the server looks only at the last file that changed. |
| Numbers in text | `{expr}` takes a `String` only. Write `{int.to_string(count)}` for a number. | gleamfc does not know the types. If it accepts each type, Gleam no longer reports a wrong value there. |
| Unknown character references | An error, not text. | Before, `&copy;` was in the page as text, with no warning. |
| Modules without a component file | A warning for `build` and an error for `check`. gleamfc deletes no file. | A user can keep a generated module on purpose. |
| Hydration safety | Empty branches are `fragment([])`, and adjacent text is one text node. | `none()` and split text nodes do not match the server HTML. The browser test found both problems. |

<a id="plan-open"></a>
## Open questions

No question is open for version 0.

<a id="plan-proof"></a>
## Proof

The [Proof](how-it-works.md#how-proof) section of the guide lists the commands that prove each phase that is done.
