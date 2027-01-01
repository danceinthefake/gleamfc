//// Lists the patterns that fit at the cursor, for example after `{:is `.
////
//// `gleam lsp` has no list of names in a pattern, but it has an action that
//// adds the missing patterns of a `case`. Thus, the functions here write the
//// block as a `case` expression that misses the pattern at the cursor. The
//// edits of the action then give the items of the list.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import gleamfc/cursor
import gleamfc/language_server/complete_text
import gleamfc/language_server/json_value.{
  type JsonValue, Array, Int, Object, String,
}
import gleamfc/language_server/place
import gleamfc/language_server/positions.{
  type Position, type Range, Position, Range,
}
import gleamfc/text
import gleamfc/unfinished

/// A question about the pattern at the cursor.
pub type Question {
  Question(
    /// It is `None` if no list is possible, for example in a string.
    trial: Option(Trial),
    /// The name before the cursor.
    prefix: String,
    /// The place of the name at the cursor.
    range: Range,
    /// True if the arguments of the pattern are after the cursor.
    has_arguments: Bool,
  )
}

/// A component file with a `case` expression in place of the block. `at` is in
/// the `case` that has no branch, and `end` is at the end of the expression.
/// For the answer, they must be the positions in the module.
pub type Trial {
  Trial(source: String, at: Position, end: Position)
}

/// A pattern of a block in the markup.
type Pattern {
  Pattern(
    /// The source before the braces with the pattern.
    before: String,
    /// The value that the block compares with the pattern.
    subject: String,
    /// The pattern to the cursor.
    code: String,
    /// The patterns of the other branches.
    others: List(String),
  )
}

/// The name of the part that the pattern does not have yet.
const part = "gleamfc_part"

// THE QUESTION ----------------------------------------------------------------

/// The question for the cursor. The result is an error if the cursor is not in
/// a pattern of a block.
pub fn question(source: String, at: Position) -> Result(Question, Nil) {
  let #(before, after) = positions.split_at(source, at)
  use pattern <- result.map(pattern(before, after))
  let prefix = name_at_end(pattern.code)
  let name = place.rest_of_code_name(after)
  let rest = text.drop_start(after, string.length(name))
  let start = string.drop_end(before, string.length(prefix))
  Question(
    trial: trial(pattern, prefix, after:, rest:) |> option.from_result,
    prefix:,
    range: Range(end_of(start), positions.after(at, name)),
    has_arguments: string.starts_with(rest, "("),
  )
}

/// Finds the block of the pattern. The braces around the cursor are usually not
/// complete, so this function looks only at the signs of the blocks.
fn pattern(before: String, after: String) -> Result(Pattern, Nil) {
  let tags = string.split(before, "{") |> list.reverse
  use #(tag, above) <- result.try(open_tag(tags, []))
  let before = string.drop_end(before, string.length(tag) + 1)
  use pattern <- result.try(
    result.lazy_or(
      {
        use code <- result.try(after_word(tag, ":is"))
        use #(before, subject, others) <- result.map(case_block(
          above,
          [tag],
          [],
          0,
        ))
        let others = list.append(others, branches_below(after))
        Pattern(before:, subject:, code:, others:)
      },
      fn() {
        use code <- result.try(
          after_word(tag, "#if")
          |> result.lazy_or(fn() { after_word(tag, ":else if") }),
        )
        case text.split_top_level(code, " is ") {
          [subject, first, ..rest] -> {
            let code = string.join([first, ..rest], " is ")
            Ok(Pattern(before:, subject:, code:, others: []))
          }
          _ -> Error(Nil)
        }
      },
    ),
  )
  // The code after `if` is a guard.
  use <- bool.guard(has_guard(pattern.code), Error(Nil))
  Ok(pattern)
}

