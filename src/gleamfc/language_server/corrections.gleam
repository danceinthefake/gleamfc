//// The changes that correct a message about the syntax of other frameworks,
//// for example `@click="save"` to `on:click={save}`. See
//// `gleamfc/other_syntax`.
////
//// A change is only a proposal, because this module reads the text and not the
//// full markup. Thus, it compiles the new text and compares the messages.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/pair
import gleam/result
import gleam/string
import gleamfc/cursor.{type Cursor}
import gleamfc/diagnostic.{type Diagnostic}
import gleamfc/html_names
import gleamfc/language_server/actions.{type Edit, Edit}
import gleamfc/language_server/positions.{type Range, Position, Range}
import gleamfc/language_server/tokens
import gleamfc/other_syntax
import gleamfc/text

/// `place` is the text that the message is about. The edits have no common
/// text.
pub type Correction {
  Correction(title: String, place: Range, edits: List(Edit))
}

/// The messages of a text.
pub type Messages {
  Messages(errors: List(Diagnostic), warnings: List(Diagnostic))
}

/// A change of the text `old`. `before` is all text of the file before it.
type Change {
  Change(before: String, old: String, new: String)
}

/// A text with its messages.
pub type Checked {
  Checked(source: String, messages: Messages)
}

/// The text after a correction. The result is an error if the messages do not
/// prove that the correction is good.
pub fn corrected(
  old: Checked,
  found: Correction,
  error: Diagnostic,
  compile: fn(String) -> Messages,
) -> Result(Checked, Nil) {
  let new = apply(old, [found], compile)
  let is_later = fn(other: Diagnostic) {
    other.line > error.line
    || other.line == error.line
    && other.column > error.column
  }
  let extra = new_messages(old, new)
  let has_no_more_errors =
    list.length(new.messages.errors) <= list.length(old.messages.errors)
  // A mistake can hide the next one in the same tag. After its correction, the
  // compiler then reports that one.
  let is_good =
    is_better(new.messages, old.messages)
    || !list.contains(all_messages(new), error)
    && {
      list.all(extra, has_correction(new, _))
      || has_no_more_errors
      && list.all(extra, is_later)
    }
  case is_good {
    True -> Ok(new)
    False -> Error(Nil)
  }
}

/// True if there are fewer messages. After the last error, there can be more
/// warnings, because the compiler can then do all its checks.
fn is_better(new: Messages, old: Messages) -> Bool {
  let errors = list.length(new.errors) - list.length(old.errors)
  let warnings = list.length(new.warnings) - list.length(old.warnings)
  errors < 0 || errors == 0 && warnings < 0
}

fn apply(
  old: Checked,
  corrections: List(Correction),
  compile: fn(String) -> Messages,
) -> Checked {
  let edits = list.flat_map(corrections, fn(found) { found.edits })
  let source = actions.apply(old.source, edits)
  Checked(source:, messages: compile(source))
}

fn all_messages(text: Checked) -> List(Diagnostic) {
  list.append(text.messages.errors, text.messages.warnings)
}

fn has_correction(text: Checked, message: Diagnostic) -> Bool {
  correction(text.source, message) != Error(Nil)
}

/// The messages that were not there before. The edits move the places, so only
/// the texts count. If there are errors in both texts, it ignores the warnings.
fn new_messages(old: Checked, new: Checked) -> List(Diagnostic) {
  let known = list.map(all_messages(old), fn(error) { error.message })
  let messages = case new.messages.errors {
    // The compiler does some checks only if there is no error.
    [] if old.messages.errors != [] -> []
    _ -> all_messages(new)
  }
  let #(_, extra) =
    list.fold(messages, #(known, []), fn(state, error) {
      let #(known, extra) = state
      case list.split_while(known, fn(text) { text != error.message }) {
        #(before, [_, ..after]) -> #(list.append(before, after), extra)
        #(_, []) -> #(known, [error, ..extra])
      }
    })
  extra
}

