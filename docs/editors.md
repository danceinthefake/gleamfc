# Editor support

<a id="editors-problem"></a>
## Problem

A `.gleamfc` file holds four languages: HTML-like markup, Gleam, CSS, and sometimes JavaScript. An editor that does not know the format shows the file as plain text. It also cannot go from an error to its line in the component file.

<a id="editors-concepts"></a>
## Concepts

Grammar
: A set of patterns that gives each piece of text a type, for example a keyword or a string. The editor gives each type a color.

Embedded language
: A language in a part of a file. The gleamfc grammars define only the markup. For Gleam, CSS, and JavaScript, they use the grammars that the editor already has.

| Editor | Folder | Gleam grammar |
| --- | --- | --- |
| VS Code | `editors/vscode` | The official Gleam extension. VS Code installs it with the gleamfc extension. |
| Vim 9.2 and Neovim 0.13 | `editors/vim` | `syntax/gleam.vim`, which comes with the editor. An older version must have this file. |

<a id="editors-vscode"></a>
## VS Code

The extension is not in the marketplace. Make a package and install it:

```sh
cd editors/vscode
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

The folder `editors/vim` is a normal Vim package. Make a link to it from the package folder of your editor. Run the command from the root of this repository.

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

<a id="editors-limits"></a>
## Limits

1. A grammar reads patterns and does not know the full structure of the file. A `<script>` tag is Gleam if it starts at column 1 and has no `src` or `type` attribute. It is also Gleam if it has the attribute `args`, `component`, or `lang="gleam"`. Each other `<script>` tag is JavaScript. The compiler does not use this rule. See [File structure](spec.md#spec-file).
2. There is no language server. Thus, completion, hover, and errors while you type are not available. See [Open items](spec.md#spec-open).

<a id="editors-proof"></a>
## Proof

```sh
cd editors/test
npm install
npm test
```

One table of cases, `cases.mjs`, tests all editors. Each case names a piece of text in `fixture.gleamfc` and the type that it must have. The VS Code test uses the same grammar engine as VS Code. The Vim test starts Vim and Neovim, and it skips an editor that is not installed. The tests also make sure that each example component ends in plain markup, and that the editors can read the errors of gleamfc and Gleam.
