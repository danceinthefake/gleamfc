// Random markup. Each function makes the gleamfc source and, at the same time,
// the plain HTML that the specification promises for it. The HTML is not made
// from the source, so an error in the compiler cannot hide in both.
import { boolean, boxHtml, gleamString, oddTexts, string } from "./expressions.mjs";
import { below, chance, pick, restore, save, times, unique } from "./random.mjs";

export const classNames = ["a", "b", "c", "d"];

const words = [
  "one", "two words", "Zoë", "a,b", "x > y", "it's", '"quoted"', "日本語", "\u{1F469}\u200d\u{1F680}",
  "50%", "a/b", "$5", "back\\slash", "#tag", "@at", ":colon", "semi;", "(p)", "[x]", "a=b", "/if", "x -- y",
];

/** Character references and their characters. */
const references = [
  ["&amp;", "&"], ["&lt;", "<"], ["&gt;", ">"], ["&copy;", "©"], ["&#65;", "A"], ["&#x1F600;", "\u{1F600}"],
  ["&nbsp;", "\u00a0"], ["&quot;", '"'], ["&apos;", "'"], ["&eacute;", "é"], ["&#123;", "{"],
];

export const mistakeMark = "\ue000";

/** Errors that do not hide the attribute or the node after them. */
const wrongAttributes = [
  '~className="a"', "~on:click.foo={x}", "~on:click", "~bind:value={x}", "title=~word", 'title="a ~&foo; b"',
  "title=~{}", '~class:a="b"', "~onclick={x}",
];
const wrongNodes = [
  "~{else}", "~{#foo a}<i>x</i>{/foo}", "<b>~&foo; x</b>", '~<Button label="x">y</Button>', "~{}", "~{@foo x}",
  "~{#each names}<i>x</i>{/each}", "~{#if }<i>x</i>{/if}", "<i>x ~</srong>", "{#if a}<i>x~{:else}y</i>{/if}",
  "{#key a}<i>x~{/key}", "~<select value={x}></select>", "{#case a}~x{:is b}y{/case}", "~{if a}x{/if}",
];
const wrong = (kinds) => pick(kinds).replace("~", mistakeMark);

const voidTags = ["input", "br", "img"];
const phrasingTags = ["b", "i", "span", "a", "button", "em", "label", "code"];
const flowTags = [
  "div", "p", "ul", "section", "h2", "table", "form", "details", "select", "pre", "textarea", "svg",
  "dl", "ol", "article", "blockquote",
];
/** Tags that a browser or a user can use only outside a button or a link. */
const interactiveTags = ["button", "a", "input", "select", "label", "details", "textarea"];

const escape = (text) =>
  text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

/**
 * Makes the markup of one component. Options:
 * - `calls`: call the component `box`, with slots.
 * - `views`: put parts of the markup in `{#view}` blocks and call them.
 * - `inlineStyles`: use `style` and `style:name`.
 * - `events`: use `on:click`. The attributes `data-message`, `data-stop`, and
 *   `data-prevent` tell the test what a click must do.
 * - `marks`: give each string of an expression its own mark.
 * - `mistakes`: add errors. The character `mistakeMark` is directly before the
 *   place that the compiler must report.
 */
export function markup(options) {
  const views = [];
  const place = { kind: "flow", options: { ...options, views } };
  const { source, html } = content({}, place, 0, { trimmed: true });
  const blocks = views.map((view) => ({ view, isFirst: chance(0.5) }));
  const join = (first) => blocks.filter((block) => block.isFirst === first).map((block) => block.view);
  // The space around a view is layout.
  const parts = [...join(true), source, ...join(false)];
  return { source: parts.join(pick(["\n", "\n\n"])), html };
}

// ATTRIBUTES ------------------------------------------------------------------

function attributeValue(scope, options) {
  if (chance(0.25)) {
    const text = string(scope, options);
    return { source: `{${text.code}}`, value: text.value };
  }
  const quote = chance(0.7) ? '"' : "'";
  let source = "";
  let value = "";
  for (let parts = below(4); parts > 0; parts--) {
    const kind = below(5);
    if (kind < 2) {
      const word = pick(words).replaceAll(quote, "");
      source += word;
      value += word;
    } else if (kind === 2) {
      const [reference, character] = pick(references);
      source += reference;
      value += character;
    } else if (kind === 3) {
      const text = string(scope, options);
      if (text.code.includes(quote)) continue;
      source += `{${text.code}}`;
      value += text.value;
    } else {
      source += " ";
      value += " ";
    }
  }
  return { source: quote + source + quote, value };
}