/// Corrects all mistakes of a text. The result has the new text and the number
/// of mistakes that it corrects.
pub fn all(text: Checked, compile: fn(String) -> Messages) -> #(String, Int) {
  all_loop(text, compile, 0, 100)
}

/// `rounds` is a limit, so that two corrections cannot undo each other without
/// an end.
fn all_loop(
  text: Checked,
  compile: fn(String) -> Messages,
  count: Int,
  rounds: Int,
) -> #(String, Int) {
  let found = separate(text)
  use <- bool.guard(found == [] || rounds == 0, #(text.source, count))
  let next = fn(new, found) {
    all_loop(new, compile, count + list.length(found), rounds - 1)
  }
  // Usually, all changes are correct, and one compile proves it. If not, each
  // change needs its own proof.
  let new = apply(text, list.map(found, pair.first), compile)
  let is_good = list.all(new_messages(text, new), has_correction(new, _))
  use <- bool.lazy_guard(is_good, fn() { next(new, found) })
  let proved =
    list.filter(found, fn(found) {
      corrected(text, found.0, found.1, compile) != Error(Nil)
    })
  case proved {
    [] -> #(text.source, count)
    [first, ..] -> {
      let new = apply(text, list.map(proved, pair.first), compile)
      let is_good =
        list.length(new.messages.errors) <= list.length(text.messages.errors)
        || list.all(new_messages(text, new), has_correction(new, _))
      case is_good {
        True -> next(new, proved)
        False -> next(apply(text, [first.0], compile), [first])
      }
    }
  }
}

/// The corrections of a text that do not change the same place, with their
/// messages.
fn separate(text: Checked) -> List(#(Correction, Diagnostic)) {
  use kept, error <- list.fold(all_messages(text), [])
  let used =
    list.flat_map(kept, fn(kept: #(Correction, Diagnostic)) { { kept.0 }.edits })
  let is_free = fn(edit: Edit) {
    !list.any(used, fn(other) { tokens.touches(edit.range, other.range) })
  }
  case correction(text.source, error) {
    Ok(found) ->
      case list.all(found.edits, is_free) {
        True -> [#(found, error), ..kept]
        False -> kept
      }
    Error(Nil) -> kept
  }
}

/// Finds the change for a message of gleamfc.
pub fn correction(
  source: String,
  error: Diagnostic,
) -> Result(Correction, Nil) {
  let source = string.replace(source, "\r\n", "\n")
  use #(before, rest) <- result.try(split_at(source, error.line, error.column))
  let at = cursor.new(rest, error.line, error.column)
  use #(title, changes) <- result.try(case rest {
    "{/*" <> comment -> html_comment(before, comment)
    "{..." <> _ ->
      Ok(#("Change `...` to `..`", [Change(before <> "{", "...", "..")]))
    "{" <> _ -> result.or(condition(before, at), block(before, rest))
    "<" <> _ -> call(before, rest, error.message)
    _ -> attribute(before, at)
  })
  use first <- result.map(list.first(changes))
  let edits =
    list.map(changes, fn(change) { Edit(range_of(change), change.new) })
  Correction(title:, place: range_of(first), edits:)
}

/// The text before a place and the text after it. A file can have many messages,
/// so this does not read each character before the place.
fn split_at(
  source: String,
  line: Int,
  column: Int,
) -> Result(#(String, String), Nil) {
  let #(before, after) = list.split(string.split(source, "\n"), line - 1)
  use #(line, after) <- result.try(case after {
    [line, ..after] -> Ok(#(line, after))
    [] -> Error(Nil)
  })
  let #(start, end) = list.split(text.graphemes(line), column - 1)
  let rest = string.join([string.concat(end), ..after], "\n")
  use <- bool.guard(rest == "", Error(Nil))
  let before = list.append(before, [string.concat(start)])
  Ok(#(string.join(before, "\n"), rest))
}

fn range_of(change: Change) -> Range {
  let start = positions.after(Position(0, 0), change.before)
  Range(start, positions.after(start, change.old))
}

fn change_title(old: String, new: String) -> String {
  "Change `" <> old <> "` to `" <> new <> "`"
}

// BRACES ----------------------------------------------------------------------

fn html_comment(
  before: String,
  comment: String,
) -> Result(#(String, List(Change)), Nil) {
  use #(comment, _) <- result.try(string.split_once(comment, "*/}"))
  // An HTML comment ends at these characters.
  use <- bool.guard(string.contains(comment, "--"), Error(Nil))
  let new = "<!-- " <> string.trim(comment) <> " -->"
  Ok(
    #("Change to an HTML comment", [
      Change(before, "{/*" <> comment <> "*/}", new),
    ]),
  )
}

