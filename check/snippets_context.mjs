// What the code examples of the documents need to compile. An example shows
// only the interesting part, so its names are defined here.

// NAMES -----------------------------------------------------------------------

export const names = {
  /** A definition for each name that an example uses. */
  values: {
    attributes: "pub const attributes = []",
    busy: "pub const busy = True",
    c: "pub const c = True",
    child: 'pub fn child() { element.text("child") }',
    choice: 'pub const choice = "a"',
    closed: "pub const closed = True",
    count: "pub const count = 3",
    d: "pub const d = True",
    expr: 'pub const expr = "text"',
    id: 'pub const id = "a"',
    is_active: "pub const is_active = True",
    is_on: "pub const is_on = True",
    is_open: "pub const is_open = True",
    items: 'pub type Item {\n  Item(id: Int)\n}\n\npub const items = [Item(id: 1), Item(id: 2)]',
    k: "pub const k = 1",
    kind: 'pub const kind = "plain"',
    name: 'pub const name = "Ada"',
    on: "pub const on = True",
    price: "pub const price = 5",
    size: 'pub const size = "9"',
    text: 'pub const text = "text"',
    url: 'pub const url = "/next"',
    user: 'pub const user = Some("Ada")',
    v: "pub type Pattern {\n  P\n}\n\npub const v = P",
    value: 'pub const value = Some("x")',
    w: 'pub const w = "9"',
    x: 'pub const x = "x"',
    xs: 'pub const xs = ["x"]',
    y: 'pub const y = "y"',
  },
  /** The messages, with the types of their fields. */
  messages: {
    Changed: "(String)",
    ClockFinished: "",
    Clicked: "",
    Increment: "",
    Msg: "",
    Next: "",
    Saved: "",
    Search: "(String)",
    Selected: "",
    Sent: "(List(#(String, String)))",
    Toggled: "(Bool)",
    Typed: "(String)",
  },
  imports: {
    attribute: "lustre/attribute",
    button: "optional/button",
    clicker: "helpers/clicker",
    clock: "helpers/clock",
    decode: "gleam/dynamic/decode",
    element: "lustre/element",
    event: "lustre/event",
    html: "lustre/element/html",
    hydration: "gleamfc/hydration",
    int: "gleam/int",
    lustre: "lustre",
    result: "gleam/result",
    None: "gleam/option.{None, Some}",
    Some: "gleam/option.{None, Some}",
  },
};

// MODULES ---------------------------------------------------------------------

/** Modules that the examples import. */
export const modules = {
  "src/helpers/clicker.gleam": `import lustre
import lustre/effect
import lustre/element
import lustre/element/html

pub fn element(attributes, children) -> element.Element(msg) {
  html.div(attributes, children)
}

pub fn component() {
  lustre.component(fn(_: Nil) { #(Nil, effect.none()) }, fn(model, _: Nil) { #(model, effect.none()) }, fn(_) { html.div([], []) }, [])
}
`,
  "src/helpers/clock.gleam": `import lustre/element/html

pub fn element(attributes, children) {
  html.div(attributes, children)
}
`,
  "src/helpers/panel.gleamfc": `<script args="title: Element(msg)"></script>
{@render title}
`,
  "src/task.gleam": `pub type Task {
  Task(title: String)
}
`,
  "src/shop/state.gleam": `pub fn init(_flags: Nil) -> Int {
  0
}

pub fn update(model: Int, _msg: Nil) -> Int {
  model
}
`,
  "src/shop/page.gleamfc": `<script args="model: Int">
import gleam/int
</script>
{int.to_string(model)}
`,
  "src/live/session.gleam": `import lustre/effect

pub fn init(room: Int) {
  #(room, effect.none())
}

pub fn update(model: Int, _msg: Nil) {
  #(model, effect.none())
}
`,
  "src/live/window.gleamfc": `<script args="room: Int">
import gleam/int
</script>
{int.to_string(room)}
`,
};