function attributes(scope, tag, options) {
  const sources = [];
  const expected = {};
  const classes = [];
  const styles = [];

  if (chance(0.6)) {
    const name = pick(classNames);
    if (chance(0.3)) {
      const other = pick(classNames);
      sources.push(`class="${name} {${gleamString(other)}}"`);
      classes.push(name, other);
    } else {
      sources.push(`class="${name}"`);
      classes.push(name);
    }
  }
  if (chance(0.2)) {
    const [condition, name] = [boolean(), pick(classNames)];
    sources.push(`class:${name}={${condition.code}}`);
    if (condition.value) classes.push(name);
  }
  if (chance(0.1)) {
    const name = pick(classNames);
    sources.push(`{attribute.class("${name}")}`);
    classes.push(name);
  }
  if (classes.length > 0) expected.class = classes.join(" ");

  for (const name of ["title", "data-x", "aria-label", "lang"]) {
    if (!chance(0.12)) continue;
    const { source, value } = attributeValue(scope, options);
    sources.push(`${name}=${source}`);
    expected[name] = value;
  }
  if (chance(0.08)) {
    const condition = boolean();
    sources.push(`hidden={${condition.code}}`);
    if (condition.value) expected.hidden = "";
  }
  for (const name of ["aria-hidden", "aria-pressed"]) {
    if (!chance(0.06)) continue;
    const condition = boolean();
    sources.push(`${name}={${condition.code}}`);
    expected[name] = String(condition.value);
  }
  if (options.inlineStyles && chance(0.08)) {
    sources.push('style="color: red"');
    styles.push("color: red");
  }
  if (options.inlineStyles && chance(0.1)) {
    const width = below(90);
    const value = chance(0.5) ? `{int.to_string(${width})}px` : `${width}px`;
    sources.push(`style:width="${value}"`);
    styles.push(`width: ${width}px`);
  }
  if (options.inlineStyles && chance(0.05)) {
    sources.push('style:--k={"v"}');
    styles.push("--k: v");
  }
  if (styles.length > 0) expected.style = `${styles.join("; ")};`;

  if (options.events && chance(0.15)) {
    const stops = chance(0.2);
    const prevents = chance(0.2);
    // An event can have only modifiers, but not nothing.
    const message = (stops || prevents) && chance(0.3) ? null : unique("m");
    const modifiers = `${stops ? ".stop_propagation" : ""}${prevents ? ".prevent_default" : ""}`;
    sources.push(`on:click${modifiers}${message ? `={"${message}"}` : ""}`);
    if (message) expected["data-message"] = message;
    if (stops) expected["data-stop"] = "";
    if (prevents) expected["data-prevent"] = "";
    for (const name of ["data-message", "data-stop", "data-prevent"]) {
      if (name in expected) sources.push(`${name}="${expected[name]}"`);
    }
  }

  if (tag === "input" && chance(0.5)) {
    const { source, value } = attributeValue(scope, options);
    sources.push(`${pick(["value", "default_value"])}=${source}`);
    expected.value = value;
  }
  if (tag === "input" && chance(0.3)) {
    const condition = boolean();
    sources.push('type="checkbox"', `${pick(["checked", "default_checked"])}={${condition.code}}`);
    expected.type = "checkbox";
    if (condition.value) expected.checked = "";
  }
  if (chance(0.08)) {
    const names = ["data-l", "data-m"].slice(0, below(3));
    sources.push(`{..[${names.map((name) => `attribute.attribute("${name}", "1")`).join(", ")}]}`);
    for (const name of names) expected[name] = "1";
  }
  if (tag === "button" && chance(0.3)) {
    sources.push("disabled");
    expected.disabled = "";
  }
  if (tag === "a") {
    const { source, value } = attributeValue(scope, options);
    sources.push(`href=${source}`);
    expected.href = value;
  }

  if (options.mistakes && chance(0.1)) sources.push(wrong(wrongAttributes));
  while (chance(0.2)) {
    const count = Math.min(below(3), sources.length);
    const kept = times(count, () => sources.splice(below(sources.length), 1)[0]);
    sources.push(attributeIf(kept));
  }

  let source = "";
  while (sources.length > 0) {
    source += attributeSpace() + sources.splice(below(sources.length), 1)[0];
  }
  return {
    source: source + pick(["", "", " ", "\n"]),
    html: Object.entries(expected)
      .map(([name, value]) => ` ${name}="${escape(value)}"`)
      .join(""),
  };
}