/// The text of the block tag around the cursor. `tags` has the text after each
/// `{`, the last one first. A value such as `fn(a) { a }` has its own braces.
fn open_tag(
  tags: List(String),
  below: List(String),
) -> Result(#(String, List(String)), Nil) {
  case tags {
    [] | [_] -> Error(Nil)
    [tag, ..above] -> {
      let parts = [tag, ..below]
      case list.any(["#", ":", "/", "@"], string.starts_with(tag, _)) {
        False -> open_tag(above, parts)
        True -> {
          let tag = string.join(parts, "{")
          case cursor.take_expression(cursor.new(tag, 1, 1)) {
            Ok(_) -> Error(Nil)
            Error(Nil) -> Ok(#(tag, above))
          }
        }
      }
    }
  }
}

/// The code after a word and a white space.
fn after_word(tag: String, word: String) -> Result(String, Nil) {
  let code = text.drop_start(tag, string.length(word))
  let has_space = string.trim_start(code) != code
  case string.starts_with(tag, word) && has_space {
    True -> Ok(code)
    False -> Error(Nil)
  }
}

/// Goes up to the `{#case}` around the cursor. The result has the text before
/// the block, its value, and the patterns of its branches. `below` has the tags
/// after `tags`.
fn case_block(
  tags: List(String),
  below: List(String),
  found: List(String),
  depth: Int,
) -> Result(#(String, String, List(String)), Nil) {
  case tags {
    [] -> Error(Nil)
    [tag, ..above] -> {
      let next = fn(found, depth) {
        case_block(above, [tag, ..below], found, depth)
      }
      case tag {
        "/case" <> _ -> next(found, depth + 1)
        "#case" <> _ if depth == 0 -> {
          use subject <- result.map(code_in_braces(tag, below, "#case"))
          let before = list.reverse(above) |> string.join("{")
          #(before, subject, found)
        }
        "#case" <> _ -> next(found, depth - 1)
        _ ->
          case code_in_braces(tag, below, ":is") {
            Ok(code) if depth == 0 -> next([code, ..found], depth)
            _ -> next(found, depth)
          }
      }
    }
  }
}

/// The patterns of the branches from the cursor to the end of the block.
fn branches_below(after: String) -> List(String) {
  branches_loop(string.split(after, "{") |> list.drop(1), [], 0)
}

fn branches_loop(
  tags: List(String),
  found: List(String),
  depth: Int,
) -> List(String) {
  case tags {
    [] -> list.reverse(found)
    ["/case" <> _, ..] if depth == 0 -> list.reverse(found)
    ["/case" <> _, ..below] -> branches_loop(below, found, depth - 1)
    ["#case" <> _, ..below] -> branches_loop(below, found, depth + 1)
    [tag, ..below] ->
      case code_in_braces(tag, below, ":is") {
        Ok(code) if depth == 0 -> branches_loop(below, [code, ..found], depth)
        _ -> branches_loop(below, found, depth)
      }
  }
}

/// The code after a word, to the `}` of the tag. `below` has the text after each
/// later `{`, because the code can have its own braces.
fn code_in_braces(
  tag: String,
  below: List(String),
  word: String,
) -> Result(String, Nil) {
  use code <- result.try(after_word(tag, word))
  let take = fn(code) {
    cursor.take_expression(cursor.new(code, 1, 1))
    |> result.map(fn(taken) { taken.0 })
  }
  take(code)
  |> result.lazy_or(fn() { take(string.join([code, ..below], "{")) })
}

/// The name before the cursor, also with its module.
fn name_at_end(code: String) -> String {
  text.graphemes(code)
  |> list.reverse
  |> list.take_while(fn(char) {
    char == "." || text.is_name_char(string.lowercase(char))
  })
  |> list.reverse
  |> string.concat
}

// THE TRIAL -------------------------------------------------------------------

fn trial(
  pattern: Pattern,
  prefix: String,
  after after: String,
  rest rest: String,
) -> Result(Trial, Nil) {
  let alternatives = text.split_top_level(pattern.code, "|") |> list.reverse
  let current = list.first(alternatives) |> result.unwrap("")
  let start = string.drop_end(current, string.length(prefix))
  let others =
    list.append(list.drop(alternatives, 1), pattern.others)
    |> list.filter(is_useful)
  // A name that starts with a dot is the rest of `..`.
  let has_name_place =
    !string.starts_with(prefix, ".")
    && list.any(["(", "[", ",", ":"], string.ends_with(
      "," <> string.trim_end(start),
      _,
    ))
  use <- bool.guard(!has_name_place, Error(Nil))
  let has_more = string.starts_with(string.trim_start(rest), ",")
  // `empty_case` starts with a `case` that has no branch.
  use #(head, empty_case) <- result.try(case string.trim(start) {
    "" if !has_more -> Ok(whole_pattern(pattern.subject, others))
    _ -> part_of_pattern(pattern.subject, start, rest)
  })
  let before = pattern.before <> start_of_value(pattern.before)
  let text = before <> head <> empty_case
  use source <- result.map(complete_text.at(text <> "}" <> after, end_of(text)))
  Trial(
    source:,
    at: end_of(before <> head <> "ca"),
    end: end_of(string.drop_end(text, 1)),
  )
}

