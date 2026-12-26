//// Finds each `{#case}` block that an `{#if}` with a pattern can replace. One
//// of its two branches is empty, for example `{:is None}`.
////
//// The two forms must have the same meaning. An `{#if}` uses its other branch
//// for each value that does not match, so the kept branch must not depend on a
//// pattern before it.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string
import gleamfc/cursor.{type Cursor}
import gleamfc/language_server/blocks.{type Tag, Tag}
import gleamfc/language_server/place.{OpenTag}
import gleamfc/language_server/positions.{type Range, Position, Range}
import gleamfc/language_server/tokens
import gleamfc/template.{IsTrue, Matches}
import gleamfc/text

/// A new text for a block. `condition` is the code after `{#if`.
pub type Change {
  Change(block: Range, condition: String, text: String)
}

/// The changes for the blocks that have a `{#case}`, `{:is}`, or `{/case}` tag
/// in a range. The text must have no error that gleamfc reports.
pub fn changes(source: String, range: Range) -> List(Change) {
  use <- bool.guard(!string.contains(source, "{#case"), [])
  let source = string.replace(source, "\r\n", "\n")
  let start = cursor.new(source, 1, 1)
  use block <- list.filter_map(case_blocks(blocks.tags(start, []), [], []))
  let is_near =
    list.any([block.open, block.close, ..block.clauses], fn(tag) {
      tokens.touches(range_between(start, tag.start, tag.end), range)
    })
  use <- bool.guard(!is_near, Error(Nil))
  use #(condition, text) <- result.map(change(start, block))
  let block = range_between(start, block.open.start, block.close.end)
  Change(block:, condition:, text:)
}

fn range_between(start: Cursor, from: Cursor, to: Cursor) -> Range {
  let first = positions.after(Position(0, 0), cursor.text_between(start, from))
  Range(first, positions.after(first, cursor.text_between(from, to)))
}

// BLOCKS ----------------------------------------------------------------------

type Block {
  Block(open: Tag, clauses: List(Tag), close: Tag)
}