const attributeSpace = () => pick([" ", " ", "\n  ", "  "]);

/**
 * Puts attributes in an `{#if}` that shows them. Its other branches have
 * attributes that no page can have.
 */
function attributeIf(kept) {
  const join = (sources) => {
    const spaces = sources.map((source) => attributeSpace() + source).join("");
    return pick([spaces, spaces.trimStart()]) + pick(["", " ", "\n"]);
  };
  const other = () => join(pick([[], ['title="wrong"'], ['class="wrong"', "hidden"], ['on:click={"wrong"}']]));
  let source = "";
  let isShown = false;
  for (let index = 0, count = 1 + below(3); index < count; index++) {
    const condition = ifCondition();
    const isFirst = condition.value && !isShown;
    source += `{${index === 0 ? "#if" : ":else if"} ${condition.code}}${isFirst ? join(kept) : other()}`;
    isShown ||= condition.value;
  }
  if (!isShown) source += `{:else}${join(kept)}`;
  else if (chance(0.5)) source += `{:else}${other()}`;
  return `${source}{/if}`;
}

// ELEMENTS --------------------------------------------------------------------

/** The kind of content that each tag can have. */
const contentKinds = {
  ul: "list", ol: "list", table: "table", thead: "rows", tbody: "rows", tr: "cells", select: "options",
  option: "text", dl: "terms", svg: "shapes", g: "shapes",
  p: "phrasing", h2: "phrasing", pre: "phrasing", dt: "phrasing",
};

/** The only tags that a browser keeps in some kinds of content. */
const fixedTags = {
  list: ["li"], table: ["thead", "tbody", "tbody"], rows: ["tr"], cells: ["td", "th"], options: ["option"],
  terms: ["dt", "dd"], shapes: ["g", "path", "circle"],
};

function inside(tag, place) {
  const kind = contentKinds[tag] ?? (phrasingTags.includes(tag) ? "phrasing" : "flow");
  return {
    ...place,
    kind,
    ancestors: [...(place.ancestors ?? []), tag],
    preserved: place.preserved || tag === "pre",
  };
}

function pickTag(place) {
  if (fixedTags[place.kind]) return pick(fixedTags[place.kind]);
  const isIn = (tag) => (place.ancestors ?? []).includes(tag);
  for (;;) {
    const isPhrasing = place.kind === "phrasing" || chance(0.4);
    const tag = pick(isPhrasing ? [...phrasingTags, ...voidTags] : flowTags);
    const isNested = (isIn("button") || isIn("a")) && interactiveTags.includes(tag);
    if (!isNested && !(["form", "label"].includes(tag) && isIn(tag))) return tag;
  }
}