/// The text before the expression. Text is not permitted in each element, for
/// example in `<tr>`, and a `{@let}` is not permitted in a component call.
fn start_of_value(before: String) -> String {
  case place.at_exact_end(before), place.at_exact_end(before <> "</") {
    place.Attribute(..), _ -> "data-gleamfc={"
    _, place.ClosingTag(open: [place.OpenTag(name), ..], ..) ->
      case string.contains(name, ".") {
        True -> "{"
        False -> "{@let gleamfc_value = "
      }
    _, _ -> "{@let gleamfc_value = "
  }
}

/// True if other values stay after a pattern. Gleam does not count a pattern
/// with a guard, and after a pattern for all values, none is missing.
fn is_useful(pattern: String) -> Bool {
  let is_for_all =
    text.split_top_level(pattern, ",")
    |> list.all(fn(part) {
      let part = string.trim(part)
      string.starts_with(part, "_") || text.is_name(part)
    })
  !is_for_all && !has_guard(pattern)
}

fn has_guard(pattern: String) -> Bool {
  list.length(text.split_top_level(pattern, " if ")) > 1
}

/// The expression for the start of a pattern. Its `case` has the other branches.
/// If they have all patterns, the `case` in its value still gives a list.
fn whole_pattern(subject: String, others: List(String)) -> #(String, String) {
  let subject = string.trim(subject)
  let empty_case = "case " <> subject <> " { }"
  let clauses =
    list.map(others, fn(other) { string.trim(other) <> " -> \"\" " })
  case others, text.split_top_level(subject, ",") {
    [_, ..], [first, ..rest] -> {
      let values = string.join([first <> " }", ..rest], ",")
      let branches = " { " <> string.concat(clauses) <> "}"
      #("case { let _ = ", empty_case <> " " <> values <> branches)
    }
    _, _ -> #("", empty_case)
  }
}

/// The expression for a place in a pattern, for example in `Ok(`. A variable
/// takes the place, and a second `case` asks for the patterns of the variable.
fn part_of_pattern(
  subject: String,
  start: String,
  rest: String,
) -> Result(#(String, String), Nil) {
  // In a string or a comment, no name is possible.
  use _ <- result.map(unfinished.ending(start <> part))
  let values = list.length(text.split_top_level(subject, ","))
  let index = list.length(text.split_top_level(start, ","))
  let head =
    "case "
    <> string.trim(subject)
    <> " { "
    <> string.trim_start(start)
    <> part
    <> ends(open_brackets(text.graphemes(start), []), commas(rest))
    <> string.repeat(", _", values - index)
    <> " -> "
  let all = "_" <> string.repeat(", _", values - 1)
  #(head, "case " <> part <> " { } " <> all <> " -> \"\" }")
}

/// The open brackets of a pattern, the innermost one first.
fn open_brackets(chars: List(String), open: List(String)) -> List(String) {
  case chars {
    [] -> open
    ["\"", ..rest] -> open_brackets(after_string(rest), open)
    ["#", "(", ..rest] -> open_brackets(rest, ["#(", ..open])
    ["(" as char, ..rest] | ["[" as char, ..rest] ->
      open_brackets(rest, [char, ..open])
    [")", ..rest] | ["]", ..rest] -> open_brackets(rest, list.drop(open, 1))
    [_, ..rest] -> open_brackets(rest, open)
  }
}

fn after_string(chars: List(String)) -> List(String) {
  case chars {
    [] -> []
    ["\\", _, ..rest] -> after_string(rest)
    ["\"", ..rest] -> rest
    [_, ..rest] -> after_string(rest)
  }
}

