//// The block splitter. It reads a `.gleamfc` file and finds the
//// `<script>`, `<template>`, and `<style>` blocks. It does not read the
//// content of the blocks.

import gfc/cursor.{type Cursor}
import gfc/diagnostic.{type Diagnostic}
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// A component file, split into its blocks.
pub type Component {
  Component(
    script: Option(Block),
    template: Option(Block),
    style: Option(Block),
  )
}

/// The content of one block. `line` and `column` give the position of the
/// first grapheme of the content in the component file.
pub type Block {
  Block(
    content: String,
    attributes: List(#(String, String)),
    line: Int,
    column: Int,
  )
}

pub fn parse(source: String) -> Result(Component, Diagnostic) {
  let source = string.replace(source, "\r\n", "\n")
  top_level(cursor.new(source, 1, 1), Component(None, None, None))
}

fn top_level(cur: Cursor, found: Component) -> Result(Component, Diagnostic) {
  let cur = cursor.skip_space(cur)
  use <- guard_end(cur, found)
  case cursor.starts_with(cur, "<!--") {
    True -> skip_comment(cur) |> result.try(top_level(_, found))
    False -> {
      let #(name, after_name) = tag_name(cur)
      case name {
        "script" | "template" | "style" -> {
          use #(block, rest) <- result.try(block(name, cur, after_name))
          use found <- result.try(store(found, name, block, cur))
          top_level(rest, found)
        }
        _ ->
          Error(cursor.error(
            cur,
            "Expected a <script>, <template>, or <style> block here.",
          ))
      }
    }
  }
}

fn guard_end(
  cur: Cursor,
  found: Component,
  next: fn() -> Result(Component, Diagnostic),
) -> Result(Component, Diagnostic) {
  case cursor.is_end(cur) {
    True -> Ok(found)
    False -> next()
  }
}

fn skip_comment(cur: Cursor) -> Result(Cursor, Diagnostic) {
  case cursor.take_until(cur, "-->") {
    Ok(#(_, rest)) -> Ok(cursor.skip(rest, "-->"))
    Error(Nil) -> Error(cursor.error(cur, "This comment has no closing -->."))
  }
}

/// Reads `<name` and returns the name in lowercase. If the text is not an
/// opening tag, the name is empty.
fn tag_name(cur: Cursor) -> #(String, Cursor) {
  case cursor.starts_with(cur, "<") {
    False -> #("", cur)
    True -> {
      let #(name, rest) = cursor.take_while(cursor.advance(cur), is_name_char)
      #(string.lowercase(name), rest)
    }
  }
}

fn is_name_char(char: String) -> Bool {
  case char {
    "-" | "_" | ":" -> True
    _ -> string.lowercase(char) != string.uppercase(char) || is_digit(char)
  }
}

fn is_digit(char: String) -> Bool {
  string.contains("0123456789", char) && char != ""
}

fn block(
  name: String,
  start: Cursor,
  after_name: Cursor,
) -> Result(#(Block, Cursor), Diagnostic) {
  use #(attributes, body) <- result.try(attributes(after_name, []))
  let close = "</" <> name <> ">"
  let content = case name {
    "template" -> template_content(body, 0, [])
    _ -> cursor.take_until(body, close)
  }
  case content {
    Ok(#(text, rest)) -> {
      let block = Block(text, attributes, body.line, body.column)
      Ok(#(block, cursor.skip(rest, close)))
    }
    Error(Nil) ->
      Error(cursor.error(start, "This <" <> name <> "> block has no " <> close))
  }
}

fn attributes(
  cur: Cursor,
  found: List(#(String, String)),
) -> Result(#(List(#(String, String)), Cursor), Diagnostic) {
  let cur = cursor.skip_space(cur)
  case cursor.peek(cur) {
    Ok(">") -> Ok(#(list.reverse(found), cursor.advance(cur)))
    Error(Nil) -> Error(cursor.error(cur, "This tag has no closing >."))
    Ok(_) -> {
      let #(name, rest) = cursor.take_while(cur, is_name_char)
      use <- bool.lazy_guard(name == "", fn() {
        Error(cursor.error(cur, "Expected an attribute name here."))
      })
      case cursor.peek(rest) {
        Ok("=") -> {
          use #(value, rest) <- result.try(quoted(cursor.advance(rest)))
          attributes(rest, [#(name, value), ..found])
        }
        _ -> attributes(rest, [#(name, ""), ..found])
      }
    }
  }
}

fn quoted(cur: Cursor) -> Result(#(String, Cursor), Diagnostic) {
  case cursor.peek(cur) {
    Ok("\"" as quote) | Ok("'" as quote) -> {
      let body = cursor.advance(cur)
      case cursor.take_until(body, quote) {
        Ok(#(value, rest)) -> Ok(#(value, cursor.advance(rest)))
        Error(Nil) ->
          Error(cursor.error(cur, "This value has no closing quote."))
      }
    }
    _ -> Error(cursor.error(cur, "Put the attribute value in quotes."))
  }
}

/// Reads template content up to the `</template>` that closes the block.
/// Nested `<template>` elements are counted.
fn template_content(
  cur: Cursor,
  depth: Int,
  taken: List(String),
) -> Result(#(String, Cursor), Nil) {
  let closes = cursor.starts_with(cur, "</template>")
  let opens =
    cursor.starts_with(cur, "<template>")
    || cursor.starts_with(cur, "<template ")
    || cursor.starts_with(cur, "<template\n")
  case cur.chars {
    [] -> Error(Nil)
    _ if closes && depth == 0 -> Ok(#(string.concat(list.reverse(taken)), cur))
    [char, ..] -> {
      let depth = case closes, opens {
        True, _ -> depth - 1
        _, True -> depth + 1
        _, _ -> depth
      }
      template_content(cursor.advance(cur), depth, [char, ..taken])
    }
  }
}

fn store(
  found: Component,
  name: String,
  block: Block,
  at: Cursor,
) -> Result(Component, Diagnostic) {
  let duplicate =
    Error(cursor.error(
      at,
      "This file has more than one <" <> name <> "> block.",
    ))
  case name, found {
    "script", Component(script: Some(_), ..) -> duplicate
    "template", Component(template: Some(_), ..) -> duplicate
    "style", Component(style: Some(_), ..) -> duplicate
    "script", _ -> Ok(Component(..found, script: Some(block)))
    "template", _ -> Ok(Component(..found, template: Some(block)))
    _, _ -> Ok(Component(..found, style: Some(block)))
  }
}