function element(scope, place, depth) {
  const tag = pickTag(place);
  const { source, html } = attributes(scope, tag, place.options);
  const node = (source, html) => ({ kind: "tag", source, html });

  if (voidTags.includes(tag)) {
    return node(`<${tag}${source}${pick([">", " />"])}`, `<${tag}${html}>`);
  }
  if (["path", "circle"].includes(tag)) {
    return node(`<${tag}${source} />`, `<${tag}${html}></${tag}>`);
  }
  if (tag === "textarea") {
    const text = staticText();
    const end = chance(0.5) ? string(scope, place.options) : null;
    return node(
      `<textarea${source}>${text.source}${end ? `{${end.code}}` : ""}</textarea>`,
      `<textarea${html}>\n${escape(text.value + (end?.value ?? ""))}</textarea>`,
    );
  }

  const children = content({ ...scope }, inside(tag, place), depth + 1);
  if (tag === "pre") {
    // An HTML parser removes one line break after <pre>. Thus, the HTML has one
    // more, and the source sometimes has one more too.
    const more = chance(0.3) ? "\n" : "";
    const isRemoved = more === "" && children.source.startsWith("\n");
    const text = isRemoved ? children.html.replace(/^\n/, "") : children.html;
    return node(`<pre${source}>${more}${children.source}</pre>`, `<pre${html}>\n${text}</pre>`);
  }
  if (children.source === "" && chance(0.4)) {
    return node(`<${tag}${source}/>`, `<${tag}${html}></${tag}>`);
  }
  return node(
    `<${tag}${source}>${children.source}</${tag}${pick(["", "", " "])}>`,
    `<${tag}${html}>${children.html}</${tag}>`,
  );
}

// BLOCKS ----------------------------------------------------------------------

const block = (source, html) => ({ kind: "tag", source, html });

function control(scope, place, depth) {
  const branch = (names = {}) => content({ ...scope, ...names }, place, depth + 1);
  switch (below(place.options.calls ? 7 : 6)) {
    case 6:
      return viewCall(scope, place, depth);
    case 0:
    case 1:
      return ifBlock(branch);
    case 5:
      return keyBlock(branch);
    case 2:
      return eachBlock(branch);
    case 3:
      return caseBlock(branch);
    default:
      if (place.kind === "flow" && place.options.calls) return call(scope, place, depth, branch);
      if (!hasText(place)) return ifBlock(branch);
      const text = string(scope, place.options);
      return block(`{@render element.text(${text.code})}`, escape(text.value));
  }
}

/** A condition of an `{#if}`: an expression, or a value and its pattern. */
function ifCondition() {
  if (chance(0.6)) return { ...boolean(), names: {} };
  const [name, text] = [unique("found"), pick(oddTexts)];
  const isSome = chance(0.6);
  const subject = isSome ? `some(${gleamString(text)})` : "none()";
  const [code, value] = pick([
    [`Some(${name})`, isSome],
    [`Some(${name}) if ${name} != "no text has this value"`, isSome],
    [`Some(${name}) if ${name} == "no text has this value"`, false],
  ]);
  return { code: `${subject}${pick([" ", " ", "\n  "])}is ${code}`, value, names: { [name]: text } };
}

function ifBlock(branch) {
  let source = "";
  let html = null;
  for (let index = 0, count = 1 + below(3); index < count; index++) {
    const condition = ifCondition();
    const body = branch(condition.names);
    source += `{${index === 0 ? "#if" : ":else if"} ${condition.code}}${body.source}`;
    if (condition.value) html ??= body.html;
  }
  if (chance(0.5)) {
    const body = branch();
    source += `{:else}${body.source}`;
    html ??= body.html;
  }
  return block(`${source}{/if}`, html ?? "");
}

function eachBlock(branch) {
  const [item, index, second] = [unique("item"), unique("index"), unique("second")];
  const [hasKey, hasIndex, isPair] = [chance(0.4), chance(0.5), chance(0.3)];
  const items = times(below(4), (position) => pick(["k", "m", "Zoë", 'q"', "}"]) + position);

  // Each item has the same source, so make the same choices for each one.
  const start = save();
  const bodies = times(Math.max(items.length, 1), (position) => {
    restore(start);
    return branch({
      [item]: items[position] ?? "",
      ...(isPair && { [second]: `s${position}` }),
      ...(hasIndex && { [`int.to_string(${index})`]: String(position) }),
    });
  });

  const values = items.map((text, position) =>
    isPair ? `#(${gleamString(text)}, "s${position}")` : gleamString(text),
  );
  const list = items.length > 0 ? `[${values.join(", ")}]` : isPair ? "no_pairs()" : "no_names()";
  const pattern = isPair ? `#(${item}, ${second})` : item;
  const header = `${list} as ${pattern}${hasIndex ? `, ${index}` : ""}${hasKey ? ` (${hasIndex && chance(0.5) ? index : item})` : ""}`;
  let source = `{#each ${header}}${bodies[0].source}`;
  let html = items.map((_, position) => bodies[position].html).join("");
  if (chance(0.4)) {
    const body = branch();
    source += `{:else}${body.source}`;
    if (items.length === 0) html = body.html;
  }
  return block(`${source}{/each}`, html);
}

