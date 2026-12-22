//// The file parser. A `.gleamfc` file is like an HTML file: top-level
//// `<script>` and `<style>` elements are blocks, and all other top-level
//// content is the markup of the view.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/cursor.{type Cursor}
import gleamfc/diagnostic.{type Diagnostic}
import gleamfc/template.{type Node}

/// A component file, split into its blocks and its markup.
pub type Component {
  Component(script: Option(Block), style: Option(Block), markup: List(Node))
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
  file(cursor.new(source, 1, 1), Component(None, None, []))
}

fn file(cur: Cursor, found: Component) -> Result(Component, Diagnostic) {
  use #(nodes, rest) <- result.try(template.segment(cur, after: found.markup))
  let found = Component(..found, markup: list.append(found.markup, nodes))
  case cursor.is_end(rest) {
    True -> Ok(found)
    False -> {
      let #(name, after_name) =
        cursor.take_while(cursor.advance(rest), is_name_char)
      use #(block, after) <- result.try(block(name, rest, after_name))
      use found <- result.try(store(found, name, block, rest))
      file(after, found)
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
  case cursor.take_until(body, close) {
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
    "style", Component(style: Some(_), ..) -> duplicate
    "script", _ -> Ok(Component(..found, script: Some(block)))
    _, _ -> Ok(Component(..found, style: Some(block)))
  }
}