/// `and`, `or`, and `not` in the condition of a correct tag.
fn condition(
  before: String,
  at: Cursor,
) -> Result(#(String, List(Change)), Nil) {
  use tag <- result.try(
    list.find(["{#if ", "{:else if "], cursor.starts_with(at, _)),
  )
  let start = cursor.skip(at, tag)
  use #(code, _) <- result.try(cursor.take_expression(start))
  use _ <- result.try(other_syntax.condition(code))
  let new = other_syntax.correct_condition(code)
  // The expression has no white space at its ends, but the text can have it.
  use #(space, _) <- result.map(string.split_once(
    string.concat(start.chars),
    code,
  ))
  #(change_title(code, new), [Change(before <> tag <> space, code, new)])
}

/// A tag with a wrong sign or a wrong word, and the end tag of its block.
fn block(before: String, rest: String) -> Result(#(String, List(Change)), Nil) {
  let sign = case rest {
    "{#" <> _ -> "#"
    "{:" <> _ -> ":"
    "{@" <> _ -> "@"
    _ -> ""
  }
  let after_sign = text.drop_start(rest, 1 + string.length(sign))
  let word = take_name(after_sign)
  use new <- result.try(other_syntax.correct_block(word))
  let old = "{" <> sign <> word
  let new = "{" <> new
  use <- bool.guard(old == new, Error(Nil))
  let after = text.drop_start(after_sign, string.length(word))
  let header = case word, cursor.take_expression(cursor.new(after, 1, 1)) {
    "for", Ok(#(header, _)) -> loop_header(before <> old, after, header)
    _, _ -> []
  }
  let end = case new {
    "{#" <> name if name != word -> {
      let opens = ["{#" <> word, "{" <> word]
      case closing(after, opens, "{/" <> word <> "}", 1, "") {
        Ok(inside) -> [Change(before <> old <> inside <> "{/", word, name)]
        Error(Nil) -> []
      }
    }
    _ -> []
  }
  let changes = [Change(before, old, new), ..list.append(header, end)]
  Ok(#(change_title(old, new), changes))
}

/// `item in items` of other languages is `items as item`.
fn loop_header(before: String, after: String, header: String) -> List(Change) {
  case string.split_once(header, " in "), string.split_once(after, header) {
    Ok(#(item, items)), Ok(#(space, _)) -> {
      let new = string.trim(items) <> " as " <> string.trim(item)
      [Change(before <> space, header, new)]
    }
    _, _ -> []
  }
}

/// The text before the end tag of the element or block that is open at the
/// start of `text`.
fn closing(
  text: String,
  opens: List(String),
  close: String,
  depth: Int,
  done: String,
) -> Result(String, Nil) {
  use #(inside, rest) <- result.try(string.split_once(text, close))
  let count =
    list.fold(opens, 0, fn(count, open) {
      count + list.length(string.split(inside, open)) - 1
    })
  case depth + count - 1 {
    0 -> Ok(done <> inside)
    depth -> closing(rest, opens, close, depth, done <> inside <> close)
  }
}

fn take_name(code: String) -> String {
  cursor.new(code, 1, 1)
  |> cursor.take_while(is_name_char)
  |> fn(name) { name.0 }
}

fn is_name_char(char: String) -> Bool {
  char == "_" || text.is_name(string.lowercase(char))
}

// COMPONENT CALLS -------------------------------------------------------------

fn call(
  before: String,
  rest: String,
  message: String,
) -> Result(#(String, List(Change)), Nil) {
  let after = text.drop_start(rest, 1)
  let tag =
    cursor.new(after, 1, 1)
    |> cursor.take_while(fn(char) {
      is_name_char(char) || char == "." || string.contains("0123456789", char)
    })
  let tag = tag.0
  let after = text.drop_start(after, string.length(tag))
  use <- result.lazy_or(argument(before <> "<" <> tag, after, message))
  case other_syntax.missing_name(message) {
    Ok(name) -> {
      let old = "{" <> name <> "}"
      let new = name <> "=" <> old
      use #(inside, _) <- result.map(string.split_once(after, " " <> old))
      let before = before <> "<" <> tag <> inside <> " "
      #(change_title(old, new), [Change(before, old, new)])
    }
    Error(Nil) -> {
      use new <- result.map(
        list.find([tag <> ".view", "." <> tag], fn(new) {
          string.ends_with(message, "write <" <> new <> " />.")
          || string.ends_with(message, ": <" <> new <> " />.")
        }),
      )
      let before = before <> "<"
      let end = case string.split_once(after, "</" <> tag <> ">") {
        // The next element with this name has the end tag.
        Ok(#(inside, _)) ->
          case string.contains(inside, "<" <> tag) {
            True -> []
            False -> [Change(before <> tag <> inside <> "</", tag, new)]
          }
        Error(Nil) -> []
      }
      let title = change_title("<" <> tag <> ">", "<" <> new <> ">")
      #(title, [Change(before, tag, new), ..end])
    }
  }
}

/// A wrong name of an argument. The message is about the start of the call.
fn argument(
  before: String,
  after: String,
  message: String,
) -> Result(#(String, List(Change)), Nil) {
  use name <- result.try(other_syntax.wrong_argument(message))
  use #(space, inside) <- result.try(
    [" ", "\n"]
    |> list.filter_map(fn(space) {
      string.split_once(after, space <> name <> "=")
      |> result.map(fn(parts) { #(space, parts.0) })
    })
    |> list.sort(fn(a, b) {
      int.compare(string.length(a.1), string.length(b.1))
    })
    |> list.first,
  )
  let inside = inside <> space
  let rest = text.drop_start(after, string.length(inside))
  attribute(before <> inside, cursor.new(rest, 1, 1))
}

// ATTRIBUTES ------------------------------------------------------------------

/// The value of an attribute in the text.
type Value {
  /// `"text"`, with the text.
  Quoted(String)
  /// `{code}`, with the code.
  Braces(String)
}

fn attribute(
  before: String,
  at: Cursor,
) -> Result(#(String, List(Change)), Nil) {
  let #(name, rest) =
    cursor.take_while(at, fn(char) {
      !cursor.is_space(char)
      && !list.contains(["=", ">", "/", "{", "}", "\"", "'", "<"], char)
    })
  use <- bool.guard(name == "", Error(Nil))
  let value = value(rest)
  let is_key = list.contains(["key", ":key", "v-bind:key"], name)
  let is_boolean = list.contains(html_names.boolean_attributes, name)
  case name, value {
    _, _ if is_key -> key(before, name, value)
    _, Some(#(Quoted("false"), text)) if is_boolean ->
      remove(before, name <> text)
    _, _ ->
      case string.contains(name, ","), other_syntax.correct_attribute(name) {
        True, _ -> {
          let new = string.replace(name, ",", "")
          Ok(#("Remove the comma", [Change(before, name, new)]))
        }
        False, Ok(new) -> {
          let changes = [Change(before, name, new)]
          let is_code =
            string.starts_with(name, "@")
            || string.starts_with(name, ":")
            || string.starts_with(name, "v-")
          use value <- result.map(case value {
            Some(#(Quoted(code), text)) if is_code -> {
              use code <- result.map(expression(code))
              [Change(before <> name <> "=", text.drop_start(text, 1), code)]
            }
            _ -> Ok([])
          })
          #(change_title(name, new), list.append(changes, value))
        }
        False, Error(Nil) -> spaces(before, name, rest)
      }
  }
}

/// The value after the name of an attribute, and its text with the `=`.
fn value(rest: Cursor) -> Option(#(Value, String)) {
  let start = cursor.advance(rest)
  let found = case cursor.peek(rest), cursor.peek(start) {
    Ok("="), Ok("{") ->
      cursor.take_expression(cursor.advance(start))
      |> result.map(fn(found) { #(Braces(found.0), found.1) })
    Ok("="), Ok("\"" as quote) | Ok("="), Ok("'" as quote) ->
      cursor.take_until(cursor.advance(start), quote)
      |> result.map(fn(found) { #(Quoted(found.0), cursor.advance(found.1)) })
    _, _ -> Error(Nil)
  }
  case found {
    Ok(#(value, end)) -> Some(#(value, cursor.text_between(rest, end)))
    Error(Nil) -> None
  }
}

/// The value of a directive is JavaScript. Only code that can also be Gleam has
/// a correction.
fn expression(code: String) -> Result(String, Nil) {
  let is_other =
    list.any(["'", "{", "=", "?", "`", ";", "["], string.contains(code, _))
  use <- bool.guard(is_other || string.trim(code) == "", Error(Nil))
  Ok("{" <> string.trim(code) <> "}")
}

/// `disabled="false"` is on, so the author wants no attribute.
fn remove(before: String, old: String) -> Result(#(String, List(Change)), Nil) {
  let start = string.trim_end(before)
  let space = text.drop_start(before, string.length(start))
  Ok(#("Remove `" <> old <> "`", [Change(start, space <> old, "")]))
}

fn spaces(
  before: String,
  name: String,
  rest: Cursor,
) -> Result(#(String, List(Change)), Nil) {
  let equals = cursor.skip_space(rest)
  use <- bool.guard(cursor.peek(equals) != Ok("="), Error(Nil))
  let value = cursor.skip_space(cursor.advance(equals))
  let old = cursor.text_between(rest, value)
  use <- bool.guard(old == "=", Error(Nil))
  Ok(#("Remove the spaces around `=`", [Change(before <> name, old, "=")]))
}

/// Moves a key from an element to the `{#each}` directly around it.
fn key(
  before: String,
  name: String,
  value: Option(#(Value, String)),
) -> Result(#(String, List(Change)), Nil) {
  use #(code, text) <- result.try(case value {
    Some(#(Braces(code), text)) -> Ok(#(code, text))
    Some(#(Quoted(code), text)) if name != "key" ->
      expression(code)
      |> result.map(fn(_) { #(string.trim(code), text) })
    _ -> Error(Nil)
  })
  let parts = string.split(before, "{#each")
  use inside <- result.try(list.last(parts))
  use #(header, rest) <- result.try(
    cursor.take_expression(cursor.new(inside, 1, 1)),
  )
  // Only the start of the element can be between the header and the key.
  let is_direct =
    string.starts_with(string.trim_start(string.concat(rest.chars)), "<")
    && list.length(string.split(string.concat(rest.chars), "<")) == 2
  let has_key = string.ends_with(header, ")")
  use <- bool.guard(
    list.length(parts) == 1 || !is_direct || has_key,
    Error(Nil),
  )
  use #(space, _) <- result.try(string.split_once(inside, header))
  let header_end =
    string.drop_end(before, string.length(inside)) <> space <> header
  use #(_, changes) <- result.map(remove(before, name <> text))
  #(
    "Move the key to the {#each}",
    list.append(changes, [Change(header_end, "", " (" <> code <> ")")]),
  )
}