function keyBlock(branch) {
  const body = branch();
  const value = pick(['"a"', "1", "Some(2)", "#(1, True)", "[]"]);
  return block(`{#key ${value}}${body.source}{/key}`, body.html);
}

function caseBlock(branch) {
  const [name, value, isSome, hasGuard] = [unique("value"), pick(oddTexts), chance(0.6), chance(0.3)];
  const [first, other, last] = [branch({ [name]: value }), branch(), branch()];
  const subject = isSome ? `some(${gleamString(value)})` : "none()";
  const guard = hasGuard ? ` if ${name} == "no text has this value"` : "";
  const source =
    `{#case ${subject}}${pick(["", "\n  ", " "])}{:is Some(${name})${guard}}${first.source}` +
    (hasGuard ? `{:is Some(_)}${other.source}` : "") +
    `{:is None}${last.source}{/case}`;
  return block(source, !isSome ? last.html : hasGuard ? other.html : first.html);
}

function call(scope, place, depth, branch) {
  const [name, label, isPlain] = [unique("row"), attributeValue(scope, place.options), chance(0.5)];
  const [title, row] = [branch(), branch({ [name]: "R" })];
  const children = content({ ...scope }, place, depth + 1, { trimmed: true, noLet: true });
  const hasChildren = children.source.trim() !== "";
  const slots = [`{#slot title}${title.source}{/slot}`, `{#slot row as ${name}}${row.source}{/slot}`];
  if (chance(0.5)) slots.reverse();
  const inner = slots.join(pick(["", "\n  "])) + (hasChildren ? `\n${children.source}` : "");
  return block(
    `<box.view label=${label.source}${isPlain ? "" : ' kind="other"'}>${pick(["", "\n"])}${inner}</box.view>`,
    boxHtml({
      label: escape(label.value),
      kind: isPlain ? "plain" : "other",
      title: title.html,
      row: row.html,
      children: hasChildren ? children.html : "",
    }),
  );
}

/**
 * Puts markup in a `{#view}` and calls it. The view can use only its own
 * arguments. Sometimes the call is in a place where the name of the view is
 * also the name of a value.
 */
function viewCall(scope, place, depth) {
  const [name, label] = [unique("part"), attributeValue(scope, place.options)];
  const isHidden = chance(0.4);
  const text = isHidden && chance(0.5) ? name : unique("text");
  const [more, isDefault] = [unique("more"), chance(0.5)];
  const inside = { ...place, preserved: false };
  const body = content({ [text]: label.value, [more]: isDefault ? "d}" : "own" }, inside, depth + 1);
  const hasChildren = place.kind === "flow" && chance(0.4);
  const children = hasChildren
    ? content({ ...scope }, place, depth + 1, { trimmed: true, noLet: true })
    : { source: "", html: "" };
  const parameters = [`${text}: String`, `${more}: String = "d}"`];
  if (hasChildren) parameters.push("children: List(Element(String)) = []");
  if (chance(0.5)) parameters.reverse();
  // The block and the element keep the space of the two parts apart.
  const [viewSource, viewHtml] = hasChildren
    ? [`{#if True}${body.source}{/if}<i>{@render children}</i>`, `${body.html}<i>${children.html}</i>`]
    : [body.source, body.html];
  const { views } = place.options;
  // An `{#each}` makes its body one time for each item, with the same view.
  const view = `{#view ${name}(${parameters.join(", ")})}${viewSource}{/view}`;
  if (!views.includes(view)) views.push(view);

  const attributes = `${text}=${label.source}${isDefault ? "" : ` ${more}="own"`}`;
  const isEmpty = children.source.trim() === "";
  const source = isEmpty ? `<.${name} ${attributes} />` : `<.${name} ${attributes}>${children.source}</.${name}>`;
  return isHidden
    ? block(`{#each ["a", "b"] as ${name}}${source}{/each}`, viewHtml + viewHtml)
    : block(source, viewHtml);
}

