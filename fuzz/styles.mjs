// Random CSS for the classes and the tags of `markup.mjs`.
import { classNames } from "./markup.mjs";
import { below, chance, pick, random, times } from "./random.mjs";

const pseudoClasses = [
  ":first-child", ":last-child", ":only-child", ":nth-child(2n+1)", ":nth-child(1 of .a)", ":not(.a)",
  ":not(.a, .b)", ":is(.a, b)", ":where(.b)", ":has(b)", ":empty", "[data-x]", '[title="}"]',
];

/** The tags and the classes of the component, so that most rules match. */
let present = [];

function compound() {
  let selector = chance(0.8) ? pick(present) : pick(["li", "td", ...classNames.map((name) => `.${name}`)]);
  if (chance(0.2)) selector += `.${pick(classNames)}`;
  if (chance(0.25)) selector += pick(pseudoClasses);
  return selector;
}

function selector() {
  let result = compound();
  for (let count = below(2) * below(3); count > 0; count--) {
    result += pick([" ", " ", " > ", ">", " + ", " ~ ", "\n "]) + compound();
  }
  return chance(0.12) ? result + pick(["::before", "::after", ":before"]) : result;
}

const selectors = () => times(1 + below(2), selector).join(pick([", ", ",\n", ","]));

/** Most rules set the color, so that rules often compete for one element. */
const color = () => `color: rgb(${below(250)}, 0, ${below(250)})`;

const declaration = () =>
  chance(0.4) ? color() : pick([
    () => `max-width: ${below(300)}px`,
    () => `margin-left: ${below(50)}px`,
    () => `border-top: ${below(9)}px solid red`,
    () => `content: "${pick(["}", "{", "x;y", "/* n */", '\\"', ".a"])}"`,
    () => `background: url("data:,${pick(["a", "}", ";"])}")`,
    () => `letter-spacing: ${below(9)}px${pick(["", " !important"])}`,
    () => "--v: { a: b }",
    () => `padding: calc(${below(9)}px + 1px)`,
  ])();

const declarations = () => times(1 + below(3), declaration).join(pick(["; ", ";", ";\n  "]));

function nested() {
  const own = pick([
    () => "&:first-child", () => `& ${compound()}`, () => compound(), () => `> ${compound()}`,
    () => `.${pick(classNames)} &`, () => `&.${pick(classNames)}`,
  ])();
  let css = `; ${own} { ${declarations()} }`;
  if (chance(0.3)) css += ` ${declarations()}`;
  if (chance(0.2)) css += `; @media (min-width: 1px) { ${declarations()} }`;
  return css;
}

function rule(depth = 0) {
  const comment = chance(0.1) ? pick(["/* } */", "/* .a { */\n"]) : "";
  const choice = random();
  if (depth < 2 && choice < 0.12) {
    const query = pick(["(min-width: 1px)", "print", "screen and (max-width: 9999px)"]);
    return `${comment}@media ${query} {${rule(depth + 1)}\n${rule(depth + 1)}}`;
  }
  if (depth < 2 && choice < 0.18) return `@supports (display: grid) { ${rule(depth + 1)} }`;
  if (depth === 0 && choice < 0.22) return `@layer ${pick(["l1", "l2"])} { ${rule(1)} }`;
  return `${comment}${selectors()} { ${declarations()}${chance(0.5) ? nested() : ""} }`;
}

/** Makes the CSS for a component with this HTML. */
export function styles(html) {
  const tags = [...html.matchAll(/<([a-z0-9]+)/g)].map((match) => match[1]);
  const classes = [...html.matchAll(/ class="([^"]*)"/g)].flatMap((match) => match[1].split(" "));
  present = [...tags, ...classes.map((name) => `.${name}`), ".a"];
  return times(15 + below(15), () => rule()).join("\n");
}
