//// Tests of the text helpers.

import gleam/list
import gleam/string
import gleamfc/text

/// Parts that are difficult together: line breaks, a character with an accent
/// after it, a flag of two code points, and an emoji with a joiner.
const parts = [
  "a", "<b>", " ", "\n", "\r\n", "\r", "é", "e\u{301}", "\u{301}", "—", "日", "🇮🇩",
  "👩‍💻", "\u{0}", "\u{7f}", "",
]

pub fn graphemes_are_the_same_as_in_the_standard_library_test() {
  use a <- list.each(parts)
  use b <- list.each(parts)
  use c <- list.each(parts)
  let whole = a <> b <> c
  assert text.graphemes(whole) == string.to_graphemes(whole)
  assert text.length(whole) == string.length(whole)
}

/// All characters that the fast function can take without a search for groups.
pub fn plain_characters_are_the_same_as_in_the_standard_library_test() {
  use #(first, last) <- list.each([
    #(0x0, 0x2ff),
    #(0x2010, 0x2027),
    #(0x2190, 0x21ff),
  ])
  let whole =
    list.repeat(Nil, last - first + 1)
    |> list.index_map(fn(_, index) { first + index })
    |> list.filter_map(string.utf_codepoint)
    |> string.from_utf_codepoints
  assert text.graphemes(whole) == string.to_graphemes(whole)
  use char <- list.each(string.to_graphemes(whole))
  // The next line needs the slow function.
  let mixed = char <> char <> "a" <> char <> "\n\u{301}" <> char
  assert text.graphemes(mixed) == string.to_graphemes(mixed)
}
