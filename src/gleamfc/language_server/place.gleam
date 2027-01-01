//// Finds where the cursor is in the markup of a component file.
////
//// While a person types, the text is not complete, so the parser of the
//// compiler gives only an error. The functions here read the text only to the
//// cursor. They do not look for errors.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string
import gleamfc/cursor.{type Cursor}
import gleamfc/language_server/positions
import gleamfc/template
import gleamfc/text

pub type Place {
  /// Gleam code. `gleam lsp` knows more about it.
  Code
  /// The name of an opening tag.
  Tag(prefix: String, open: List(Open))
  ClosingTag(prefix: String, open: List(Open))
  /// The name of an attribute. `used` has the attributes before it. For the
  /// script and the style of the file, the tag has a `<` before its name.
  Attribute(tag: String, prefix: String, used: List(String))
  /// A class name in `class="..."`.
  Class(prefix: String)
  /// Gleam code in the markup, from its `{` to the cursor. Only `at_exact_end`
  /// has it. `block` is the block that starts with this code, for example `if`
  /// or `@let`. `closing` is the text that closes all other open items.
  /// `needed` has the parts of the text that can give names to this code.
  OpenCode(
    code: String,
    block: String,
    closing: String,
    in_class: Bool,
    needed: List(Part),
  )
  /// The name after `{#`, `{:`, `{/`, or `{@`. The prefix has these signs.
  Block(prefix: String, open: List(Open))
  /// The same in a tag, where only `{#if}` is permitted. `in_if` is True after
  /// an `{#if}` of the tag that has no `{/if}` yet.
  TagBlock(prefix: String, tag: String, in_if: Bool)
  /// The name in `{#slot name}`. `call` is the tag of the component call.
  Slot(prefix: String, call: String)
  /// Text and other places with no list of names.
  Other
}

/// A tag or a block that is open at the cursor.
pub type Open {
  OpenTag(name: String)
  OpenBlock(name: String)
}

/// A part of the text before the cursor. `chars` has as many characters and
/// lines as the part in the file, but an error in it can be gone. The `scope`
/// tells when the code at the cursor no longer needs the part: 0 is never, 1 is
/// the top of the file, and each open item has one for its start and one for
/// its content.
pub type Part {
  Part(scope: Int, line: Int, column: Int, chars: List(String))
}

/// The place at the end of a text. The first item of `open` is the innermost
/// one.
pub fn at_end(text: String) -> Place {
  case at_exact_end(text) {
    OpenCode(..) -> Code
    place -> place
  }
}

/// The same as `at_end`, but code in the markup has more data.
pub fn at_exact_end(text: String) -> Place {
  content(cursor.new(text, 1, 1), [], [])
}

