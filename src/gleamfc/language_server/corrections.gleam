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
import gleam/order
import gleam/pair
import gleam/result
import gleam/string
import gleamfc/cursor.{type Cursor}
import gleamfc/diagnostic.{type Diagnostic}
import gleamfc/html_names
import gleamfc/language_server/actions.{type Edit, Edit}
import gleamfc/language_server/binding
import gleamfc/language_server/element_text.{
  type AttributeText, type ElementText, type Value, Braces, Quoted,
}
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
    && other.column >= error.column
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
  // The other warnings are about the rules of the style, and `.a, .b` or
  // `:hover` is correct there.
  use <- bool.guard(is_in_block(before), Error(Nil))
  let at = cursor.new(rest, error.line, error.column)
  use #(title, changes) <- result.try(case rest {
    "{/*" <> comment -> html_comment(before, comment)
    "{..." <> _ ->
      Ok(#("Change `...` to `..`", [Change(before <> "{", "...", "..")]))
    "{" <> _ -> result.or(condition(before, at), block(before, rest))
    "<" <> _ -> call(before, rest, error.message)
    _ -> attribute(before, at)
  })
  // A change with no effect corrects nothing.
  let changes = list.filter(changes, fn(change) { change.old != change.new })
  use first <- result.map(list.first(changes))
  let edits =
    list.map(changes, fn(change) { Edit(range_of(change), change.new) })
  // A block starts before the element, but the message is at its attribute.
  let start = positions.after(Position(0, 0), before)
  let name = element_text.take_name(at).0
  let end = positions.after(start, name)
  let first = range_of(first)
  let end = case positions.compare_positions(first.end, end) {
    order.Gt -> first.end
    _ -> end
  }
  Correction(title:, place: Range(start, end), edits:)
}

/// True if a `<script>` or a `<style>` is open at the end of a text.
fn is_in_block(before: String) -> Bool {
  use name <- list.any(["script", "style"])
  case list.reverse(string.split(before, "<" <> name)) {
    [inside, _, ..] -> !string.contains(inside, "</" <> name <> ">")
    _ -> False
  }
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
  use <- bool.lazy_guard(message == other_syntax.root_template, fn() {
    root_template(before, rest)
  })
  use <- bool.lazy_guard(message == other_syntax.style_scoped, fn() {
    use #(_, element, _) <- result.try(
      element_text.around(before <> "<", { text.drop_start(rest, 1) }),
    )
    use found <- result.try(find_attribute(element, ["scoped"]))
    remove(before <> found.before, found.name <> found.text)
  })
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
      let component = other_syntax.correct_component(tag)
      let names = [tag <> ".view", "." <> tag, ..result.values([component])]
      use new <- result.map(
        list.find(names, fn(new) {
          string.ends_with(message, "write <" <> new <> " />.")
          || string.ends_with(message, ": <" <> new <> " />.")
        }),
      )
      let end = case element_text.take(rest) {
        Ok(#(element, _)) if element.close != "" -> {
          let before = before <> element.open <> element.inside <> "</"
          [Change(before, tag, new)]
        }
        _ -> []
      }
      let title = change_title("<" <> tag <> ">", "<" <> new <> ">")
      #(title, [Change(before <> "<", tag, new), ..end])
    }
  }
}

/// Removes the tags of a `<template>` around the markup. Each tag usually has
/// its own line.
fn root_template(
  before: String,
  rest: String,
) -> Result(#(String, List(Change)), Nil) {
  use #(element, _) <- result.map(element_text.take(rest))
  let open = case element.inside {
    "\n" <> _ -> element.open <> "\n"
    _ -> element.open
  }
  let inside = before <> element.open <> element.inside
  #("Remove the <template>", [
    Change(before, open, ""),
    Change(inside, element.close, ""),
  ])
}