// EXAMPLES --------------------------------------------------------------------

/**
 * The code blocks after each anchor, in order. The kinds are:
 * - `file`: a complete file. `path` is its place in the project.
 * - `markup`: markup without its script.
 * - `tags`: one element in each line, with or without its closing tag.
 * - `gleam`: Gleam code.
 * - `generated`: the code that gleamfc generates for the example before it.
 *   `separator` divides it into parts, and `replace` changes a name.
 *
 * `before` and `after` complete the code. `args`, `values`, `messages`, and
 * `imports` add to the names above, and an empty value removes a name.
 */
export const examples = {
  "README.md": {
    "readme-example": [
      { kind: "file", path: "src/components/button.gleamfc" },
      { kind: "file", path: "src/components/counter.gleamfc" },
      { kind: "file", path: "src/app.gleam" },
    ],
  },
  "docs/editors.md": {
    "editors-hover": [{ kind: "file" }],
    "editors-messages": [{ kind: "file", path: "src/components/draft.gleamfc" }],
    "editors-new-view": [
      { kind: "file", path: "src/components/tasks.gleamfc" },
      { kind: "file", path: "src/components/tasks_moved.gleamfc" },
    ],
  },
  "docs/how-it-works.md": {
    "how-mapping": [
      {
        kind: "markup",
        path: "src/components/mapping.gleamfc",
        args: "model: Model",
        values: { model: "pub type Model {\n  Model(count: Int)\n}" },
        imports: { button: "components/button" },
        after: "<style>\n.count { color: red; }\n</style>",
      },
      // The class has the name of the module.
      { kind: "generated", replace: ["components-counter", "components-mapping"] },
    ],
  },
  "docs/from-svelte-or-vue.md": {
    "switch-after": [
      { kind: "file", path: "src/tasks/task_row.gleamfc" },
      { kind: "file", path: "src/tasks/app.gleamfc" },
      { kind: "file", path: "src/tasks.gleam" },
    ],
  },
  "docs/migrate.md": {
    "migrate-types": [{ kind: "file", path: "src/shop.gleam" }],
    "migrate-views": [
      { kind: "gleam", imports: { element: "lustre/element.{type Element}" } },
      { kind: "file" },
      { kind: "markup", values: { price: "" } },
    ],
    "migrate-parts": [
      { kind: "file", path: "src/shop/panel.gleamfc" },
      {
        kind: "gleam",
        before: "pub fn show(buttons: List(Element(msg)), rows: List(Element(msg))) {\n",
        after: "}\n",
        imports: { element: "lustre/element.{type Element}", panel: "shop/panel" },
      },
    ],
    "migrate-forms": [
      { kind: "markup" },
      {
        kind: "markup",
        args: "projects: List(Project), form: Form",
        values: { projects: "pub type Project {\n  Project(id: Int, name: String)\n}", form: "pub type Form {\n  Form(project_id: Int)\n}" },
        messages: { ProjectChosen: "(Int)" },
        // The example before it defines this view.
        after: "{#view field(label: String, children: List(Element(msg)))}{label}{@render children}{/view}",
      },
    ],
    "migrate-router": [
      {
        kind: "markup",
        args: "model: Model",
        values: { model: "pub type Page {\n  HomePage\n  OrderPage(id: String)\n  NotFoundPage\n}\n\npub type Model {\n  Model(page: Page)\n}", id: "" },
        after: "{#view home()}<p>a</p>{/view}\n{#view order(id: String)}<p>{id}</p>{/view}",
      },
      {
        kind: "markup",
        values: { language: 'pub const language = "en"', translate: "pub fn translate(language: String, key: String) -> String {\n  language <> key\n}" },
      },
    ],
    "migrate-web-components": [{ kind: "markup", imports: { json: "gleam/json" } }],
  },
  "docs/rendering-modes.md": {
    "modes-shell": [{ kind: "file" }],
    "modes-handoff": [
      {
        kind: "gleam",
        before: `import gleam/json

pub const state = State(from_json: from_json, init: init)

pub type State {
  State(from_json: fn(String) -> Result(Int, Nil), init: fn(Int) -> Int)
}

fn from_json(text) {
  json.parse(text, decode.int) |> result.replace_error(Nil)
}

fn init(start) {
  start
}

pub fn main() {
  let app = lustre.simple(fn(model) { model }, fn(model, _: Nil) { model }, fn(_) { element.none() })
`,
        after: "  Nil\n}\n",
      },
    ],
    "modes-stateful": [{ kind: "markup" }],
    "modes-live": [
      { kind: "gleam", before: "pub fn start() {\n", after: "}\n" },
      { kind: "markup" },
      {
        kind: "gleam",
        before: "pub fn start(room: Int) {\n",
        after: "}\n",
        imports: { session: "live/session", window: "live/window" },
      },
    ],
  },
  "docs/spec.md": {
    "spec-file": [{ kind: "file" }],
    "spec-template-args": [
      { kind: "file", after: "pub type Model {\n  Model\n}\n</script>" },
    ],
    "spec-template-optional": [
      { kind: "file", path: "src/optional/button.gleamfc", after: "<button class={kind}>{label}{@render footer}</button>" },
      { kind: "markup" },
      { kind: "generated" },
    ],
    "spec-template-attribute-if": [{ kind: "tags" }, { kind: "generated" }],
    "spec-template-forms": [
      { kind: "markup", args: "task: Task", values: { task: "pub type Task {\n  Task(title: String)\n}" } },
    ],
    "spec-template-events": [
      { kind: "tags", values: { room: 'pub const room = "main"' }, messages: { SentTo: "(String, List(#(String, String)))" } },
      { kind: "tags" },
      { kind: "tags" },
      { kind: "tags" },
    ],
    "spec-template-let": [
      {
        kind: "markup",
        args: "model: Model",
        values: { model: "pub type Line {\n  Line(name: String, price: Int, count: Int)\n}\n\npub type Model {\n  Model(lines: List(Line))\n}" },
      },
    ],
    "spec-template-blocks": [
      {
        kind: "markup",
        args: "model: Model",
        values: {
          model: `pub type Task {
  Task(id: Int, title: String)
}

pub type User {
  User(name: String)
}

pub type Model {
  Model(count: Int, items: List(String), tasks: List(Task), user: option.Option(User), page: Page)
}

pub type Page {
  Home
  Results(text: String)
}`,
        },
        imports: { option: "gleam/option.{None, Some}" },
      },
    ],
    "spec-template-components": [
      { kind: "markup", imports: { button: "components/button" } },
      { kind: "generated" },
    ],
    "spec-template-views": [{ kind: "markup" }, { kind: "generated", separator: "\n\n" }],
    "spec-template-slots": [
      {
        kind: "markup",
        args: "model: Model",
        values: { model: "pub type Model {\n  Model(names: List(String))\n}" },
        imports: { panel: "slots/panel" },
      },
      { kind: "file", path: "src/slots/panel.gleamfc" },
    ],
    "spec-template-element-calls": [{ kind: "markup" }, { kind: "generated" }],
    "spec-stateful": [{ kind: "file" }],
    "spec-cli-format": [
      {
        kind: "file",
        after: "import gleam/option.{type Option, None}\n\npub type Task\n\npub type Project\n</script>",
      },
    ],
  },
  "examples/timer/README.md": {
    "": [
      { kind: "markup", args: "model: Model", values: { model: "pub type Model {\n  Model(round: Int)\n}" } },
    ],
  },
};

