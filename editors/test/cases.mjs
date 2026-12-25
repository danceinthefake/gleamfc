// The cases that each editor must highlight correctly. Each case names one
// piece of text in fixture.gleamfc: [line text, target, TextMate scope, Vim
// group]. The target is the first match after the start of the line text.

export const cases = [
  // The comment and the script tag.
  ["<!-- A file", "hard", "comment.block.html.gleamfc", "gleamfcComment"],
  ["<script args='", "script", "entity.name.tag.script.html.gleamfc", "gleamfcTagName"],
  ["  model: Model,", "Model", "entity.name.type.gleam", "gleamIdentifier"],
  ["  kind: String", '"big"', "string.quoted.double.gleam", "gleamString"],
  ["  on_save: fn", "->", "keyword.operator.arrow.gleam", "gleamOperator"],
  ['lang="gleam"', "lang", "entity.other.attribute-name.html.gleamfc", "gleamfcAttribute"],

  // Gleam in the script. The text "}</p>" in a string does not end it.
  ["import gleam/int", "import", "keyword.control.gleam", "gleamInclude"],
  ["pub fn brace", "String", "entity.name.type.gleam", "gleamIdentifier"],
  ['"}</p>"', "}</p>", "string.quoted.double.gleam", "gleamString"],

  // Tags, attributes, and expressions in quotes.
  ["<section", "section", "entity.name.tag.html.gleamfc", "gleamfcTagName"],
  ["<section", "card", "string.quoted.html.gleamfc", "gleamfcValue"],
  ["<section", "kind", "entity.name.function.gleam", "gleamFunction"],
  ["<section", "wide", "string.quoted.html.gleamfc", "gleamfcValue"],
  ["<section", "hidden", "entity.other.attribute-name.html.gleamfc", "gleamfcAttribute"],
  ["Text &amp;", "&amp;", "constant.character.entity.html.gleamfc", "gleamfcEntity"],
  ["Text &amp;", "41", "constant.numeric.decimal.gleam", "gleamNumber"],
  ["Text &amp;", "after", null, ""],

  // Events, spreads, and component calls.
  ["<button on:click", "click", "entity.other.attribute-name.event.gleamfc", "gleamfcEvent"],
  ["<button on:click", "Clicked", "entity.name.type.gleam", "gleamIdentifier"],
  ['("}")', "}", "string.quoted.double.gleam", "gleamString"],
  ["{attribute.value", "value", "entity.name.function.gleam", "gleamFunction"],
  ["<input {..extra", "extra", "entity.name.function.gleam", "gleamFunction"],
  ["<input {..extra", "2", "constant.numeric.decimal.gleam", "gleamNumber"],
  [">Go<", "Go", null, ""],
  ["<button.view", "button", "support.class.component.gleamfc", "gleamfcComponent"],
  ["<button.view", "Increment", "entity.name.type.gleam", "gleamIdentifier"],
  ["<p style:--size", "style", "keyword.control.directive.gleamfc", "gleamfcEvent"],
  ["<p style:--size", "--size", "entity.other.attribute-name.event.gleamfc", "gleamfcEvent"],
  ["<p style:--size", "px", "string.quoted.html.gleamfc", "gleamfcValue"],
  ["<p class:active", "active", "entity.other.attribute-name.event.gleamfc", "gleamfcEvent"],
  ["<p class:active", "41", "constant.numeric.decimal.gleam", "gleamNumber"],
  ["<p class:active", "tuple", null, ""],
  ["<b {#if", "#if", "keyword.control.block.gleamfc", "gleamfcKeyword"],
  ["<b {#if", "41", "constant.numeric.decimal.gleam", "gleamNumber"],
  ["<b {#if", "title", "entity.other.attribute-name.html.gleamfc", "gleamfcAttribute"],
  ["<b {#if", "big", "string.quoted.html.gleamfc", "gleamfcValue"],
  ["<b {#if", "Grown", "entity.name.type.gleam", "gleamIdentifier"],
  ["<b {#if", ":else", "keyword.control.block.gleamfc", "gleamfcKeyword"],
  ["<b {#if", "lang", "entity.other.attribute-name.html.gleamfc", "gleamfcAttribute"],
  ["<b {#if", "/if", "keyword.control.block.gleamfc", "gleamfcKeyword"],
  ["<b {#if", "hidden", "entity.other.attribute-name.html.gleamfc", "gleamfcAttribute"],
  ["<Wrong", "Wrong", "invalid.illegal.tag-name.gleamfc", "gleamfcTagError"],

  // The first closing brace ends the case expression, not the markup expression.
  ["{case draft", "|>", "keyword.operator.pipe.gleam", "gleamOperator"],
  ["{case draft", "rest", null, ""],

  // Control blocks.
  ["{#if model", "#if", "keyword.control.block.gleamfc", "gleamfcKeyword"],
  ["{#if model", "9", "constant.numeric.decimal.gleam", "gleamNumber"],
  ["{:else if", ":else if", "keyword.control.block.gleamfc", "gleamfcKeyword"],
  ["{:else if", "2", "constant.numeric.decimal.gleam", "gleamNumber"],
  ["<i>two", "two", null, ""],
  ["{:else}", ":else", "keyword.control.block.gleamfc", "gleamfcKeyword"],
  ["    none", "none", null, ""],
  ["{/if}", "/if", "keyword.control.block.gleamfc", "gleamfcKeyword"],
  ["{#if model.owner", "is Some", "keyword.control.block.gleamfc", "gleamfcIs"],
  ["{#if model.owner", "Some", "entity.name.type.gleam", "gleamIdentifier"],
  ["{#if model.owner", "if user", "keyword.control.gleam", "gleamConditional"],
  ["{#each", "#each", "keyword.control.block.gleamfc", "gleamfcKeyword"],
  ["{#each", "as", "keyword.control.gleam", "gleamKeyword"],
  ["{#case", "#case", "keyword.control.block.gleamfc", "gleamfcKeyword"],
  ["{:is Some", "Some", "entity.name.type.gleam", "gleamIdentifier"],
  ["{:is Some", "if", "keyword.control.gleam", "gleamConditional"],
  ["{#slot", "#slot", "keyword.control.block.gleamfc", "gleamfcKeyword"],
  ["{#slot", "as", "keyword.control.gleam", "gleamKeyword"],
  ["{#view", "#view", "keyword.control.block.gleamfc", "gleamfcKeyword"],
  ["{#view", "pill", "entity.name.function.gleam", "gleamFunction"],
  ["{#view", "String", "entity.name.type.gleam", "gleamIdentifier"],
  ["{#view", "41", "constant.numeric.decimal.gleam", "gleamNumber"],
  ["{#view wide(", "wide", "entity.name.function.gleam", "gleamFunction"],
  ["  width: Float", "Float", "entity.name.type.gleam", "gleamIdentifier"],
  ["  width: Float", "4.5", "constant.numeric.decimal.gleam", "gleamFloat"],
  ["  <i>{label}</i>", "label", "source.gleam", "gleamfcExpression"],
  ["{/view}", "/view", "keyword.control.block.gleamfc", "gleamfcKeyword"],
  ["<.pill", "pill", "entity.name.function.gleam", "gleamfcComponent"],
  ["<.pill", "text", "entity.other.attribute-name.html.gleamfc", "gleamfcAttribute"],
  ["</.pill", "pill", "entity.name.function.gleam", "gleamfcComponent"],
  ["{#slot", "/slot", "keyword.control.block.gleamfc", "gleamfcKeyword"],
  ["{#key", "#key", "keyword.control.block.gleamfc", "gleamfcKeyword"],
  ["{#key", "/key", "keyword.control.block.gleamfc", "gleamfcKeyword"],
  ["{@let", "@let", "keyword.control.render.gleamfc", "gleamfcKeyword"],
  ["{@let", "41", "constant.numeric.decimal.gleam", "gleamNumber"],
  ["<input on:input", "input.", "entity.other.attribute-name.event.gleamfc", "gleamfcEvent"],
  ["<input on:input", "stop_propagation", "storage.modifier.event.gleamfc", "gleamfcEvent"],
  ["<input on:input", "300", "storage.modifier.event.gleamfc", "gleamfcEvent"],
  ["<input on:input", "Typed", "entity.name.type.gleam", "gleamIdentifier"],
  ["{@render", "@render", "keyword.control.render.gleamfc", "gleamfcKeyword"],

  // Nested raw text elements: CSS and JavaScript, not Gleam.
  [".nested", "color", "support.type.property-name.css", "cssTextProp"],
  ["const answer", "const", "storage.type.js", "javaScriptReserved"],

  // The markup continues after them.
  ["<my-element", "my-element", "entity.name.tag.html.gleamfc", "gleamfcTagName"],
  ["<my-element", "Title", "entity.name.type.gleam", "gleamIdentifier"],
  [".card { color", "color", "support.type.property-name.css", "cssTextProp"],
  ['<p class="last"', "last", "string.quoted.html.gleamfc", "gleamfcValue"],
  ['<p class="last"', "end", null, ""],
];

/// Gives the zero-based line and column of the target of a case.
export function locate(lines, [lineText, target]) {
  const line = lines.findIndex((text) => text.includes(lineText));
  if (line < 0) throw new Error(`fixture.gleamfc has no line with ${lineText}`);
  const start = lines[line].indexOf(lineText);
  const column = lines[line].indexOf(target, start);
  if (column < 0) throw new Error(`${target} is not after ${lineText}`);
  return { line, column };
}