/// `open` has the blocks with no end yet, the inner one first. Each block has
/// its opening tag and its `{:...}` tags, the last one first.
fn case_blocks(
  tags: List(Tag),
  open: List(#(Tag, List(Tag))),
  found: List(Block),
) -> List(Block) {
  case tags, open {
    [], _ -> found
    [Tag(code: "@" <> _, ..), ..rest], _ -> case_blocks(rest, open, found)
    [Tag(code: "#" <> _, ..) as tag, ..rest], _ ->
      case_blocks(rest, [#(tag, []), ..open], found)
    [Tag(code: ":" <> _, ..) as tag, ..rest], [#(first, clauses), ..outer] ->
      case_blocks(rest, [#(first, [tag, ..clauses]), ..outer], found)
    [close, ..rest], [#(first, clauses), ..outer] ->
      case close.code {
        "/case" -> {
          let block = Block(first, list.reverse(clauses), close)
          case_blocks(rest, outer, [block, ..found])
        }
        _ -> case_blocks(rest, outer, found)
      }
    [_, ..rest], [] -> case_blocks(rest, [], found)
  }
}

// THE NEW TEXT ----------------------------------------------------------------

fn change(file: Cursor, block: Block) -> Result(#(String, String), Nil) {
  use #(first, second) <- result.try(case block.clauses {
    [first, second] -> Ok(#(first, second))
    _ -> Error(Nil)
  })
  use subject <- result.try(after_word(block.open, "#case"))
  use first_pattern <- result.try(after_word(first, ":is"))
  use second_pattern <- result.try(after_word(second, ":is"))
  let first_body = cursor.text_between(first.end, second.start)
  let second_body = cursor.text_between(second.end, block.close.start)

  let before = cursor.text_between(file, block.open.start)
  let keeps_space = is_in_pre(before)
  let is_empty = is_empty(_, keeps_space)
  use #(clause, pattern, body) <- result.try(
    case is_empty(first_body), is_empty(second_body) {
      False, True -> Ok(#(first, first_pattern, first_body))
      True, False ->
        case are_disjoint(first_pattern, second_pattern) {
          True -> Ok(#(second, second_pattern, second_body))
          False -> Error(Nil)
        }
      _, _ -> Error(Nil)
    },
  )
  use condition <- result.map(condition(subject, pattern))
  let from = blocks.indentation(cursor.text_between(file, clause.start))
  let body = case from, blocks.indentation(before) {
    Ok(from), Ok(to) if !keeps_space -> move_left(body, from, to)
    _, _ -> body
  }
  #(condition, "{#if " <> condition <> "}" <> body <> "{/if}")
}

fn after_word(tag: Tag, word: String) -> Result(String, Nil) {
  let rest = text.drop_start(tag.code, string.length(word))
  let code = string.trim(rest)
  case string.starts_with(tag.code, word) && code != "" && rest != code {
    True -> Ok(code)
    False -> Error(Nil)
  }
}

/// The code for `{#if`. It is an error if gleamfc reads the code in another
/// way, for example because of a comment or a second ` is `.
fn condition(subject: String, pattern: String) -> Result(String, Nil) {
  let is_list = list.length(text.split_top_level(subject, ",")) > 1
  let code = subject <> " is " <> pattern
  case pattern, template.condition(code) {
    _, _ if is_list -> Error(Nil)
    "True", _ if subject != "" ->
      case template.condition(subject) {
        IsTrue(_) -> Ok(subject)
        Matches(..) -> Error(Nil)
      }
    _, Matches(found, rest) if found == subject && rest == pattern -> Ok(code)
    _, _ -> Error(Nil)
  }
}

/// True if no value matches both patterns. Only simple cases are True: two
/// different constructors, or `[]` and a list with an item.
fn are_disjoint(first: String, second: String) -> Bool {
  let has_choice = fn(pattern) {
    list.length(text.split_top_level(pattern, "|")) > 1
  }
  use <- bool.guard(has_choice(first) || has_choice(second), False)
  case first, second {
    "[]", "[]" | "[]", "[.." <> _ -> False
    "[]", "[" <> _ -> True
    _, _ ->
      case constructor(first), constructor(second) {
        Ok(first), Ok(second) -> first != second
        _, _ -> False
      }
  }
}

/// The name of the constructor at the start of a pattern, with no module.
fn constructor(pattern: String) -> Result(String, Nil) {
  let #(name, _) =
    cursor.take_while(cursor.new(pattern, 1, 1), fn(char) {
      char == "." || positions.is_name_char(char)
    })
  use name <- result.try(list.last(string.split(name, ".")))
  use first <- result.try(string.first(name))
  case string.lowercase(first) != first {
    True -> Ok(name)
    False -> Error(Nil)
  }
}

// WHITE SPACE -----------------------------------------------------------------

/// True if a branch shows nothing. A space with no line break is a text. In a
/// `<pre>`, each white space is a text.
fn is_empty(body: String, keeps_space: Bool) -> Bool {
  body == ""
  || !keeps_space
  && string.trim(body) == ""
  && string.contains(body, "\n")
}

fn is_in_pre(before: String) -> Bool {
  case place.at_end(before <> "{#") {
    place.Block(open:, ..) -> list.contains(open, OpenTag("pre"))
    _ -> False
  }
}

/// Moves the lines of a branch to the left, because an `{#if}` has no `{:is}`
/// between its tag and its content. If the branch is not deeper than the block,
/// its lines do not move.
fn move_left(body: String, from: String, to: String) -> String {
  use <- bool.guard(blocks.has_raw_text(body), body)
  let body = case string.starts_with(from, to) {
    True -> blocks.move(body, from, to)
    False -> body
  }
  // The closing tag has the same indentation as the opening tag.
  case list.reverse(string.split(body, "\n")) {
    [last, before, ..rest] ->
      case string.trim(last) {
        "" -> string.join(list.reverse([to, before, ..rest]), "\n")
        _ -> body
      }
    _ -> body
  }
}