/// For each open bracket, the number of commas between it and the cursor. Only
/// the text after the cursor tells how many values a tuple has.
fn commas(rest: String) -> List(Int) {
  commas_loop(text.graphemes(text.first_line(rest)), 0, 0, [])
}

fn commas_loop(
  chars: List(String),
  depth: Int,
  count: Int,
  found: List(Int),
) -> List(Int) {
  case chars {
    [] | ["}", ..] -> list.reverse(found)
    ["\"", ..rest] -> commas_loop(after_string(rest), depth, count, found)
    ["(", ..rest] | ["[", ..rest] -> commas_loop(rest, depth + 1, count, found)
    [")", ..rest] | ["]", ..rest] if depth == 0 ->
      commas_loop(rest, 0, 0, [count, ..found])
    [")", ..rest] | ["]", ..rest] -> commas_loop(rest, depth - 1, count, found)
    [",", ..rest] if depth == 0 -> commas_loop(rest, depth, count + 1, found)
    [_, ..rest] -> commas_loop(rest, depth, count, found)
  }
}

/// Closes the brackets. `..` stands for all arguments and items that the
/// pattern does not have yet.
fn ends(open: List(String), commas: List(Int)) -> String {
  let count = list.first(commas) |> result.unwrap(0)
  case open {
    [] -> ""
    ["#(", ..open] ->
      string.repeat(", _", count) <> ")" <> ends(open, list.drop(commas, 1))
    ["[", ..open] -> ", ..]" <> ends(open, list.drop(commas, 1))
    [_, ..open] -> ", ..)" <> ends(open, list.drop(commas, 1))
  }
}

fn end_of(text: String) -> Position {
  positions.after(Position(0, 0), text)
}

/// The trial with its positions in the module.
pub fn in_module(
  trial: Trial,
  generated: fn(Position) -> Result(Position, Nil),
) -> Result(Trial, Nil) {
  use at <- result.try(generated(trial.at))
  use end <- result.map(generated(trial.end))
  Trial(..trial, at:, end:)
}

// THE LIST --------------------------------------------------------------------

