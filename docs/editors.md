# Editor support

<a id="editors-problem"></a>
## Problem

A `.gleamfc` file holds four languages: HTML-like markup, Gleam, CSS, and sometimes JavaScript. An editor that does not know the format shows the file as plain text. It also cannot go from an error to its line in the component file.

<a id="editors-concepts"></a>
## Concepts

- **Grammar.** A set of patterns that gives each piece of text a type, for example a keyword or a string. The editor gives each type a color.
- **Embedded language.** A language in a part of a file. The gleamfc grammars define only the markup. For Gleam, CSS, and JavaScript, they use the grammars that the editor already has.
- **Language server.** A program that gives an editor errors, types, and completion while you type. The editor starts it and sends each change to it. Gleam has its own language server, `gleam lsp`, but it reads only `.gleam` files.

| Editor | Folder | Gleam grammar |
| --- | --- | --- |
| VS Code | `editors/vscode` | The official Gleam extension. VS Code installs it with the gleamfc extension. |
| Vim 9.2 and Neovim 0.13 | `editors/vim` | `syntax/gleam.vim`, which comes with the editor. An older version must have this file. |

<a id="editors-vscode"></a>
## VS Code

The extension is not in the marketplace. Get a copy of the gleamfc repository, make a package, and install it:

```sh
git clone https://github.com/danceinthefake/gleamfc.git
cd gleamfc/editors/vscode
npx @vscode/vsce package --allow-missing-repository
code --install-extension gleamfc-0.1.0.vsix
```

To see the errors of gleamfc and Gleam in the Problems panel, add this task to `.vscode/tasks.json` in your project:

```json
{
  "version": "2.0.0",
  "tasks": [
    {
      "label": "gleamfc watch",
      "type": "shell",
      "command": "gleam run -m gleamfc -- watch",
      "isBackground": true,
      "problemMatcher": ["$gleamfc", "$gleamfc-gleam"]
    }
  ]
}
```

<a id="editors-vim"></a>
## Vim and Neovim

The folder `editors/vim` is a normal Vim package. Get a copy of the gleamfc repository, and make a link to the folder from the package folder of your editor. Keep the copy, because the editor reads it. To get a new version, run `git pull` in the copy.

```sh
git clone https://github.com/danceinthefake/gleamfc.git
cd gleamfc
```

For Neovim:

```sh
mkdir -p ~/.local/share/nvim/site/pack/gleamfc/start
ln -s "$PWD/editors/vim" ~/.local/share/nvim/site/pack/gleamfc/start/gleamfc
```

For Vim:

```sh
mkdir -p ~/.vim/pack/gleamfc/start
ln -s "$PWD/editors/vim" ~/.vim/pack/gleamfc/start/gleamfc
```

In a component file, `:make` runs `gleam run -m gleamfc -- compile`. The cursor goes to the first error in the `.gleamfc` file, and `:copen` shows all of them.

<a id="editors-lsp"></a>
## Language server

The command `gleam run -m gleamfc -- lsp` starts the language server of gleamfc. It gives these functions in a component file:

