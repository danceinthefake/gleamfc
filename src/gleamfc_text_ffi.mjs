// Splits a text into characters quickly. src/gleamfc_text_ffi.erl has the same
// function for Erlang.
import { toList } from "./gleam.mjs";

// These characters never join with each other: ASCII without `\r`, Latin
// letters, punctuation such as `—`, and arrows. Each one is one code unit.
const plain = /^[\0-\f\x0e-\x7f\xa0-\xac\xae-\u02ff\u2010-\u2027\u2190-\u21ff]*$/;

// `slow` finds the characters of each Unicode text. Most lines of a component
// have only plain characters and do not need it.
export function graphemes(text, slow) {
  if (plain.test(text)) return toList(text.split(""));
  // `\r\n` is one character.
  if (text.includes("\r")) return slow(text);
  const found = [];
  for (const [index, line] of text.split("\n").entries()) {
    if (index > 0) found.push("\n");
    for (const char of plain.test(line) ? line : slow(line)) found.push(char);
  }
  return toList(found);
}