/// The list for the editor, from the actions of `gleam lsp`. `import_edits`
/// gives the edits for a module that the script does not import yet, from its
/// last part and the name of a constructor.
pub fn items(
  question: Question,
  actions: JsonValue,
  has_snippets: Bool,
  import_edits: fn(String, String) -> List(JsonValue),
) -> JsonValue {
  let patterns = missing_patterns(question, actions)
  // The constructors with the same module name are in one module. The search for
  // it reads many files, so it runs one time.
  let edits =
    list.flat_map(patterns, names_with_module)
    |> list.fold([], fn(found, name) {
      case list.key_find(found, name.0) {
        Ok(_) -> found
        Error(Nil) -> [#(name.0, import_edits(name.0, name.1)), ..found]
      }
    })
  {
    use pattern, index <- list.index_map(patterns)
    let edits =
      names_with_module(pattern)
      |> list.map(fn(name) { name.0 })
      |> list.unique
      |> list.filter_map(list.key_find(edits, _))
      |> list.flatten
    item(question, pattern, index, has_snippets)
    |> json_value.set("additionalTextEdits", Array(edits))
  }
  |> Array
}

/// The module and the name of each constructor such as `issue.Todo`.
fn names_with_module(pattern: String) -> List(#(String, String)) {
  use #(before, after) <- list.filter_map(
    string.split(pattern, ".") |> list.window_by_2,
  )
  case name_at_end(before), place.rest_of_code_name(after) {
    "", _ | _, "" -> Error(Nil)
    module, name -> Ok(#(module, name))
  }
}

/// The patterns that the other branches do not have, or all patterns if there
/// are none. `gleam lsp` gives an action for each `case` around the place. The
/// one with the first edits is the innermost one.
fn missing_patterns(question: Question, actions: JsonValue) -> List(String) {
  let added = case actions {
    Array(actions) -> list.filter_map(actions, added_patterns)
    _ -> []
  }
  // A `case` of an outer block ends after the expression.
  let is_ours = fn(added: Added) {
    case question.trial {
      Some(trial) ->
        positions.compare_positions(added.at, trial.end) != order.Gt
      None -> False
    }
  }
  let added =
    list.filter(added, is_ours)
    |> list.sort(fn(a, b) { positions.compare_positions(a.at, b.at) })
  case added {
    [_, Added(patterns: [_, ..] as patterns, ..), ..] -> patterns
    [all, ..] -> all.patterns
    [] -> []
  }
}

/// The patterns that an action adds to a `case`.
type Added {
  Added(at: Position, patterns: List(String))
}

/// Reads an action of `gleam lsp`. `_` is for a type with no list of patterns,
/// for example `String`.
fn added_patterns(action: JsonValue) -> Result(Added, Nil) {
  let title = json_value.get_string(action, ["title"])
  use <- bool.guard(title != Ok("Add missing patterns"), Error(Nil))
  use #(edits, first) <- result.try(
    case json_value.get(action, ["edit", "changes"]) {
      Ok(Object([#(_, Array([first, ..] as edits)), ..])) -> Ok(#(edits, first))
      _ -> Error(Nil)
    },
  )
  use range <- result.try(json_value.get(first, ["range"]))
  use range <- result.map(positions.range_from_json(range))
  let patterns = {
    use edit <- list.filter_map(edits)
    use text <- result.try(json_value.get_string(edit, ["newText"]))
    use #(pattern, _) <- result.try(string.split_once(text, " -> todo"))
    case string.trim(pattern) {
      "_" -> Error(Nil)
      pattern -> Ok(pattern)
    }
  }
  Added(at: range.start, patterns:)
}

fn item(
  question: Question,
  pattern: String,
  index: Int,
  has_snippets: Bool,
) -> JsonValue {
  let Question(prefix:, range:, has_arguments:, ..) = question
  let name = string.split_once(pattern, "(") |> result.map(fn(s) { s.0 })
  let label = case has_arguments, name {
    True, Ok(name) -> name
    _, _ -> pattern
  }
  let code = case has_snippets {
    True -> with_stops(label)
    False -> label
  }
  let format = case has_snippets {
    True -> 2
    False -> 1
  }
  let order = string.pad_start(int.to_string(index), 4, "0")
  let edit =
    Object([
      #("range", positions.range_to_json(range)),
      #("newText", String(code)),
    ])
  Object([
    #("label", String(label)),
    // An item of an enumeration.
    #("kind", Int(20)),
    #("sortText", String(order)),
    #("filterText", String(filter_text(label, prefix))),
    #("insertTextFormat", Int(format)),
    #("textEdit", edit),
  ])
}

/// The text that the editor compares with the name at the cursor. A person can
/// type `To` for `issue.Todo`, or `issue.To` if the script imports `Todo`.
fn filter_text(label: String, prefix: String) -> String {
  let name = case string.split_once(label, ".") {
    Ok(#(module, name)) ->
      case text.is_name(module) {
        True -> name
        False -> label
      }
    Error(Nil) -> label
  }
  let starts_with_capital = string.lowercase(prefix) != prefix
  case string.split_once(prefix, ".") {
    Ok(#(module, _)) -> module <> "." <> name
    Error(Nil) if starts_with_capital -> name
    Error(Nil) -> label
  }
}

/// Makes a place for the cursor from each `_`, but not in a name.
fn with_stops(pattern: String) -> String {
  stops_loop(text.graphemes(pattern), "", 1, "")
}

fn stops_loop(
  chars: List(String),
  before: String,
  number: Int,
  done: String,
) -> String {
  let is_in_name = fn(char) { text.is_name_char(string.lowercase(char)) }
  let next_is_name = case chars {
    [_, next, ..] -> is_in_name(next)
    _ -> False
  }
  case chars {
    [] -> done
    ["_", ..rest] if !next_is_name ->
      case is_in_name(before) {
        True -> stops_loop(rest, "_", number, done <> "_")
        False -> {
          let stop = "${" <> int.to_string(number) <> ":_}"
          stops_loop(rest, "_", number + 1, done <> stop)
        }
      }
    [char, ..rest] -> stops_loop(rest, char, number, done <> char)
  }
}
