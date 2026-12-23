// Random Gleam expressions with their values. `code` is the Gleam code, and
// `value` is the result that the page must show. `scope` has the names that
// an expression can use, with their values.
import { below, chance, pick, unique } from "./random.mjs";

/** Texts that are hard to copy, to escape, or to count braces in. */
export const oddTexts = [
  "", "", "\n", "a", "Zoë", "x}y", "{", "}", "{{", 'q"q', "it's", "a\\b", "<b>", "&amp;", "a & b",
  "// c", "/* c */", "#", "$1", "\u{1F44D}\u{1F3FD}", "日本", "-->", "a  b", "{/if}", "</p>",
  "\u00a0", "1", "\\n", "é", "'", "`", "${x}",
];

export const gleamString = (text) =>
  `"${text.replace(/\\/g, "\\\\").replace(/"/g, '\\"').replace(/\n/g, "\\n")}"`;

/** With `marks`, each string has its own mark, such as `~7~`. */
export function string(scope, options, depth = 0) {
  const value = pick(oddTexts) + (options.marks ? `~${unique("").slice(1)}~` : "");
  const literal = { code: gleamString(value), value };
  const inner = () => string(scope, options, depth + 1);
  switch (below(depth > 1 ? 3 : 12)) {
    case 0:
    case 1:
      return literal;
    case 2: {
      const names = Object.keys(scope);
      if (names.length === 0) return literal;
      const name = pick(names);
      return { code: name, value: scope[name] };
    }
    case 3: {
      const [left, right] = [inner(), inner()];
      return { code: `${left.code} <> ${right.code}`, value: left.value + right.value };
    }
    case 4: {
      const [condition, yes, no] = [boolean(), inner(), inner()];
      return {
        code: `case ${condition.code} { True -> ${yes.code} False -> ${no.code} }`,
        value: condition.value ? yes.value : no.value,
      };
    }
    case 5: {
      const [left, right] = [inner(), inner()];
      return {
        code: `string.join([${left.code}, ${right.code}], ", ")`,
        value: `${left.value}, ${right.value}`,
      };
    }
    case 6: {
      const number = below(99);
      return { code: `int.to_string(${number})`, value: String(number) };
    }
    case 7: {
      const text = inner();
      return { code: `{ let t = ${text.code} t }`, value: text.value };
    }
    case 8: {
      const text = inner();
      // `gleam format` can move a comment across an operator. The source map
      // then has no position, so the test of positions uses no comments.
      if (options.marks) return text;
      return { code: `// a } comment "\n ${text.code}\n`, value: text.value };
    }
    case 9: {
      const text = inner();
      return { code: `${text.code} |> fn(z) { z <> "!" }`, value: `${text.value}!` };
    }
    case 10: {
      const text = inner();
      return { code: `#(${text.code}, 2).0`, value: text.value };
    }
    default: {
      const text = inner();
      return { code: ` Record(${text.code}, 1).name `, value: text.value };
    }
  }
}

export function boolean() {
  const value = chance(0.6);
  const code = pick([
    value ? "True" : "False",
    value ? "2 > 1" : "2 < 1",
    value ? '"}" == "}"' : '"{" == "}"',
    value ? "True && 1 < 2" : "!True || False",
    `{ ${value ? "1 == 1" : "1 == 2"} }`,
  ]);
  return { code, value };
}

/** The script of each component: the imports and names of the expressions. */
export const script = `
import fuzz/box
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/string
import lustre/attribute
import lustre/element

type Record {
  Record(name: String, number: Int)
}

fn no_names() -> List(String) {
  []
}

fn no_pairs() -> List(#(String, String)) {
  []
}

fn some(value: String) -> Option(String) {
  Some(value)
}

fn none() -> Option(String) {
  None
}
`;

/** The component that the other components call. `boxHtml` is its HTML. */
export const boxSource = `<script args='label: String, kind: String = "plain", title: Element(msg), row: fn(String) -> Element(msg), children: List(Element(msg)) = []'>
import lustre/element.{type Element}
</script>

<section title={label} data-kind={kind}>
  <header>{@render title}</header>
  <div>{@render row("R")}</div>
  {@render children}
</section>
`;

export const boxHtml = ({ label, kind, title, row, children }) =>
  `<section title="${label}" data-kind="${kind}"><header>${title}</header><div>${row}</div>${children}</section>`;
