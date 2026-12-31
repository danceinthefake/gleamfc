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
import gleamfc/other_syntax
import gleamfc/template.{type Node}

/// A component file, split into its blocks and its markup. `warnings` is about
/// the markup.
pub type Component {
  Component(
    script: Option(Block),
    style: Option(Block),
    markup: List(Node),
    warnings: List(Diagnostic),
  )
}

/// The content of one block. `line` and `column` give the position of the
/// first grapheme of the content in the component file. `tag` gives the position
/// of its start tag.
pub type Block {
  Block(
    content: String,
    attributes: List(#(String, String)),
    line: Int,
    column: Int,
    tag: #(Int, Int),
  )
}

pub fn parse(source: String) -> Result(Component, Diagnostic) {
  let source = string.replace(source, "\r\n", "\n")
  let views = views(source) |> list.map(fn(view) { view.0 })
  file(cursor.new(source, 1, 1), views, Component(None, None, [], []))
  |> result.map(fn(found) {
    Component(..found.0, warnings: warnings(found.1, source))
  })
}

/// Finds all syntax errors of a file. `first` is the error of `parse`. The
/// result also has the parts of the file that the parser can read.
pub fn errors(
  source: String,
  first: Diagnostic,
) -> #(List(Diagnostic), Component) {
  let source = string.replace(source, "\r\n", "\n")
  let views = views(source) |> list.map(fn(view) { view.0 })
  let empty = Component(None, None, [], [])
  let #(component, end) =
    file(cursor.tolerant(source), views, empty)
    |> result.unwrap(#(empty, cursor.tolerant("")))
  let errors =
    list.fold([first, ..cursor.errors(end)], [], fn(found, error) {
      // Two errors at one place have the same cause.
      case list.any(found, is_same_place(_, error)) {
        True -> found
        False -> [error, ..found]
      }
    })
  #(errors, Component(..component, warnings: warnings(end, source)))
}

/// The warnings of the parser, in the order of the file.
fn warnings(end: Cursor, source: String) -> List(Diagnostic) {
  list.reverse(end.warnings) |> other_syntax.without_alpine(source)
}

fn is_same_place(a: Diagnostic, b: Diagnostic) -> Bool {
  a.line == b.line && a.column == b.column
}

/// Reads only the names and the arguments of the `{#view}` blocks. As
/// `arguments`, it also works if the markup has an error.
pub fn views(source: String) -> List(#(String, String)) {
  use <- bool.guard(!string.contains(source, "{#view"), [])
  without_comments(source)
  |> string.split("{#view")
  |> list.drop(1)
  |> list.filter_map(fn(text) {
    use #(header, _) <- result.try(
      cursor.take_expression(cursor.new(text, 1, 1)),
    )
    template.view_header(header)
  })
}

fn without_comments(source: String) -> String {
  case string.split(source, "<!--") {
    [first, ..rest] ->
      list.map(rest, fn(text) {
        string.split_once(text, "-->")
        |> result.map(fn(pair) { pair.1 })
        |> result.unwrap("")
      })
      |> list.prepend(first)
      |> string.concat
    [] -> source
  }
}

/// Reads only the script or the style block. This also works if the markup has
/// an error.
pub fn only_block(source: String, name: String) -> Result(Block, Nil) {
  only_block_loop(cursor.new(source, 1, 1), name)
}

fn only_block_loop(cur: Cursor, name: String) -> Result(Block, Nil) {
  let #(_, cur) = cursor.take_while(cur, fn(char) { char != "<" })
  use <- bool.guard(cursor.is_end(cur), Error(Nil))
  let is_block = template.is_block_start(cur)
  use <- bool.lazy_guard(cursor.starts_with(cur, "<!--"), fn() {
    use #(_, rest) <- result.try(cursor.take_until(cur, "-->"))
    only_block_loop(rest, name)
  })
  use <- bool.lazy_guard(!is_block, fn() {
    only_block_loop(cursor.advance(cur), name)
  })
  use #(found, block, rest) <- result.try(block_at(cur))
  case found == name && list.key_find(block.attributes, "src") == Error(Nil) {
    True -> Ok(block)
    False -> only_block_loop(rest, name)
  }
}

/// Reads the block that starts at the cursor. The result has its name and the
/// cursor after it.
pub fn block_at(cur: Cursor) -> Result(#(String, Block, Cursor), Nil) {
  let #(name, after_name) = cursor.take_while(cursor.advance(cur), is_name_char)
  block(name, cur, after_name)
  |> result.map(fn(found) { #(name, found.0, found.1) })
  |> result.replace_error(Nil)
}

/// Reads only the `args` attribute of the script block. This is much faster
/// than `parse`, and it also works if the markup has an error.
pub fn arguments(source: String) -> Result(String, Nil) {
  use #(before, rest) <- result.try(string.split_once(source, "<script"))
  // A comment can have an example of a script.
  let comment = string.split(before, "<!--") |> list.last |> result.unwrap("")
  let in_comment =
    string.contains(before, "<!--") && !string.contains(comment, "-->")
  use <- bool.lazy_guard(in_comment, fn() {
    use #(_, rest) <- result.try(string.split_once(rest, "-->"))
    arguments(rest)
  })
  let #(script, after) =
    string.split_once(rest, "</script>") |> result.unwrap(#(rest, ""))
  let found = {
    use #(attributes, _) <- result.try(
      attributes(cursor.new(script, 1, 1), []) |> result.replace_error(Nil),
    )
    list.key_find(attributes, "args")
  }
  // A script in the markup, for example `<script src="...">`, has no args.
  result.lazy_or(found, fn() { arguments(after) })
}

fn file(
  cur: Cursor,
  views: List(String),
  found: Component,
) -> Result(#(Component, Cursor), Diagnostic) {
  use #(nodes, rest) <- result.try(template.segment(
    cur,
    after: found.markup,
    views:,
  ))
  let found = Component(..found, markup: list.append(found.markup, nodes))
  case cursor.is_end(rest) {
    True -> Ok(#(found, rest))
    False -> {
      let #(name, after_name) =
        cursor.take_while(cursor.advance(rest), is_name_char)
      let block = {
        use #(block, after) <- result.try(block(name, rest, after_name))
        use found <- result.map(store(found, name, block, rest))
        #(found, after)
      }
      use #(found, after) <- result.try(case block {
        Ok(block) -> Ok(block)
        Error(error) -> {
          use rest <- result.map(cursor.report(rest, error))
          #(found, after_block(rest, name))
        }
      })
      file(after, views, found)
    }
  }
}

/// Moves over a block with an error. If the block has no end, the rest of the
/// file is a part of it.
fn after_block(cur: Cursor, name: String) -> Cursor {
  let close = "</" <> name <> ">"
  case cursor.take_until(cur, close) {
    Ok(#(_, rest)) -> cursor.skip(rest, close)
    Error(Nil) -> cursor.stop(cur, None)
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
      let tag = #(start.line, start.column)
      let block = Block(text, attributes, body.line, body.column, tag)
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
        let hint = case cursor.peek(cur) {
          Ok("\"") -> " For a value that has \", use ' around the value."
          _ -> ""
        }
        Error(cursor.error(cur, "Expected an attribute name here." <> hint))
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