- errors of gleamfc and Gleam while you type, before you save the file
- the type and the documentation of the name below the cursor, also in the markup, see [Read about a name](#editors-hover)
- an outline of the file, see [See the outline of a file](#editors-outline)
- go to definition, also from a tag such as `<panel.view>` to its component file, see [Go to a definition](#editors-definition)
- a list of all uses of a name
- rename, in component files and in ordinary `.gleam` files, and of a class in the markup and the style
- completion in Gleam code and in the markup, with the import that a name needs, see [Complete the markup](#editors-completion)
- the parameters of the function that you call
- code actions, for example to add an import that is not there, see [Correct code with an action](#editors-actions)
- formatting of the script and the arguments, see [Format the component files](spec.md#spec-cli-format)

The server compiles the text of the editor in memory. It gives the generated module to `gleam lsp` and changes each position in the answers. Thus, all types and errors come from the Gleam compiler.

```mermaid
flowchart LR
  A["Editor"] -- "panel.gleamfc" --> B["gleamfc lsp"]
  B -- "panel.gleam, in memory" --> C["gleam lsp"]
  C -- "position in panel.gleam" --> B
  B -- "position in panel.gleamfc" --> A
```

<a id="editors-lsp-neovim"></a>
### Setup in Neovim

The setup needs Neovim 0.11 or later and the package from [Vim and Neovim](#editors-vim). Do these steps:

1. Make sure that gleamfc is a dependency of your project.
2. Run `gleam build` one time in your project.
3. Add this line to your `init.lua`:

```lua
vim.lsp.enable('gleamfc')
```

4. Open a component file.

To format a component file each time you save it, add this too:

```lua
vim.api.nvim_create_autocmd('BufWritePre', {
  pattern = '*.gleamfc',
  callback = function() vim.lsp.buf.format({ name = 'gleamfc' }) end,
})
```

To see the completion list while you type, add this too. Without it, press `<C-x><C-o>` to see the list.

```lua
vim.api.nvim_create_autocmd('LspAttach', {
  callback = function(event)
    local client = vim.lsp.get_client_by_id(event.data.client_id)
    if client.name == 'gleamfc' then
      vim.lsp.completion.enable(true, client.id, event.buf, { autotrigger = true })
    end
  end,
})
```

<a id="editors-completion"></a>
### Complete the markup

The server gives a list of the names that fit at the cursor. The table uses `|` for the cursor.

| You type | The list has |
| --- | --- |
| `<\|` | The components of the project, the small views of the file, and the HTML elements. If a component has no import, the item adds it. |
| `<button.view \|` | The arguments that the call does not have, with their types and defaults |
| `<clock.element \|` | The attributes and the events of a component with local state, and the usual attributes |
| `<input \|` | The attributes of the element, the events, and the `class:` conditions |
| `on:click.\|` | The event modifiers |
| `class="\|"` | The classes in the style of the file |
| `{#\|`, `{:\|`, `{/\|`, `{@\|` | The blocks that are possible there |
| `{#slot \|` | The arguments that can get markup |
| `</\|` | The tag that is open |

The list also has the functions of `.gleam` modules that a tag can call, from the project and from its dependencies. Such a function is public, returns an `Element`, and has a label for each argument. If its module has no import, the item adds it.

The list does not have a component or a function whose module imports your file, because Gleam does not permit an import cycle.

In Gleam code, for example in `{model.}`, the list comes from `gleam lsp`.

You do not have to write the end of a tag or a block first. After `<p class={string.append(model.`, the list has the fields of the model, although a `)`, a `}`, and the end tag are missing. For the question to `gleam lsp`, the server closes all that is open at the cursor. It also leaves out the finished parts above the cursor, because they give no names to the code there. If a component call does not have all its arguments yet, the server also adds them. It does this only for the question and does not change your file.

This also works if the file has an error when you open it. If the file has no generated module yet, the server writes one that has only your script. The next `compile` replaces it.

Thus, an error at a different place does not stop the list, also if it is above the cursor. In Gleam code, these errors can still stop it:

- an error in the same tag or in the same braces
- an error in an open item around the cursor that gives names, for example in `{#each}` or in the arguments of a component
- an error in the script

The help for the arguments of a function works in the same way.

If you type faster than the server can answer, it skips the older questions and texts, and it answers the newest question. Thus, the list does not stay behind your text.

In a pattern, for example after `{:is ` or after `{#if status is `, the list has the patterns that fit the value, such as `Todo` and `Done`. It does not have the patterns of the other branches, unless these branches have all of them. It also works for a part of a pattern, for example in `{:is Ok(`. `gleam lsp` has no list for a pattern, so gleamfc asks for its action "Add missing patterns". If the script does not import the module of the type yet, the item adds the import. A type such as `String` has no list of patterns, so the list is empty. In the patterns of an `{#each}` and of a `{@let}`, and in a pattern in Gleam code, there is no list.

The list does not have names that only your project knows, for example a `data-` attribute or a custom element from a different library. You can write them, because the compiler accepts each name.

<a id="editors-hover"></a>
### Read about a name

Put the cursor on a name to read about it. In Neovim, press `K`. The table shows the text for each name in the markup.

| Name | The text has |
| --- | --- |
| A component or a small view | The arguments with their types and defaults, the comment of the view, and the file |
| A Gleam function that a tag calls | The arguments with their types, the `///` comment, and the file |
| A component with local state | Its attributes and its events |
| An argument or a slot | The type and the default |
| An HTML element or attribute | The type that the attribute takes, and a link to the MDN reference |
| An event | The value that the message gets |
| An event modifier | The effect of the modifier |
| A class | The rules in the style of the file that have this class |
| A block, for example `{#each}` | A short example and the effect |

The comment of a view is an HTML comment at the start of its file, or directly before its `{#view}`:

```html
<!-- A button with one line of text. -->
<script args="label: String">
</script>

<button>{label}</button>
```

These texts also show if the file has an error. In Gleam code, the text comes from `gleam lsp`.

<a id="editors-definition"></a>
### Go to a definition

In Neovim, put the cursor on a name and press `<C-]>`. Press `<C-t>` to go back.

- From a tag, you go to the component file or to the `{#view}`.
- From a class, you go to its rule in the style of the file. This works in `class="card"` and in `class:active={...}`. If the class has more than one rule, you go to the first one. To see a list of all rules, run `:lua vim.lsp.buf.definition()`.
- From a name in Gleam code, you go to its definition. The position comes from `gleam lsp`.

If the file has an error, the definition of a class still works.

<a id="editors-outline"></a>
### See the outline of a file

The outline is a list of the parts of a component file. In Neovim, press `gO` to open it, and press Enter on an item to go there. The list has these items, in the order of the file:

- the types of the script, with their constructors and fields
- the functions and the constants of the script
- `view`, which is the main markup
- each `{#view}`
- the rules of the style

The outline also works if the file has an error.

<a id="editors-rename"></a>
### Rename a name

An argument of a view has its name in the file of the view and in each call. To change it in all files, do these steps in Neovim:

1. Save all files, and run `compile` if `watch` or `dev` does not run.
2. In a component file, put the cursor on the name.
3. Press `grn`, and write the new name.
4. Run `:wa` to save all changed files.

The rename changes the declaration, the uses in the markup and in the script, the attributes and the slots in the calls, and the closing tags. It also changes the ordinary `.gleam` files that use the name. Press `grr` to see the uses of a name before you change it.

The server refuses a rename in these cases, and it changes no file:

- Generated code needs the name, for example `view`, `init`, or `update`. A call that has markup inside its tag also needs the name `children`.
- The name comes from Gleam or from a package.
- A component file that uses the name has an error that gleamfc reports.
- A module of the project has a syntax error, or its imports form a cycle. `gleam lsp` then answers for an earlier text, and its places can be wrong.
- `gleam lsp` cannot read the new text of an open component file. This occurs if an import of the file has an error, or if the file has two functions or types with one name.

Start the rename in a component file. If you start it in a `.gleam` file, the Gleam language server changes the generated module and not the component file.

`gleam lsp` 1.19 and 1.20 omit some places in a guard and before a type alias, and gleamfc adds them. One place remains: a field of a field in a guard, for example `status` in `if model.job.status == Done`. The compiler then reports it. In a guard, start the rename at a variable or at a field, not at a constructor such as `Done`.

<a id="editors-rename-class"></a>
### Rename a class

A class has its name in the markup and in the style. To change it in both, put the cursor on the class and press `grn`. The cursor can be in `class="card"`, in `class:card={...}`, or on a selector such as `.card`. Press `grr` to see all places of the class in the file.

The server refuses the rename in these cases, and it changes nothing:

- The style of the file has no rule for the class.
- The class is global, because other files can use it.
- The markup has no direct use of the class. For example, in `class="{kind}"`, the name comes from an expression.
- An expression in the value of `class` has the name in a string, for example `class={case is_done { True -> "done" False -> "" }}`.
- The file already has a class with the new name.
- The file has an error that gleamfc reports.

The server does not see a class name that a function or a caller makes. If the markup has a direct use of the class and also gets the same name from an argument, change the argument by hand.

<a id="editors-actions"></a>
### Correct code with an action

A code action is a change that the server offers for the code below the cursor. In Neovim, press `gra` to see the actions, and select one. These examples are frequent:

- **Import a module.** For `{int.to_string(count)}` with no import, the action adds `import gleam/int` to the script. If the file has no script, the action makes one.
- **Import a name.** For `Some(1)` or the type `Model` with no import, the action adds `import gleam/option.{Some}` or adds the name to the import that is there. If more than one module has the name, there is one action for each module.
- **Add a message.** You can write the markup first, for example `on:input={DraftChanged}`, and then add `DraftChanged(String)` to the script. See [Add the messages of the markup](#editors-messages).
- **Correct a class.** If gleamfc shows a warning for a misspelled class, the action changes it to the class of the rule. If no element uses the class of the rule, a second action changes the rule. See [The style block](spec.md#spec-style).
- **Correct the syntax of another framework.** If gleamfc shows a message for code from Svelte, React, or Vue, the action writes the gleamfc form. For example, it changes `@click="save"` to `on:click={save}`, `className` to `class`, and `{#for item in items}` to `{#each items as item}` with its end tag. It also moves a `key` from an element to the `{#each}` around it, and writes `{#if}`, `{:else}`, and `{#each}` for `v-if`, `v-else`, and `v-for`. For a component with an uppercase name, such as `<DropdownMenu />`, it writes `<dropdown_menu.view />`. The import of that module needs its own action. For `bind:value={draft}` and `v-model="draft"`, it writes `value={model.draft} on:input={DraftChanged}`. The message `DraftChanged(String)` needs its own action. See [Attributes from other frameworks](spec.md#spec-template-other-syntax).
- **Correct all code from another framework.** If you paste a component from a different project, it can have many of these mistakes. Put the cursor on one of them, and select "Correct all 5 mistakes from other frameworks in this file". The number tells you how many mistakes the action corrects. The messages that stay need your decision. See [Move your own component](from-svelte-or-vue.md#switch-steps).
- **Add missing patterns.** In a `{#case}` block, the action adds an empty `{:is}` branch for each pattern that is not there.
- **Change a `{#case}` to an `{#if}`.** If a `{#case}` has two branches and one of them is empty, the action writes the short form, for example `{#if user is Some(name)}`. Put the cursor on a tag of the block. See [Control blocks](spec.md#spec-template-blocks).
- **Move markup to a new view.** Select one or more full elements or blocks, and press `gra`. The action moves them into a `{#view}` with an argument for each value that they use, and writes the call. See [Move markup to a new view](#editors-new-view).
- **Generate a function.** For `{format(price)}` with no function `format`, the action adds the function to the end of the script. Its body is `todo`.

gleamfc makes the actions for one name, for a message, for a class, for another framework, for an `{#if}`, and for a new view. The action for another framework also works in a file with an error. gleamfc compiles the new text and offers the action only if the messages prove that the change is good. If a value is JavaScript that cannot be Gleam, for example `:class="{ active: on }"`, there is no action. There is also no action for an element with `v-if` and `v-for`, because Vue 2 and Vue 3 read it in different ways. gleamfc offers the `{#if}` only if the page stays the same. Thus, there is no action if the empty branch has a comment, or if Gleam reports a missing pattern. After the change, an import such as `None` can be unused, and Gleam then has an action to remove it.

For a name, gleamfc looks for public types and constructors in your project and in the dependencies of your `gleam.toml`. It omits the internal modules of a dependency, and each module that already imports your component. The other actions come from `gleam lsp`, and gleamfc changes their edits to the component file. gleamfc does not offer an action of `gleam lsp` in these cases:

- An edit has no place in the component file, because it changes only generated code.
- The new text has an error that gleamfc reports.
- `gleam lsp` did not read the newest text of the file, because of an error in this file or in a different one. The action can then damage the file. The cause is a syntax error, an import with an error, an import cycle, or two functions or types with one name. Correct the error, and the actions come back.
- The action gives a new name to an argument of a view. Use [Rename a name](#editors-rename) for that, because it also changes the calls.

`gleam lsp` 1.19 and 1.20 have some actions that give wrong code, for example "Pattern match on value" at a function capture. The same occurs in an ordinary `.gleam` file. If an action gives an error, undo it.

<a id="editors-messages"></a>
### Add the messages of the markup

If the markup uses a message that `Msg` does not have, Gleam reports an unknown constructor. In Neovim, put the cursor on the message, press `gra`, and select "Add the message `DraftChanged(String)`". If more messages are missing, one more action adds them all.

For example, this script had only the message `Cleared`. The action for all missing messages added the last two messages to `Msg`, and the last two branches to `update`:

```html
<script args="model: Model">
pub type Model {
  Model(draft: String, tasks: List(String))
}

pub type Msg {
  Cleared
  DraftChanged(String)
  Added
}

pub fn update(model: Model, msg: Msg) -> Model {
  case msg {
    Cleared -> Model(..model, draft: "")
    DraftChanged(draft) -> Model(..model, draft:)
    Added -> todo
  }
}
</script>

<input value={model.draft} on:input={DraftChanged} />
<button on:click={Added}>Add</button>
<button on:click={Cleared}>Clear</button>
```

The type `String` comes from the event. Write the code for `Added` in place of `todo`.

The action writes the code of a branch only if the message gives a new value to a field of the model:

- The message is the name of the field with a word such as `Changed`, `Typed`, `Toggled`, `Picked`, or `Selected`. For a `Bool`, the field can also start with `is_` or `has_`. For example, `SoundToggled(Bool)` fits the field `has_sound`.
- The message has one value, and its type is the type of the field.
- `update` returns the model, or the model with an effect. For an effect, the action writes `effect.none()`.

`Msg` can be in one of three places:

- **In the script.** The action changes the script, as in this example.
- **In a Gleam module that the script imports,** for example `app/state`. The action changes that module and adds the import of the message. Save the module after the action, because Gleam reads it from the disk.
- **In no place.** The action adds the type `Msg` with the message to the script. If the script has a type `Model` and no `update`, the action also writes `update`.

There is no action if the script imports more than one module with a type `Msg`, or if Gleam cannot find the type of a value in the message. The action adds no branch if `update` has no `case` for the message, or if that `case` has a branch for all other messages, such as `_ ->`.

<a id="editors-new-view"></a>
### Move markup to a new view

A long file is easier to read if its parts have names. In Neovim, select the lines of an element with `V`, press `gra`, and select "Move to a new view `part`". For example, select the `<li>` in this file:

```html
<script args="tasks: List(Task)">
import task.{type Task}
</script>

<ul>
  {#each tasks as task}
    <li class="task">{task.title}</li>
  {/each}
</ul>
```

The result is a small view in the same file. See [Small views in one file](spec.md#spec-template-views).

```html
<script args="tasks: List(Task)">
import task.{type Task}
</script>

<ul>
  {#each tasks as task}
    <.part task={task} />
  {/each}
</ul>

{#view part(task: Task)}
  <li class="task">{task.title}</li>
{/view}
```

Then put the cursor on `part`, and press `grn` to give the view a good name.

`gleam lsp` finds the values and their types. gleamfc gives it a trial module for that and then compares the generated code, so the page stays the same. There is no action in these cases:

- The selection is only a part of an element, or only text.
- The file has an error. Gleam then does not know all types.
- The markup after the selection uses a name of a `{@let}` in the selection.
- A value has a private type of the script. A `{#view}` is public, so make the type public first.
- The selection is in a `<pre>`, or has a `<script>` or a `<style>` of the file.

<a id="editors-lsp-other"></a>
### Setup in other editors

An editor that can start a language server can use gleamfc. Use the command `gleam run --no-print-progress -m gleamfc -- lsp`. Start it in the folder that has the `gleam.toml` file.

The VS Code extension does not start the server yet. Use the task in [VS Code](#editors-vscode) to see the errors.

<a id="editors-limits"></a>
## Limits

1. A grammar reads patterns and does not know the full structure of the file. A `<script>` tag is Gleam if it starts at column 1 and has no `src` or `type` attribute. It is also Gleam if it has the attribute `args`, `component`, or `lang="gleam"`. Each other `<script>` tag is JavaScript. The compiler does not use this rule. See [File structure](spec.md#spec-file).
2. The language server does not write the CSS file, and it does not update a generated module that exists. Use `watch` or `compile` for that. If a new component has no module, the server writes the module one time, because `gleam lsp` cannot find it in memory.
3. If the text has an error that gleamfc reports, code actions, and the hover and the completion in Gleam code, give no answer until you correct it. The outline continues to work, and so do hover and completion in the markup.
4. The server shows only the errors of component files. The Gleam language server of your editor shows the errors of `.gleam` files.
5. "Import a name" is only for types and constructors. For a function or a constant, for example `to_string`, write the module name before it. The action for the module then adds the import. In a `.gleam` file, the action is not available, because gleamfc is not its language server.

<a id="editors-proof"></a>
## Proof

```sh
cd editors/test
npm install
npm test
```

One table of cases, `cases.mjs`, tests all editors. Each case names a piece of text in `fixture.gleamfc` and the type that it must have. The VS Code test uses the same grammar engine as VS Code. The Vim test starts Vim and Neovim, and it skips an editor that is not installed. The language server test, `lsp.test.mjs`, starts the server in `examples/counter` on JavaScript and on Erlang. It makes errors, asks for types, definitions, completion, and formatting, and compares each position. It then does the same in Neovim with the setup above. Run `gleam build` in the example first. The tests also make sure that each example component ends in plain markup, and that the editors can read the errors of gleamfc and Gleam.