// TABLES ----------------------------------------------------------------------

/** `A` and `B` are any markup in the tables. */
const anyMarkup = (code) => code.replace(/(?<=[}])([AB])(?=\{)/g, "<i>$1</i>");
const anyElement = (code) => code.replace(/\b([AB])\b/g, 'element.element("i", [], [element.text("$1")])');

const voidTags = ["input", "br", "hr", "img"];

/** Closes the element if the example shows only its opening tag. */
export function closed(code) {
  const [, tag] = code.match(/^<([a-z][\w.-]*)/) ?? [];
  if (!tag || voidTags.includes(tag) || /\/>$|<\/[\w.-]+>$/.test(code)) return code;
  return `${code}</${tag}>`;
}

/** Puts an attribute in an element. */
const inTag = (code) => {
  const tag = /^(disabled)/.test(code) ? "button" : "div";
  return `<${tag} ${code}></${tag}>`;
};
const isAttribute = (code) => /^[a-z][\w:.()-]*(=|$)/.test(code);
/** The first column has the code, and the last one the generated code. */
const generated = (cells) => cells.at(-1).codes[0];

export const tables = {
  "README.md": {
    "readme-syntax": {
      accepts: ({ cells }) => cells[0].codes.length > 0,
      example({ cells }) {
        const codes = cells[0].codes;
        if (codes[0].startsWith('<script component="')) {
          return { script: `<script component="my-clicker" args="model: Nil">
import lustre/effect

pub fn init(_flags: Nil) {
  #(Nil, effect.none())
}

pub fn update(model: Nil, _msg: Nil) {
  #(model, effect.none())
}
</script>
` };
        }
        const markup = codes.map((code) => (isAttribute(code) ? inTag(code) : closed(code))).join("\n");
        return {
          markup,
          args: markup.includes("render element") ? "element: Element(msg)" : "",
          values: { total: "" },
          imports: { panel: "helpers/panel" },
        };
      },
    },
  },
  "docs/from-svelte-or-vue.md": {
    "switch-table": {
      accepts: ({ cells }) => cells.length === 3 && cells[2].codes.length > 0,
      example({ cells }) {
        // The other rows name a part of the syntax. The spec has the full form.
        const code = cells[2].codes.find((code) => /^[a-z:]+=\{|\{\/\w+\}$|^<script args/.test(code));
        if (!code) return [];
        if (code.startsWith("<script")) {
          const type = "pub type Task {\n  Task(id: Int)\n}";
          return { script: `${code}\n${type}\n</script>\n<p>a</p>\n` };
        }
        return {
          markup: isAttribute(code) ? inTag(code) : closed(code),
          args: code.includes("model.") ? "model: Model" : "",
          values: {
            a: "pub const a = True",
            done: "pub const done = True",
            model: "pub type Model {\n  Model(name: String, done: Bool)\n}",
          },
          messages: { NameChanged: "(String)", DoneChanged: "(Bool)" },
        };
      },
    },
  },
  "docs/migrate.md": {
    "migrate-stateful": {
      accepts: ({ cells }) => cells.at(-1).codes[0]?.startsWith("<slot"),
      example: ({ cells }) => ({
        markup: cells.at(-1).codes[0],
        values: { on_close: 'pub fn on_close(message) {\n  event.on("close", decode.success(message))\n}' },
        messages: { Closed: "" },
      }),
    },
    "migrate-table": {
      accepts: ({ cells }) => cells.length === 2 && cells[1].codes.length > 0,
      example({ cells }) {
        // These rows name only a part of the syntax. The README has the full form.
        const codes = cells[1].codes.filter((code) => !/^\{(:else|#each|#if c\b|#view|@let)/.test(code) && !/^<\.|^\{\/|^\{#each\}$|^Bool$/.test(code));
        return codes.map((code) => ({
          markup: isAttribute(code) ? inTag(code) : closed(code),
          args: code.includes("model.") ? "model: Model" : "",
          values: {
            model: "pub type Model {\n  Model(page: Int)\n}",
            page: "",
          },
          messages: { PageMsg: "(Nil)" },
          imports: { page: "shop/page" },
        }));
      },
    },
  },
  "docs/spec.md": {
    "spec-template-other-syntax": {
      accepts: ({ cells }) => cells[0].codes.length > 0,
      example({ cells }) {
        const forms = cells.at(-1).codes;
        const markup = forms
          .filter((code) => isAttribute(code) && code.includes("="))
          .map((code) => inTag(code.replace("{condition}", "{is_on}").replace("on:input={...}", "on:input={Changed(_)}").replace("on:click={...}", "on:click={Clicked}").replace("{...}", "{text}")));
        const each = forms.filter((code) => /^\{#each .* as /.test(code)).map((code) => `${code}<p>A</p>{/each}`);
        return { markup: [...markup, ...each, "<p>A</p>"].join("\n") };
      },
    },
    "spec-template-args": {
      accepts: ({ cells }) => /^`pub fn/.test(cells.at(-1).text),
      example: ({ cells }) => ({
        script: `<script${cells[0].codes.map((args) => ` args="${args}"`)}>\npub type Model {\n  Model\n}\n</script>\n<p></p>\n`,
        generated: generated(cells),
      }),
    },
    "spec-template-attributes": {
      accepts: ({ cells }) => cells[0].codes.length > 0,
      example({ cells }) {
        const [code] = cells[0].codes;
        // The text says that these two come after another attribute.
        const before = code.startsWith("class:") ? 'class="row" ' : code.startsWith("{..") ? 'id="a" ' : "";
        return { markup: inTag(`${before}${code}`), generated: generated(cells) };
      },
    },
    "spec-template-forms": {
      accepts: ({ cells }) => cells[0].codes.length > 0,
      example: ({ cells }) => ({ markup: closed(cells[0].codes[0]) }),
    },
    "spec-template-events": {
      accepts: ({ cells }) => cells[0].codes.length > 0,
      example({ cells }) {
        const [first] = cells[0].codes;
        if (first.startsWith(".")) {
          const isDecoder = first === ".decode";
          return {
            markup: `<div on:click${first}={${isDecoder ? "decode.success(Clicked)" : "Clicked"}}></div>`,
            generated: generated(cells).replace("name", '"click"').replace("decoder", "decode.success(Clicked)"),
          };
        }
        const functions = cells[1].codes;
        const [type] = cells[2].codes;
        return cells[0].codes.map((name, index) => {
          const message = { msg: "Clicked", "fn(Bool) -> msg": "Toggled" }[type] ?? "Changed";
          return { markup: `<div on:${name}={${message}}></div>`, generated: `event.${functions[index]}(...${message}...)` };
        });
      },
    },
    "spec-template-text": {
      accepts: ({ cells }) => cells[0].codes.length > 0,
      example({ cells }) {
        const [code] = cells[0].codes;
        const own = code.includes("children")
          ? { args: "children: List(Element(msg))" }
          : { args: "child: Element(msg)", values: { child: "", value: 'pub const value = "x"' } };
        return { markup: `<p>${code}</p>`, generated: generated(cells), ...own };
      },
    },
    "spec-template-blocks": {
      accepts: ({ cells }) => cells[0].codes[0]?.startsWith("{#"),
      example: ({ cells }) => ({ markup: anyMarkup(cells[0].codes[0]), generated: anyElement(generated(cells)) }),
    },
    "spec-template-slots": {
      accepts: ({ cells }) => cells[0].codes[0]?.startsWith("{#"),
      example({ cells }) {
        const slot = anyMarkup(cells[0].codes[0]);
        const other = slot.includes("title") ? "{#slot row as x, i}{/slot}" : "{#slot title}{/slot}";
        return {
          markup: `<panel.view items={items}>${slot}${other}<p></p></panel.view>`,
          generated: anyElement(cells[1].codes[0]),
          imports: { panel: "slots/panel" },
        };
      },
    },
  },
};