// CONTENT ---------------------------------------------------------------------

const hasText = (place) => ["phrasing", "flow", "text"].includes(place.kind);

/**
 * Makes static text. If a view has the text and its call is in a `<pre>`, the
 * browser shows each space, so the value has the spaces of the compiler.
 */
function staticText(isCollapsed = false) {
  let source = "";
  let value = "";
  for (let count = 1 + below(3); count > 0; count--) {
    const word = pick(words);
    const [written, shown] = chance(0.2) ? pick(references) : [word, word];
    const space = count > 1 ? pick([" ", " ", "\n  ", "  "]) : "";
    source += written + space;
    value += shown + (isCollapsed && space !== "" ? " " : space);
  }
  return { kind: "text", source, value };
}

/**
 * Makes the children of an element, a block, or a component. The compiler
 * removes all space at the edges of a component or a call (`trimmed`).
 */
function content(scope, place, depth, { trimmed = false, noLet = false } = {}) {
  const nodes = [];
  let binding = "";
  if (!noLet && !place.preserved && place.kind !== "text" && chance(0.12)) {
    const [name, text] = [unique("name"), string(scope, place.options)];
    binding = `${pick(["", "\n  "])}{@let ${name} = ${text.code}}${pick(["", "\n  ", " "])}`;
    scope[name] = text.value;
  }

  const space = (isEdge) => {
    let source = pick(["", "", " ", "\n", "\n    ", "  ", "\n\n\t", " \n "]);
    if (trimmed && isEdge && source !== "" && !source.includes("\n")) source = "\n";
    if (source !== "") nodes.push({ kind: "space", source });
  };
  const count = depth > 4 ? below(2) : depth === 0 ? 1 + below(5) : below(4);
  if (binding === "") space(true);
  for (let index = 0; index < count; index++) {
    const isEdge = index === 0 || index === count - 1;
    let kind = nodeKind(place, depth);
    // The compiler does not see that a space next to such a comment is an edge.
    while (kind === "comment" && trimmed && isEdge) kind = nodeKind(place, depth);
    if (kind === "comment") {
      nodes.push({ kind, source: pick(["<!-- c -->", "<!-- {x} <b> -->", "<!--\n-->"]) });
    }
    if (kind === "text") nodes.push(staticText(!place.preserved && place.ancestors?.includes("pre")));
    if (kind === "expression") {
      const text = string(scope, place.options);
      nodes.push({ kind: "text", source: `{${text.code}}`, value: text.value });
    }
    if (kind === "element") nodes.push(element(scope, place, depth));
    if (kind === "control") nodes.push(control(scope, place, depth));
    space(index === count - 1);
    if (place.options.mistakes && ["flow", "phrasing"].includes(place.kind) && chance(0.1)) {
      nodes.push({ kind: "mistake", source: wrong(wrongNodes) });
    }
  }
  const source = binding + nodes.map((node) => node.source).join("");
  return { source, html: contentHtml(nodes, place.preserved) };
}

/** A random kind of node that is permitted here. */
function nodeKind(place, depth) {
  const kinds = ["comment"];
  if (hasText(place)) kinds.push("text", "text", "text", "expression", "expression", "expression");
  if (place.kind !== "text") kinds.push("element", "element", "element", depth > 4 ? "element" : "control");
  return pick(kinds);
}

/** The HTML of the nodes, after the white space rules of the specification. */
function contentHtml(nodes, preserved) {
  const visible = nodes.filter((node) => node.kind !== "comment");
  let html = "";
  for (let index = 0; index < visible.length; index++) {
    const node = visible[index];
    if (node.kind === "text") html += escape(node.value);
    else if (node.kind === "tag") html += node.html;
    else if (preserved) html += node.source;
    else {
      const before = visible[index - 1];
      let isLayout = node.source.includes("\n");
      while (visible[index + 1]?.kind === "space") {
        index += 1;
        isLayout = isLayout && visible[index].source.includes("\n");
      }
      const after = visible[index + 1];
      const isNextToText = before && after && [before.kind, after.kind].includes("text");
      if (!isLayout || isNextToText) html += " ";
    }
  }
  return html;
}