/// Reads text, tags, and blocks. `needed` has the parts that the code after the
/// cursor can need, the last one first.
fn content(cur: Cursor, open: List(Open), needed: List(Part)) -> Place {
  let #(_, cur) = cursor.take_while(cur, fn(c) { c != "<" && c != "{" })
  use <- bool.guard(cursor.is_end(cur), Other)
  let is_comment = cursor.starts_with(cur, "<!--")
  use <- bool.lazy_guard(is_comment, fn() {
    case cursor.take_until(cur, "-->") {
      Ok(#(_, rest)) -> content(cursor.skip(rest, "-->"), open, needed)
      Error(Nil) -> Other
    }
  })
  use <- bool.lazy_guard(cursor.starts_with(cur, "</"), fn() {
    let #(name, rest) = cursor.take_while(cursor.skip(cur, "</"), is_tag_char)
    case cursor.is_end(rest) {
      True -> ClosingTag(name, open)
      False -> {
        let open = close(open, OpenTag(name))
        content(rest, open, still_needed(needed, open))
      }
    }
  })
  case cursor.peek(cur) {
    Ok("<") -> tag(cur, open, needed)
    _ -> braces(cur, open, needed)
  }
}

/// The open items after the end of one of them. Items in it that have no end
/// are closed too.
fn close(open: List(Open), item: Open) -> List(Open) {
  case list.contains(open, item) {
    True -> list.drop_while(open, fn(other) { other != item }) |> list.drop(1)
    False -> open
  }
}

fn is_tag_char(char: String) -> Bool {
  !cursor.is_space(char) && !string.contains("<>/={}\"'", char)
}

// TAGS ------------------------------------------------------------------------

fn tag(cur: Cursor, open: List(Open), needed: List(Part)) -> Place {
  let is_block = open == [] && template.is_block_start(cur)
  let #(name, rest) = cursor.take_while(cursor.advance(cur), is_tag_char)
  use <- bool.guard(cursor.is_end(rest), Tag(name, open))
  use <- bool.lazy_guard(name == "", fn() { content(rest, open, needed) })
  let block_name = case is_block {
    True -> "<" <> name
    False -> name
  }
  case attributes(rest, block_name, [], []) {
    Error(place) -> {
      let is_empty = is_void(name) || string.contains(name, ".")
      let end = case is_empty {
        True -> " />"
        False -> "></" <> name <> ">"
      }
      place |> closed_by(end) |> in_item(cur, open, needed)
    }
    Ok(#(is_closed, rest)) -> {
      let is_script = is_block && name == "script"
      let is_closed = is_closed || is_void(name)
      case name {
        _ if is_closed && is_script ->
          content(rest, open, [part(cur, between(cur, rest), 0), ..needed])
        _ if is_closed -> content(rest, open, needed)
        "script" | "style" -> {
          let stop = "</" <> name <> ">"
          case cursor.take_until(rest, stop), is_script {
            Error(Nil), True -> Code
            Error(Nil), False -> Other
            Ok(#(_, rest)), _ -> {
              let rest = cursor.skip(rest, stop)
              let needed = case is_script {
                True -> [part(cur, between(cur, rest), 0), ..needed]
                False -> needed
              }
              content(rest, open, needed)
            }
          }
        }
        _ -> {
          let open = [OpenTag(name), ..open]
          let start = tag_start(between(cur, rest), name)
          let scope = content_scope(open) - 1
          content(rest, open, [part(cur, start, scope), ..needed])
        }
      }
    }
  }
}

fn is_void(name: String) -> Bool {
  !string.contains(name, ".") && list.contains(template.void_elements, name)
}

/// Adds the end of the item around the code.
fn closed_by(place: Place, end: String) -> Place {
  case place {
    OpenCode(..) -> OpenCode(..place, closing: place.closing <> end)
    _ -> place
  }
}

/// Adds what is around the tag or the braces that start at `start`.
fn in_item(
  place: Place,
  start: Cursor,
  open: List(Open),
  needed: List(Part),
) -> Place {
  case closed_by(place, closing(open)) {
    OpenCode(..) as place -> {
      let needed = [part(start, start.chars, content_scope(open)), ..needed]
      OpenCode(..place, needed: list.reverse(needed))
    }
    place -> place
  }
}

fn closing(open: List(Open)) -> String {
  use text, item <- list.fold(open, "")
  case item {
    OpenTag(name) -> text <> "</" <> name <> ">"
    OpenBlock(name) -> text <> "{/" <> name <> "}"
  }
}

/// Reads to the end of a tag. The result is an error with the place if the
/// text ends in the tag. `ifs` has the attributes before each open `{#if}`,
/// because two branches can have the same attribute.
fn attributes(
  cur: Cursor,
  tag: String,
  used: List(String),
  ifs: List(List(String)),
) -> Result(#(Bool, Cursor), Place) {
  let cur = cursor.skip_space(cur)
  let next = fn(cur) { attributes(cursor.advance(cur), tag, used, ifs) }
  case cursor.peek(cur) {
    Error(Nil) -> Error(Attribute(tag, "", used))
    Ok(">") -> Ok(#(False, cursor.advance(cur)))
    Ok("/") ->
      case cursor.starts_with(cur, "/>") {
        True -> Ok(#(True, cursor.skip(cur, "/>")))
        False -> next(cur)
      }
    Ok("{") -> {
      let #(sign, name, after) = block_name(cur)
      use <- bool.guard(
        sign != "" && cursor.is_end(after),
        Error(TagBlock("{" <> sign <> name, tag, ifs != [])),
      )
      let ends = string.repeat("{/if}", list.length(ifs))
      use rest <- result.try(
        block_expression(cur, sign, name)
        |> result.map_error(closed_by(_, ends)),
      )
      case sign, ifs {
        "#", _ -> attributes(rest, tag, used, [used, ..ifs])
        ":", [used, ..] -> attributes(rest, tag, used, ifs)
        "/", [_, ..ifs] -> attributes(rest, tag, used, ifs)
        _, _ -> attributes(rest, tag, used, ifs)
      }
    }
    Ok(_) -> {
      let #(name, rest) = cursor.take_while(cur, is_attribute_char)
      use <- bool.lazy_guard(name == "", fn() { next(cur) })
      let used = [name, ..used]
      case cursor.peek(rest) {
        Error(Nil) -> Error(Attribute(tag, name, list.drop(used, 1)))
        Ok("=") -> {
          let ends = string.repeat("{/if}", list.length(ifs))
          use rest <- result.try(
            value(cursor.advance(rest), tag, name)
            |> result.map_error(closed_by(_, ends)),
          )
          attributes(rest, tag, used, ifs)
        }
        Ok(_) -> attributes(rest, tag, used, ifs)
      }
    }
  }
}

/// The sign and the name after the `{` of a block, for example `#` and `if`.
/// The sign is empty for an expression, also for `{#(1, 2)}` and `{// text`.
fn block_name(cur: Cursor) -> #(String, String, Cursor) {
  let rest = cursor.advance(cur)
  let is_code = cursor.starts_with(rest, "#(") || cursor.starts_with(rest, "//")
  case cursor.peek(rest) {
    Ok("#" as sign) | Ok(":" as sign) | Ok("/" as sign) if !is_code -> {
      let #(name, after) = cursor.take_while(cursor.advance(rest), is_tag_char)
      #(sign, name, after)
    }
    _ -> #("", "", rest)
  }
}

fn is_attribute_char(char: String) -> Bool {
  !cursor.is_space(char) && !string.contains("<>/={}\"'", char)
}

fn expression(cur: Cursor) -> Result(Cursor, Place) {
  block_expression(cur, "", "")
}

/// Reads the code of a block or an expression to its `}`.
fn block_expression(
  cur: Cursor,
  sign: String,
  name: String,
) -> Result(Cursor, Place) {
  let start = cursor.advance(cur)
  use _ <- result.try_recover(
    cursor.take_expression(start) |> result.map(fn(taken) { taken.1 }),
  )
  let code = cursor.skip(start, sign <> name)
  let code = case name == "else" && cursor.starts_with(code, " if") {
    True -> cursor.skip(code, " if")
    False -> code
  }
  let block = case sign {
    "@" -> "@" <> name
    "#" -> name
    _ -> ""
  }
  Error(
    OpenCode(
      string.concat(code.chars),
      block:,
      closing: "",
      in_class: False,
      needed: [],
    ),
  )
}

/// An expression in the value of an attribute.
fn code_value(cur: Cursor, name: String) -> Result(Cursor, Place) {
  use place <- result.map_error(expression(cur))
  case place {
    OpenCode(..) -> OpenCode(..place, in_class: name == "class")
    _ -> place
  }
}

fn value(cur: Cursor, tag: String, name: String) -> Result(Cursor, Place) {
  case cursor.peek(cur) {
    Ok("{") -> code_value(cur, name)
    Ok("\"" as quote) | Ok("'" as quote) if tag == "<script" ->
      case cursor.take_until(cursor.advance(cur), quote) {
        Ok(#(_, rest)) -> Ok(cursor.advance(rest))
        Error(Nil) if name == "args" -> Error(Code)
        Error(Nil) -> Error(Other)
      }
    Ok("\"" as quote) | Ok("'" as quote) ->
      quoted(cursor.advance(cur), quote, name, "")
    Ok(_) -> {
      let #(_, rest) = cursor.take_while(cur, is_attribute_char)
      case cursor.is_end(rest) {
        True -> Error(Other)
        False -> Ok(rest)
      }
    }
    Error(Nil) -> Error(Other)
  }
}

/// Reads a value in quotes. `word` is the text after the last white space.
fn quoted(
  cur: Cursor,
  quote: String,
  name: String,
  word: String,
) -> Result(Cursor, Place) {
  case cursor.peek(cur) {
    Error(Nil) if name == "class" -> Error(Class(word))
    Error(Nil) -> Error(Other)
    Ok("{") -> {
      use rest <- result.try(
        code_value(cur, name) |> result.map_error(closed_by(_, quote)),
      )
      quoted(rest, quote, name, "")
    }
    Ok(char) if char == quote -> Ok(cursor.advance(cur))
    Ok(char) -> {
      let word = case cursor.is_space(char) {
        True -> ""
        False -> word <> char
      }
      quoted(cursor.advance(cur), quote, name, word)
    }
  }
}

// BLOCKS ----------------------------------------------------------------------

fn braces(cur: Cursor, open: List(Open), needed: List(Part)) -> Place {
  let rest = cursor.advance(cur)
  case cursor.peek(rest) {
    Ok("#" as sign) | Ok(":" as sign) | Ok("/" as sign) | Ok("@" as sign) -> {
      let #(name, after) = cursor.take_while(cursor.advance(rest), is_tag_char)
      // `{// a comment` is Gleam code, and it has no name here.
      use <- bool.guard(cursor.is_end(after), Block("{" <> sign <> name, open))
      case cursor.take_expression(rest) {
        Error(Nil) if sign == "#" && name == "slot" -> slot(after, open)
        Error(Nil) ->
          case block_expression(cur, sign, name) {
            Error(place) -> in_item(place, cur, open, needed)
            Ok(_) -> Code
          }
        Ok(#(_, rest)) -> after_block(cur, rest, sign, name, open, needed)
      }
    }
    _ ->
      case expression(cur) {
        Ok(rest) -> content(rest, open, needed)
        Error(place) -> in_item(place, cur, open, needed)
      }
  }
}

/// Goes on after the braces of a block. Code after a small view can call it, so
/// its start and its end stay, but its markup does not.
fn after_block(
  start: Cursor,
  rest: Cursor,
  sign: String,
  name: String,
  open: List(Open),
  needed: List(Part),
) -> Place {
  let chars = between(start, rest)
  case sign {
    "#" -> {
      let open = [OpenBlock(name), ..open]
      let scope = case name {
        "view" -> 0
        _ -> content_scope(open) - 1
      }
      let needed = [part(start, block_start(chars, name), scope), ..needed]
      content(rest, open, needed)
    }
    "/" if name != "" -> {
      let open = close(open, OpenBlock(name))
      let needed = still_needed(needed, open)
      case name {
        "view" -> content(rest, open, [part(start, chars, 0), ..needed])
        _ -> content(rest, open, needed)
      }
    }
    // The names of one branch do not go to the next one.
    ":" -> {
      let scope = content_scope(open)
      let needed = list.filter(needed, fn(part) { part.scope < scope })
      let branch = part(start, block_start(chars, name), scope)
      content(rest, open, [branch, ..needed])
    }
    _ if name == "let" ->
      content(rest, open, [part(start, chars, content_scope(open)), ..needed])
    _ -> content(rest, open, needed)
  }
}

fn slot(cur: Cursor, open: List(Open)) -> Place {
  let #(name, rest) = cursor.take_while(cursor.skip_space(cur), is_tag_char)
  let call = case open {
    [OpenTag(tag), ..] -> tag
    _ -> ""
  }
  case cursor.is_end(rest) && call != "" {
    True -> Slot(name, call)
    False -> Code
  }
}

// NEEDED PARTS ----------------------------------------------------------------

/// The parts that stay after the end of an item.
fn still_needed(needed: List(Part), open: List(Open)) -> List(Part) {
  let content = content_scope(open)
  list.filter(needed, fn(part) { part.scope <= content })
}

/// The scope of the content of the innermost open item.
fn content_scope(open: List(Open)) -> Int {
  2 * list.length(open) + 1
}

fn part(start: Cursor, chars: List(String), scope: Int) -> Part {
  Part(scope:, line: start.line, column: start.column, chars:)
}

/// The characters between two cursors of the same text.
fn between(start: Cursor, end: Cursor) -> List(String) {
  between_loop(start, end, [])
}

fn between_loop(cur: Cursor, end: Cursor, found: List(String)) -> List(String) {
  let is_before =
    cur.line < end.line || cur.line == end.line && cur.column < end.column
  case cursor.peek(cur) {
    Ok(char) if is_before ->
      between_loop(cursor.advance(cur), end, [char, ..found])
    _ -> list.reverse(found)
  }
}

/// White space with the size of a character, so that no position changes.
pub fn blank(char: String) -> String {
  case char {
    "\n" -> char
    _ -> string.repeat(" ", positions.utf16_length(char))
  }
}

/// An opening tag. Only the arguments of a component can give names and types
/// to its content, so an HTML element has no attributes here.
fn tag_start(chars: List(String), name: String) -> List(String) {
  use <- bool.guard(string.contains(name, "."), chars)
  let #(start, rest) = list.split(chars, string.length(name) + 1)
  let attributes = list.take(rest, list.length(rest) - 1)
  list.flatten([start, list.map(attributes, blank), [">"]])
}

/// The start of a block or of a branch. A condition with no pattern gives no
/// names, so `True` takes its place. Then, an error in it stops nothing.
fn block_start(chars: List(String), name: String) -> List(String) {
  let #(start, code) = case name {
    "if" -> list.split(chars, string.length("{#if"))
    "else" -> list.split(chars, string.length("{:else if"))
    _ -> #(chars, [])
  }
  let #(space, condition) = list.split_while(code, cursor.is_space)
  let #(first, rest) = list.split(condition, 4)
  let words =
    list.map(condition, fn(char) {
      case cursor.is_space(char) {
        True -> " "
        False -> char
      }
    })
    |> string.concat
    |> string.split(" ")
  let has_space = list.length(first) == 4 && rest != []
  use <- bool.guard(!has_space || list.contains(words, "is"), chars)
  let rest = list.take(rest, list.length(rest) - 1)
  list.flatten([
    start,
    space,
    ["T", "r", "u", "e"],
    list.map(rest, blank),
    ["}"],
  ])
}

// AFTER THE CURSOR ------------------------------------------------------------

/// The part of a name after the cursor.
pub fn rest_of_name(text: String) -> String {
  cursor.take_while(cursor.new(text, 1, 1), is_tag_char).0
}

/// The part of a Gleam name after the cursor.
pub fn rest_of_code_name(after: String) -> String {
  cursor.take_while(cursor.new(after, 1, 1), fn(char) {
    text.is_name_char(string.lowercase(char))
  }).0
}

/// The name before the dot if the cursor is in the name after it, for example
/// `issue` in `issue.st`.
pub fn name_before_dot(before: String) -> Result(String, Nil) {
  let line = string.split(before, "\n") |> list.last |> result.unwrap("")
  let chars = list.reverse(text.graphemes(line))
  let is_name = fn(char) { text.is_name_char(string.lowercase(char)) }
  case list.drop_while(chars, is_name) {
    [".", ..rest] ->
      case list.split_while(rest, is_name) {
        #([], _) | #(_, [".", ..]) -> Error(Nil)
        #(name, _) -> Ok(string.concat(list.reverse(name)))
      }
    _ -> Error(Nil)
  }
}

/// The names of the attributes from the cursor to the end of the tag.
pub fn names_after(text: String) -> List(String) {
  names_loop(cursor.new(text, 1, 1), [])
}

fn names_loop(cur: Cursor, found: List(String)) -> List(String) {
  let cur = cursor.skip_space(cur)
  let #(name, rest) = cursor.take_while(cur, is_attribute_char)
  case cursor.peek(rest) {
    Ok("=") if name != "" ->
      case value(cursor.advance(rest), "", name) {
        Ok(rest) -> names_loop(rest, [name, ..found])
        Error(_) -> [name, ..found]
      }
    _ if name != "" -> names_loop(rest, [name, ..found])
    _ -> found
  }
}