/// A wrong name of an argument. The message is about the start of the call.
fn argument(
  before: String,
  after: String,
  message: String,
) -> Result(#(String, List(Change)), Nil) {
  let label = other_syntax.argument_name(message)
  use name <- result.try(
    result.map(label, pair.first)
    |> result.lazy_or(fn() { other_syntax.wrong_argument(message) }),
  )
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
  case label {
    Ok(#(_, new)) ->
      Ok(#(change_title(name, new), [Change(before <> inside, name, new)]))
    Error(Nil) -> attribute(before <> inside, cursor.new(rest, 1, 1))
  }
}

// ATTRIBUTES ------------------------------------------------------------------

fn attribute(
  before: String,
  at: Cursor,
) -> Result(#(String, List(Change)), Nil) {
  let #(name, rest) = element_text.take_name(at)
  use <- bool.guard(name == "", Error(Nil))
  use <- result.lazy_or(vue_block(before, name, string.concat(at.chars)))
  let value =
    element_text.take_value(rest)
    |> option.map(fn(found) { #(found.0, found.1) })
  let is_key = list.contains(["key", ":key", "v-bind:key"], name)
  let is_boolean = list.contains(html_names.boolean_attributes, name)
  let is_binding =
    string.starts_with(name, "bind:") || string.starts_with(name, "v-model")
  use <- bool.lazy_guard(is_binding, fn() {
    let rest = string.concat(at.chars)
    use #(start, element, after) <- result.try(element_text.around(before, rest))
    use found <- result.try(find_attribute(element, [name]))
    use #(title, new) <- result.try(binding.change(start, element, after, found))
    let changes = [Change(before, name <> found.text, new)]
    // A text area cannot have a value and a content.
    case element.tag, string.trim(element.inside) {
      "textarea", "" -> {
        let space = Change(start <> element.open, element.inside, "")
        Ok(#(title, list.append(changes, [space])))
      }
      "textarea", _ -> Error(Nil)
      _, _ -> Ok(#(title, changes))
    }
  })
  case name, value {
    _, _ if is_key -> {
      use <- result.lazy_or(key(before, name, value))
      key_block(before, name, string.concat(at.chars))
    }
    "v-show", Some(#(Quoted(code), text)) -> {
      use code <- result.map(gleam_code(code))
      let is_path = fn(code) { list.all(string.split(code, "."), text.is_name) }
      let hidden = case code {
        "!" <> shown ->
          case is_path(shown) {
            True -> shown
            False -> "!{ " <> code <> " }"
          }
        _ ->
          case string.contains(code, " ") {
            True -> "!{ " <> code <> " }"
            False -> "!" <> code
          }
      }
      let new = "hidden={" <> hidden <> "}"
      #("Change `v-show` to `hidden`", [Change(before, name <> text, new)])
    }
    "class:" <> class, None -> {
      use <- bool.guard(!text.is_label(class), Error(Nil))
      let new = name <> "={" <> class <> "}"
      Ok(#(change_title(name, new), [Change(before, name, new)]))
    }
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

/// The value of a directive is JavaScript. Only code that can also be Gleam has
/// a correction.
fn expression(code: String) -> Result(String, Nil) {
  use code <- result.map(gleam_code(code))
  "{" <> code <> "}"
}

/// Writes the operators and the strings of JavaScript in the form of Gleam.
fn gleam_code(code: String) -> Result(String, Nil) {
  let code =
    string.trim(code)
    |> string.replace("!==", "!=")
    |> string.replace("===", "==")
  let parts = string.split(code, "'")
  let is_string = fn(index) { index % 2 == 1 }
  let has_strings =
    is_string(list.length(parts))
    && list.index_map(parts, fn(part, index) { #(part, is_string(index)) })
    |> list.all(fn(part) {
      !part.1 || !list.any(["\"", "\\", "\n"], string.contains(part.0, _))
    })
  use <- bool.guard(!has_strings, Error(Nil))
  let outside =
    list.index_map(parts, fn(part, index) {
      case is_string(index) {
        True -> ""
        False -> part
      }
    })
    |> string.concat
  let comparisons = ["==", "!=", "<=", ">="]
  let without_comparisons =
    list.fold(comparisons, outside, fn(code, sign) {
      string.replace(code, sign, "")
    })
  let is_other =
    list.any(["{", "?", "`", ";", "["], string.contains(outside, _))
    || string.contains(without_comparisons, "=")
  use <- bool.guard(is_other || code == "", Error(Nil))
  Ok(string.join(parts, "\""))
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
      gleam_code(code)
      |> result.map(fn(code) { #(code, text) })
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

/// A key with no list makes the element new when the value changes.
fn key_block(
  before: String,
  name: String,
  rest: String,
) -> Result(#(String, List(Change)), Nil) {
  let is_in_list =
    list.any(
      ["{#each", "{each", "{#for", "{for", "v-for", ".map("],
      string.contains(before, _),
    )
    || string.contains(rest, "v-for")
  use <- bool.guard(is_in_list, Error(Nil))
  use #(before, element, _) <- result.try(element_text.around(before, rest))
  use found <- result.try(find_attribute(element, [name]))
  use code <- result.try(case found.value {
    Some(Braces(code)) -> Ok(code)
    _ -> code_of(found)
  })
  let open = "{#key " <> code <> "}"
  use changes <- result.map(block_around(
    before,
    element,
    [name],
    open,
    "{/key}",
  ))
  #("Change the key to a {#key} block", changes)
}

// BLOCKS OF VUE ---------------------------------------------------------------

/// Writes a block around an element that has a directive of Vue.
fn vue_block(
  before: String,
  name: String,
  rest: String,
) -> Result(#(String, List(Change)), Nil) {
  let is_slot =
    string.starts_with(name, "#") || string.starts_with(name, "v-slot:")
  use <- bool.guard(name != "v-if" && name != "v-for" && !is_slot, Error(Nil))
  use #(before, element, after) <- result.try(element_text.around(before, rest))
  case name {
    "v-if" -> {
      // Vue 2 and Vue 3 do not agree which one of the two is outside.
      let has_loop = has_attribute(element, ["v-for"])
      use <- bool.guard(has_loop, Error(Nil))
      use changes <- result.map(if_chain(before, element, after, name))
      #("Change `v-if` to `{#if}`", changes)
    }
    "v-for" -> {
      let has_condition =
        has_attribute(element, ["v-if", "v-else-if", "v-else"])
      use <- bool.guard(has_condition, Error(Nil))
      use changes <- result.map(loop(before, element))
      #("Change `v-for` to `{#each}`", changes)
    }
    _ -> {
      let slot = string.replace(name, "v-slot:", "") |> string.replace("#", "")
      let is_correct =
        element.tag == "template" && text.is_label(slot) && slot != "default"
      use <- bool.guard(!is_correct, Error(Nil))
      use found <- result.try(find_attribute(element, [name]))
      // The value has names that the component gives to the slot.
      use <- bool.guard(found.value != None, Error(Nil))
      let open = "{#slot " <> slot <> "}"
      use changes <- result.map(block_around(
        before,
        element,
        [name],
        open,
        "{/slot}",
      ))
      #("Change `" <> name <> "` to `" <> open <> "`", changes)
    }
  }
}

/// The changes for an element with a condition and for its other branches.
fn if_chain(
  before: String,
  element: ElementText,
  after: String,
  name: String,
) -> Result(List(Change), Nil) {
  use open <- result.try(case name {
    "v-else" -> Ok("{:else}")
    _ -> {
      use found <- result.try(find_attribute(element, [name]))
      use code <- result.map(code_of(found))
      case name {
        "v-if" -> "{#if " <> code <> "}"
        _ -> "{:else if " <> code <> "}"
      }
    }
  })
  let #(space, rest) = space_between(after)
  let next = case name, element_text.take(rest) {
    "v-else", _ | _, Error(Nil) -> None
    _, Ok(#(next, after)) ->
      list.find(["v-else-if", "v-else"], fn(name) {
        has_attribute(next, [name])
      })
      |> option.from_result
      |> option.map(fn(name) { #(name, next, after) })
  }
  let end = case next {
    None -> "{/if}"
    Some(_) -> ""
  }
  use changes <- result.try(block_around(before, element, [name], open, end))
  case next {
    None -> Ok(changes)
    Some(#(name, next, after)) -> {
      let before = before <> element_text.text(element) <> space
      use others <- result.map(if_chain(before, next, after, name))
      list.append(changes, others)
    }
  }
}

/// The white space and the comments at the start of a text.
fn space_between(text: String) -> #(String, String) {
  let rest = string.trim_start(text)
  let space = string.drop_end(text, string.length(rest))
  case string.starts_with(rest, "<!--"), string.split_once(rest, "-->") {
    True, Ok(#(comment, rest)) -> {
      let #(more, rest) = space_between(rest)
      #(space <> comment <> "-->" <> more, rest)
    }
    _, _ -> #(space, rest)
  }
}

fn loop(before: String, element: ElementText) -> Result(List(Change), Nil) {
  use found <- result.try(find_attribute(element, ["v-for"]))
  use code <- result.try(case found.value {
    Some(Quoted(code)) -> Ok(string.trim(code))
    _ -> Error(Nil)
  })
  use #(item, items) <- result.try(
    result.lazy_or(string.split_once(code, " in "), fn() {
      string.split_once(code, " of ")
    }),
  )
  use items <- result.try(gleam_code(items))
  let item = string.trim(item)
  let names = case string.starts_with(item, "("), string.ends_with(item, ")") {
    True, True -> text.drop_start(item, 1) |> string.drop_end(1)
    _, _ -> item
  }
  let names = string.split(names, ",") |> list.map(string.trim)
  // In Vue, the items can also be a number or the fields of an object.
  let is_number = result.is_ok(int.parse(items))
  let is_list = !is_number && list.length(names) <= 2
  let are_names =
    list.all(names, fn(name) {
      cursor.take_while(cursor.new(name, 1, 1), fn(char) {
        is_name_char(char) || string.contains("0123456789", char)
      }).0
      == name
      && name != ""
    })
  use <- bool.guard(!is_list || !are_names, Error(Nil))
  let open = "{#each " <> items <> " as " <> string.join(names, ", ")
  // The key of a normal element has its own message and correction.
  let keys = [":key", "v-bind:key"]
  use #(key, used) <- result.try(
    case element.tag, find_attribute(element, keys) {
      "template", Ok(key) -> {
        use code <- result.map(code_of(key))
        #(" (" <> code <> ")", ["v-for", ..keys])
      }
      _, _ -> Ok(#("", ["v-for"]))
    },
  )
  block_around(before, element, used, open <> key <> "}", "{/each}")
}

/// Writes `open` before an element and `end` after it, and removes the
/// attributes `used`. A block needs no `<template>`, so it replaces that tag.
fn block_around(
  before: String,
  element: ElementText,
  used: List(String),
  open: String,
  end: String,
) -> Result(List(Change), Nil) {
  let attributes = element_text.attributes(element)
  let #(used, others) =
    list.partition(attributes, fn(found) { list.contains(used, found.name) })
  case element.tag, others {
    "template", [] -> {
      let inside = before <> element.open <> element.inside
      Ok([
        Change(before, element.open, open),
        Change(inside, element.close, end),
      ])
    }
    "template", _ -> Error(Nil)
    _, _ -> {
      let after = before <> element_text.text(element)
      let removed =
        list.map(used, fn(found) {
          remove(before <> found.before, found.name <> found.text)
        })
        |> result.values
        |> list.flat_map(pair.second)
      let changes = [Change(before, "", open), ..removed]
      case end {
        "" -> Ok(changes)
        _ -> Ok(list.append(changes, [Change(after, "", end)]))
      }
    }
  }
}

fn code_of(found: AttributeText) -> Result(String, Nil) {
  case found.value {
    Some(Quoted(code)) -> gleam_code(code)
    _ -> Error(Nil)
  }
}

fn find_attribute(
  element: ElementText,
  names: List(String),
) -> Result(AttributeText, Nil) {
  element_text.attributes(element)
  |> list.find(fn(found) { list.contains(names, found.name) })
}

fn has_attribute(element: ElementText, names: List(String)) -> Bool {
  find_attribute(element, names) != Error(Nil)
}
