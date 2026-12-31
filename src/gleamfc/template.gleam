//// The markup parser. It changes the markup of a component file into a tree
//// of nodes. The code generator changes the tree into Gleam.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/pair
import gleam/result
import gleam/string
import gleamfc/cursor.{type Cursor}
import gleamfc/diagnostic.{type Diagnostic}
import gleamfc/entities
import gleamfc/html_names
import gleamfc/nesting
import gleamfc/other_syntax
import gleamfc/text
import gleamfc/unfinished

pub type Node {
  /// An HTML element, for example `<div class="a">...</div>`.
  Element(tag: String, attributes: List(Attribute), children: List(Node))
  /// A component call, for example `<button.view label="Add" />`.
  Call(function: String, attributes: List(Attribute), children: List(Node))
  /// Static text, after the white space rules.
  Text(String)
  /// `{expression}`: a Gleam `String` shown as text.
  Expression(String)
  /// `{@render expression}`: a Gleam `Element`.
  Render(String)
  /// A `<script>` or `<style>` element in the markup. Its content is copied
  /// without changes: no expressions and no character references.
  RawText(tag: String, attributes: List(Attribute), content: String)
  /// `{#if}` with its `{:else if}` branches and the `{:else}` children.
  If(branches: List(#(String, List(Node))), otherwise: List(Node))
  /// `{#each items as pattern, index (key)}`. The index and the key are
  /// optional. A key makes a keyed list. `otherwise` has the `{:else}`
  /// children, for an empty list.
  Each(
    items: String,
    pattern: String,
    index: Option(String),
    key: Option(String),
    body: List(Node),
    otherwise: List(Node),
  )
  /// `{#case subject}` with its `{:is pattern}` clauses.
  Case(subject: String, clauses: List(#(String, List(Node))))
  /// `{#key value}`: markup that starts again if the value changes.
  Key(value: String, body: List(Node))
  /// `{#slot name as parameter, parameter}`: markup for one argument of a
  /// component call. It is only in the children of a `Call`.
  Slot(name: String, parameters: List(String), body: List(Node))
  /// `{@let pattern = expression}`: the text after `let`. Only text that is
  /// white space can be before it in its list of nodes.
  Let(String)
  /// `{#view name(args)}`: a small view with its own function. It is only at
  /// the top level of a file. `start` and `end` are the line and the column
  /// of its first character and of the character after it.
  Define(
    name: String,
    args: String,
    body: List(Node),
    start: #(Int, Int),
    end: #(Int, Int),
  )
}

pub type Attribute {
  /// `name="text {code}"` or `name={code}`.
  Value(name: String, parts: List(Part))
  /// A boolean attribute with no value, for example `disabled`.
  Flag(name: String)
  /// `on:name={handler}` or `on:name.modifier={handler}`. With no handler,
  /// the event has only its modifiers, as in `on:submit.prevent_default`.
  Event(name: String, modifiers: List(Modifier), handler: Option(String))
  /// `style:name={value}` or `style:name="text {code}"`: one CSS property.
  StyleOf(name: String, parts: List(Part))
  /// `class:name={condition}`: the class is present if the condition is True.
  ClassIf(name: String, condition: String)
  /// `{expression}` in a tag: one Lustre `Attribute`.
  Spread(String)
  /// `{..expression}` in a tag: a list of Lustre attributes.
  SpreadList(String)
  /// `{#if}` in a tag, with its `{:else if}` branches and the `{:else}`
  /// attributes.
  AttributeIf(
    branches: List(#(String, List(Attribute))),
    otherwise: List(Attribute),
  )
}

/// The condition of a branch of an `{#if}`.
pub type Condition {
  /// An expression that is a `Bool`.
  IsTrue(code: String)
  /// `subject is pattern`. The pattern can have a guard.
  Matches(subject: String, pattern: String)
}

/// Reads the text between `{#if` and `}`. In Gleam, `is` is not a keyword, so
/// it can be a name. Between a value and a pattern, a name is not possible.
pub fn condition(code: String) -> Condition {
  case text.split_top_level(code, " is ") {
    [subject, first, ..rest] -> {
      let pattern = string.join([first, ..rest], " is ")
      let has_comment = list.length(text.split_top_level(subject, "//")) > 1
      case !has_comment && ends_value(subject) && starts_pattern(pattern) {
        // A line break at the end of the pattern can end a comment.
        True -> Matches(string.trim(subject), string.trim_start(pattern))
        False -> IsTrue(code)
      }
    }
    _ -> IsTrue(code)
  }
}

/// The attributes of a tag, with those in all branches of each `{#if}`.
pub fn all_attributes(attributes: List(Attribute)) -> List(Attribute) {
  use attribute <- list.flat_map(attributes)
  case attribute {
    AttributeIf(branches:, otherwise:) ->
      list.flat_map(branches, fn(branch) { branch.1 })
      |> list.append(otherwise)
      |> all_attributes
    _ -> [attribute]
  }
}

/// A change to an event handler. The time is in milliseconds.
pub type Modifier {
  PreventDefault
  StopPropagation
  Debounce(delay: Int)
  Throttle(delay: Int)
  /// The handler is a decoder, not a message.
  Decode
}

pub type Part {
  Literal(String)
  Code(String)
}

/// The place of a list of nodes in the markup.
type Context {
  Context(
    /// Keeps the white space of static text, as in `<pre>`.
    preserve: Bool,
    /// The open elements around the nodes.
    parents: nesting.Parents,
    /// True directly in a component call. Only there, a `{#slot}` is permitted.
    in_call: Bool,
    /// True for top-level markup that comes after other markup and a block.
    continues: Bool,
    /// The element around the nodes if an HTML parser reads only text there:
    /// `textarea` or `title`. If not, it is empty.
    text_only: String,
    /// The names of the `{#view}` blocks of the file.
    views: List(String),
    /// The open elements and blocks with their start, the inner one first. Only
    /// a tolerant parser uses them.
    open: List(#(Closer, #(Int, Int))),
  )
}

const root =
  Context(
    preserve: False,
    parents: [],
    in_call: False,
    continues: False,
    text_only: "",
    views: [],
    open: [],
  )

/// Parses template text that has no top-level blocks. `line` and `column`
/// give the position of the text in the component file.
pub fn parse(
  source: String,
  line: Int,
  column: Int,
) -> Result(List(Node), Diagnostic) {
  let start = cursor.new(source, line, column)
  use #(nodes, rest) <- result.try(nodes(start, root))
  use Nil <- result.map(check_end(rest))
  nodes
}

/// Parses top-level markup of a component file. It stops at the end of the
/// input or at a top-level `<script>` or `<style>` block, which the cursor
/// stays on. A text node of one space at either edge is removed. `after` has
/// the markup that comes before this part of the file. `views` has the names
/// of all `{#view}` blocks of the file. In the result, these blocks come last.
pub fn segment(
  cur: Cursor,
  after after: List(Node),
  views views: List(String),
) -> Result(#(List(Node), Cursor), Diagnostic) {
  let context = Context(..root, continues: has_content(after), views:)
  use #(nodes, rest) <- result.try(nodes_loop(cur, context, True, []))
  let nodes = settle_space(nodes)
  use Nil <- result.map(case is_block_start(rest) {
    True -> Ok(Nil)
    False -> check_end(rest)
  })
  let #(views, others) = list.partition(nodes, is_view)
  #(list.append(trim_space_nodes(others), views), rest)
}

/// True for a `{#view}` block.
pub fn is_view(node: Node) -> Bool {
  case node {
    Define(..) -> True
    _ -> False
  }
}

/// All nodes that are directly in a node, from each of its branches.
pub fn inner_nodes(node: Node) -> List(Node) {
  case node {
    Element(children:, ..) | Call(children:, ..) -> children
    If(branches:, otherwise:) ->
      list.flat_map(branches, fn(branch) { branch.1 })
      |> list.append(otherwise)
    Each(body:, otherwise:, ..) -> list.append(body, otherwise)
    Case(clauses:, ..) -> list.flat_map(clauses, fn(clause) { clause.1 })
    Key(body:, ..) | Slot(body:, ..) | Define(body:, ..) -> body
    Text(_) | Expression(_) | Render(_) | RawText(..) | Let(_) -> []
  }
}

/// True if the cursor is on `<script` or `<style`, then white space or `>`.
pub fn is_block_start(cur: Cursor) -> Bool {
  list.any(["<script", "<style"], fn(prefix) {
    cursor.starts_with(cur, prefix)
    && case cursor.skip(cur, prefix) |> cursor.peek {
      Ok(">") -> True
      Ok(char) -> cursor.is_space(char)
      Error(Nil) -> False
    }
  })
}

/// Makes sure that the parser stopped at the end of the input and not at a
/// closer with no opener.
fn check_end(rest: Cursor) -> Result(Nil, Diagnostic) {
  use #(stop, _) <- result.try(closer(rest))
  case stop {
    EndOfInput -> Ok(Nil)
    CloseTag(name) ->
      Error(cursor.error(rest, "</" <> name <> "> has no matching opening tag."))
    Else -> Error(cursor.error(rest, "{:else} is not in a control block."))
    ElseIf(_) ->
      Error(cursor.error(rest, "{:else if} is not in a control block."))
    Is(_) -> Error(cursor.error(rest, "{:is} is not in a control block."))
    Branch(text) ->
      Error(cursor.error(rest, "{:" <> text <> "} is not in a control block."))
    End(text) ->
      Error(cursor.error(
        rest,
        "{/" <> text <> "} has no matching opening block.",
      ))
  }
}

// NODES -----------------------------------------------------------------------

/// Parses nodes until the end of the input or until a closer: `</`, `{:`, or
/// `{/`. The cursor stays on the closer.
fn nodes(
  cur: Cursor,
  context: Context,
) -> Result(#(List(Node), Cursor), Diagnostic) {
  use #(nodes, rest) <- result.map(nodes_loop(cur, context, False, []))
  case context.preserve {
    True -> #(nodes, rest)
    False -> #(settle_space(nodes), rest)
  }
}

/// Decides which line breaks between the nodes are a space. `static_text`
/// gives each one as the node `Text("\n")`. A line break next to text is one
/// space, as in HTML. A line break between two tags, or at an edge of the
/// list, is only layout.
fn settle_space(nodes: List(Node)) -> List(Node) {
  settle_loop(nodes, [])
}

fn settle_loop(nodes: List(Node), out: List(Node)) -> List(Node) {
  case nodes, out {
    [], _ -> list.reverse(out)
    // A comment was between the two line breaks.
    [Text("\n"), Text("\n"), ..rest], _ ->
      settle_loop([Text("\n"), ..rest], out)
    [Text("\n"), ..rest], _ ->
      case is_edge(out) || is_edge(rest) {
        False ->
          case starts_with_text(out) || starts_with_text(rest) {
            True -> settle_loop([Text(" "), ..rest], out)
            False -> settle_loop(rest, out)
          }
        True -> settle_loop(rest, out)
      }
    [Text(next), ..rest], [Text(before), ..out] -> {
      let next = case string.ends_with(before, " "), next {
        True, " " <> next -> next
        _, _ -> next
      }
      settle_loop(rest, [Text(before <> next), ..out])
    }
    [node, ..rest], _ -> settle_loop(rest, [node, ..out])
  }
}

/// True if the content of the element or block starts or ends here. A
/// `{@let}`, a `{#slot}`, and a `{#view}` are not a part of the content around
/// them.
fn is_edge(nodes: List(Node)) -> Bool {
  case nodes {
    [] | [Let(_), ..] | [Slot(..), ..] | [Define(..), ..] -> True
    _ -> False
  }
}

fn starts_with_text(nodes: List(Node)) -> Bool {
  case nodes {
    [Text(_), ..] | [Expression(_), ..] -> True
    _ -> False
  }
}

/// `top` is True only at the top level of a component file. There, a
/// `<script>` or `<style>` block also stops the list.
fn nodes_loop(
  cur: Cursor,
  context: Context,
  top: Bool,
  found: List(Node),
) -> Result(#(List(Node), Cursor), Diagnostic) {
  let at_closer =
    cursor.is_end(cur)
    || cursor.starts_with(cur, "</")
    || cursor.starts_with(cur, "{:")
    || cursor.starts_with(cur, "{/")
    // An expression can start with a Gleam comment.
    && !cursor.starts_with(cur, "{//")
    && !cursor.starts_with(cur, "{/*")
    || top
    && is_block_start(cur)
  use <- bool.lazy_guard(at_closer, fn() {
    after_closer(cur, context, top, found)
  })
  let parsed = case cursor.peek(cur) {
    Ok("<") ->
      case cursor.starts_with(cur, "<!--") {
        True -> comment(cur) |> result.map(fn(rest) { #([], rest) })
        False -> element(cur, context) |> result.map(one_node)
      }
    Ok("{") ->
      case tag_word(cur, "{@"), tag_word(cur, "{#") {
        "let", _ -> let_tag(cur, context, found) |> result.map(one_node)
        _, "view" -> view_block(cur, context, top) |> result.map(one_node)
        _, _ -> brace(cur, context) |> result.map(one_node)
      }
    _ -> static_text(cur, context)
  }
  use #(nodes, rest) <- result.try(case parsed {
    Error(error) if cur.mode != cursor.Strict ->
      Ok(#([], give_up(cur, context, top, error)))
    _ -> parsed
  })
  nodes_loop(rest, context, top, list.append(list.reverse(nodes), found))
}

/// Ends the list of nodes. A tolerant parser first moves over each closer that
/// closes no open element or block.
fn after_closer(
  cur: Cursor,
  context: Context,
  top: Bool,
  found: List(Node),
) -> Result(#(List(Node), Cursor), Diagnostic) {
  let done = Ok(#(list.reverse(found), cur))
  let is_block = top && is_block_start(cur)
  use <- bool.guard(is_block || !cursor.is_tolerant(cur), done)
  case closer(cur), context.open {
    Ok(#(EndOfInput, _)), _ if top ->
      case cursor.resume(cur) {
        Ok(place) -> nodes_loop(place, context, top, found)
        Error(Nil) -> done
      }
    Ok(#(EndOfInput, _)), _ -> done
    Error(error), _ ->
      nodes_loop(give_up(cur, context, top, error), context, top, found)
    Ok(#(stop, rest)), open -> {
      let closes = list.any(open, fn(open) { can_close(stop, open.0) })
      use <- bool.guard(closes, done)
      let rest = after_tag_name(stop, rest)
      let start = open_start(context)
      use rest <- result.try(case open, check_end(cur) {
        [#(CloseTag(tag), _), ..], _ ->
          cursor.report_result(rest, start, tag_error(cur, tag, start.0))
        _, Error(error) -> cursor.report_result(rest, start, error)
        _, Ok(Nil) -> Ok(rest)
      })
      nodes_loop(rest, context, top, found)
    }
  }
}

fn after_tag_name(stop: Closer, rest: Cursor) -> Cursor {
  let end = cursor.skip_space(rest)
  case stop, cursor.peek(end) {
    CloseTag(_), Ok(">") -> cursor.advance(end)
    _, _ -> rest
  }
}

/// True if a closer or a branch tag can belong to an open element or block.
fn can_close(stop: Closer, open: Closer) -> Bool {
  case stop, open {
    Else, End("if") | Else, End("each") -> True
    ElseIf(_), End("if") -> True
    Is(_), End("case") -> True
    _, _ -> stop == open
  }
}

/// Reports an error that hides the end of its node, for example a quote with
/// no end. The parser can read again at the next node that starts a line,
/// because this is usually a top-level node.
fn give_up(
  cur: Cursor,
  context: Context,
  top: Bool,
  error: Diagnostic,
) -> Cursor {
  // A {#view} in an element is often after a wrong closing tag.
  let is_result = case list.last(context.open) {
    Ok(#(_, start)) ->
      cursor.starts_with(cur, "{#view") && cursor.has_error_from(cur, start)
    Error(Nil) -> False
  }
  let reported = case is_result {
    True -> cur
    False -> cursor.report(cur, error) |> result.unwrap(cur)
  }
  let is_at_start = error.line == cur.line && error.column == cur.column
  // The text in one of these is not markup.
  let hides_all =
    is_at_start
    && list.any(["<!--", "<script", "<style"], cursor.starts_with(cur, _))
  use <- bool.lazy_guard(hides_all, fn() { cursor.stop(reported, None) })
  let from = case top || !cursor.starts_with(cur, "{#view") {
    True -> cursor.advance(cur)
    False -> cur
  }
  cursor.stop(reported, next_line_start(from, error))
}

/// Finds the next line that starts with a node and that is not before the
/// error.
fn next_line_start(cur: Cursor, error: Diagnostic) -> Option(Cursor) {
  let is_before =
    cur.line < error.line || cur.line == error.line && cur.column < error.column
  let blocks = ["{#view", "{#if", "{#each", "{#case", "{#key"]
  case cur.chars {
    [] -> None
    _ if is_before -> next_line_start(cursor.advance(cur), error)
    ["<", "!", "-", "-", ..] ->
      case cursor.take_until(cur, "-->") {
        Ok(#(_, rest)) -> next_line_start(rest, error)
        Error(Nil) -> None
      }
    ["<", char, ..] if cur.column == 1 && char != "/" && char != "!" -> Some(cur)
    ["{", "#", ..] if cur.column == 1 ->
      case first_prefix(cur, blocks) {
        "" -> next_line_start(cursor.advance(cur), error)
        _ -> Some(cur)
      }
    _ -> next_line_start(cursor.advance(cur), error)
  }
}

/// Reports the error of a check. A tolerant parser goes on.
fn checked(
  cur: Cursor,
  check: Result(Nil, Diagnostic),
) -> Result(Cursor, Diagnostic) {
  case check {
    Ok(Nil) -> Ok(cur)
    Error(error) -> cursor.report(cur, error)
  }
}

/// Reports a node that a browser moves. The element around it gets only one
/// such error, because its other nodes usually have the same cause, for example a `<p>`
/// with no end.
fn report_nesting(
  cur: Cursor,
  context: Context,
  error: Diagnostic,
) -> Result(Cursor, Diagnostic) {
  let start =
    list.find(context.open, fn(open) {
      case open.0 {
        CloseTag(name) ->
          string.contains(error.message, " in <" <> name <> ">,")
        _ -> False
      }
    })
    |> result.map(fn(open) { open.1 })
    |> result.unwrap(open_start(context))
  let is_known =
    list.any(cursor.errors(cur), fn(other) {
      string.contains(other.message, "because a browser")
      && is_after(other, start)
    })
  use <- bool.guard(is_known, Ok(cur))
  cursor.report(cur, error)
}

fn is_after(error: Diagnostic, place: #(Int, Int)) -> Bool {
  error.line > place.0 || error.line == place.0 && error.column >= place.1
}

/// The start of the element or the block around the nodes.
fn open_start(context: Context) -> #(Int, Int) {
  case context.open {
    [#(_, start), ..] -> start
    [] -> #(1, 1)
  }
}

fn position(cur: Cursor) -> #(Int, Int) {
  #(cur.line, cur.column)
}

/// The context in a control block with the name `name`.
fn inside_block(context: Context, start: Cursor, name: String) -> Context {
  Context(..context, open: [#(End(name), position(start)), ..context.open])
}

/// Parses the children of a control block branch.
fn branch(
  cur: Cursor,
  context: Context,
) -> Result(#(List(Node), Cursor), Diagnostic) {
  nodes(cur, Context(..context, in_call: False))
}

/// Removes the text nodes of one space at the start and the end.
fn trim_space_nodes(children: List(Node)) -> List(Node) {
  let is_space_node = fn(node) { node == Text(" ") }
  children
  |> list.drop_while(is_space_node)
  |> list.reverse
  |> list.drop_while(is_space_node)
  |> list.reverse
}

/// True if the nodes have more than white space, `{@let}` tags, and `{#view}`
/// blocks.
fn has_content(nodes: List(Node)) -> Bool {
  list.any(nodes, fn(node) {
    !is_blank(node) && !is_let(node) && !is_view(node)
  })
}

fn is_blank(node: Node) -> Bool {
  case node {
    Text(content) -> string.trim(content) == ""
    _ -> False
  }
}

fn is_let(node: Node) -> Bool {
  case node {
    Let(_) -> True
    _ -> False
  }
}

fn one_node(pair: #(Node, Cursor)) -> #(List(Node), Cursor) {
  #([pair.0], pair.1)
}

fn comment(cur: Cursor) -> Result(Cursor, Diagnostic) {
  case cursor.take_until(cur, "-->") {
    Ok(#(_, rest)) -> Ok(cursor.skip(rest, "-->"))
    Error(Nil) -> Error(cursor.error(cur, "This comment has no closing -->."))
  }
}

fn static_text(
  cur: Cursor,
  context: Context,
) -> Result(#(List(Node), Cursor), Diagnostic) {
  let #(raw, rest) = cursor.take_while(cur, fn(c) { c != "<" && c != "{" })
  let #(before, content, after) = case context.preserve {
    True -> #([], raw, [])
    False -> clean_space(raw)
  }
  use rest <- result.try(case string.trim(content) {
    "" -> Ok(rest)
    _ -> check_text(cursor.skip_space(cur), context, rest)
  })
  use #(content, rest) <- result.map(decode_entities(cur, content, rest))
  let content = case content {
    "" -> []
    _ -> [Text(content)]
  }
  #(list.flatten([before, content, after]), rest)
}

/// Makes sure that a browser keeps text at this place. The result is `rest`.
fn check_text(
  cur: Cursor,
  context: Context,
  rest: Cursor,
) -> Result(Cursor, Diagnostic) {
  case nesting.check_text(context.parents) {
    Ok(Nil) -> Ok(rest)
    Error(message) -> report_nesting(rest, context, cursor.error(cur, message))
  }
}

/// Decodes the character references in a text that starts at the cursor. The
/// position of the error is the position of the unknown reference. `rest` is
/// the cursor after the text.
fn decode_entities(
  cur: Cursor,
  content: String,
  rest: Cursor,
) -> Result(#(String, Cursor), Diagnostic) {
  case entities.decode(content) {
    Ok(content) -> Ok(#(content, rest))
    Error(unknown) -> {
      let at = case cursor.take_until(cur, unknown) {
        Ok(#(_, at)) -> at
        Error(Nil) -> cur
      }
      let error =
        cursor.error(
          at,
          "Unknown character reference "
            <> unknown
            <> ". Write the character itself. To write &, use &amp;.",
        )
      use rest <- result.map(cursor.report(rest, error))
      #(content, rest)
    }
  }
}

/// Changes each white space run of a text to one space. A run with a line
/// break at the start or the end becomes its own node, `Text("\n")`, because
/// its meaning depends on the node next to it.
fn clean_space(raw: String) -> #(List(Node), String, List(Node)) {
  let chars = text.graphemes(raw)
  let #(lead, chars) = list.split_while(chars, cursor.is_space)
  let #(trail, middle) =
    chars |> list.reverse |> list.split_while(cursor.is_space)
  let edge = fn(space: List(String)) {
    case space, list.any(space, string.contains(_, "\n")) {
      [], _ -> #([], "")
      _, True -> #([Text("\n")], "")
      _, False -> #([], " ")
    }
  }
  let #(before, start) = edge(lead)
  let #(after, end) = edge(trail)
  let middle = collapse(list.reverse(middle), False, [])
  #(before, start <> middle <> end, after)
}

fn collapse(chars: List(String), in_space: Bool, out: List(String)) -> String {
  case chars {
    [] -> string.concat(list.reverse(out))
    [char, ..rest] ->
      case cursor.is_space(char), in_space {
        True, True -> collapse(rest, True, out)
        True, False -> collapse(rest, True, [" ", ..out])
        False, _ -> collapse(rest, False, [char, ..out])
      }
  }
}

// ELEMENTS --------------------------------------------------------------------

pub const void_elements = [
  "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta",
  "source", "track", "wbr",
]

fn element(
  start: Cursor,
  context: Context,
) -> Result(#(Node, Cursor), Diagnostic) {
  use <- bool.lazy_guard(cursor.starts_with(start, "<!"), fn() {
    Error(cursor.error(
      start,
      "Remove the doctype. element.to_document_string adds it to the page.",
    ))
  })
  let #(tag, after_tag) = cursor.take_while(cursor.advance(start), is_tag_char)
  let is_name = check_tag(start, tag)
  use after_tag <- result.try(checked(after_tag, is_name))
  use <- bool.guard(tag == "", Ok(#(Text("<"), after_tag)))
  // A name such as `Button` is usually a component call.
  let is_call = string.contains(tag, ".") || is_name != Ok(Nil)
  use after_tag <- result.try(checked(after_tag, check_dot(start, tag, context)))
  use after_tag <- result.try(check_text_only(start, context, after_tag))
  let nesting = case is_call {
    True -> Ok(Nil)
    False -> nesting.check(tag, context.parents)
  }
  use after_tag <- result.try(case nesting {
    Ok(Nil) -> Ok(after_tag)
    Error(message) ->
      report_nesting(after_tag, context, cursor.error(start, message))
  })
  // The arguments of a component call can have each Gleam name.
  let is_html = !is_call || string.ends_with(tag, ".element")
  use #(attributes, self_closing, rest) <- result.try(attributes(
    after_tag,
    tag,
    is_html,
  ))
  // A `<template>` with no attribute has no use for a script or a parent.
  let is_root_template =
    tag == "template" && attributes == [] && context.open == []
  let rest = case is_root_template, other_syntax.element_warning(tag) {
    True, _ -> cursor.warn(rest, start, other_syntax.root_template)
    False, Ok(message) -> cursor.warn(rest, start, message)
    False, Error(Nil) -> rest
  }
  use <- bool.lazy_guard(
    { tag == "script" || tag == "style" } && !self_closing,
    fn() { raw_text(start, tag, attributes, rest) },
  )
  use rest <- result.try(
    checked(rest, case is_call, cursor.has_error_from(rest, position(start)) {
      True, False -> check_call(start, tag, attributes)
      True, True -> Ok(Nil)
      False, _ -> check_value(start, tag, attributes)
    }),
  )
  let no_children =
    self_closing || { !is_call && list.contains(void_elements, tag) }
  let is_pre = tag == "pre" || tag == "textarea"
  // An HTML parser ignores a line break directly after <pre> or <textarea>.
  let rest = case is_pre && cursor.peek(rest) == Ok("\n") {
    True -> cursor.advance(rest)
    False -> rest
  }
  use #(children, rest) <- result.try(case no_children {
    True -> Ok(#([], rest))
    False -> {
      // The elements around the children of a component call are unknown.
      let parents = case is_call || nesting != Ok(Nil) {
        True -> []
        False -> nesting.inside(tag, context.parents)
      }
      let preserve = context.preserve || is_pre
      let is_text = tag == "textarea" || tag == "title"
      let text_only = case is_text && !nesting.is_foreign(context.parents) {
        True -> tag
        False -> ""
      }
      let context =
        Context(
          preserve:,
          parents:,
          in_call: is_call,
          continues: False,
          text_only:,
          views: context.views,
          open: [#(CloseTag(tag), position(start)), ..context.open],
        )
      children(start, tag, rest, context)
    }
  })
  case is_call {
    True -> {
      use #(children, rest) <- result.map(call_children(
        start,
        tag,
        attributes,
        children,
        rest,
      ))
      #(Call(tag, attributes, children), rest)
    }
    False -> {
      let values =
        list.filter(["value", "default_value"], fn(name) {
          value_of(attributes, name) != Error(Nil)
        })
      let node = Element(tag, attributes, children)
      let has_two_values = case tag, values, children {
        "textarea", [_, _], _ | "textarea", [_], [_, ..] -> True
        _, _, _ -> False
      }
      use <- bool.guard(!has_two_values, Ok(#(node, rest)))
      let message =
        "This <textarea> has two values. Use only one of value, default_value, and the text in the element."
      cursor.report_result(rest, position(start), cursor.error(start, message))
      |> result.map(fn(rest) { #(node, rest) })
    }
  }
}

/// Splits the attributes of an element at the attribute `name`. The result has
/// the attributes before it, its parts, and the attributes after it.
pub fn value_of(
  attributes: List(Attribute),
  name: String,
) -> Result(#(List(Attribute), List(Part), List(Attribute)), Nil) {
  let #(before, after) =
    list.split_while(attributes, fn(attribute) {
      case attribute {
        Value(name: found, ..) -> found != name
        _ -> True
      }
    })
  case after {
    [Value(parts:, ..), ..after] -> Ok(#(before, parts, after))
    _ -> Error(Nil)
  }
}

/// HTML has no `value` attribute for `<select>`. A browser ignores it, so the
/// first option is selected.
fn check_value(
  start: Cursor,
  tag: String,
  attributes: List(Attribute),
) -> Result(Nil, Diagnostic) {
  let has = fn(attributes, name) { value_of(attributes, name) != Error(Nil) }
  let all = all_attributes(attributes)
  let has_value = has(all, "value")
  let has_default = has(all, "default_value")
  let is_direct = has(attributes, "value") || has(attributes, "default_value")
  case tag {
    "select" if has_default ->
      Error(cursor.error(
        start,
        "<select> has no default value. Give each <option> the attribute default_selected, for example default_selected={option == model.choice}.",
      ))
    "select" if has_value ->
      Error(cursor.error(
        start,
        "<select> has no value attribute in HTML. Give each <option> the attribute selected, for example selected={option == model.choice}.",
      ))
    // The value of a text area is its text, so the element always has one.
    "textarea" if { has_value || has_default } && !is_direct ->
      Error(cursor.error(
        start,
        "The value of a <textarea> is not permitted in {#if}. Write the condition in the value, for example value={case a { True -> b False -> \"\" }}.",
      ))
    _ -> Ok(Nil)
  }
}

/// A browser shows markup in a `<textarea>` or a `<title>` as text. This also
/// applies to the comments that Lustre writes for a control block. The result
/// is `rest`.
fn check_text_only(
  cur: Cursor,
  context: Context,
  rest: Cursor,
) -> Result(Cursor, Diagnostic) {
  case context.text_only {
    "" -> Ok(rest)
    tag ->
      cursor.report_result(
        rest,
        open_start(context),
        cursor.error(
          cur,
          "<"
            <> tag
            <> "> can have only text and {expressions}. For a condition, use a case expression.",
        ),
      )
  }
}

/// Checks the slots of a component call. White space around the slots is not
/// a child.
fn call_children(
  start: Cursor,
  tag: String,
  attributes: List(Attribute),
  children: List(Node),
  rest: Cursor,
) -> Result(#(List(Node), Cursor), Diagnostic) {
  let #(slots, others) =
    list.partition(children, fn(node) {
      case node {
        Slot(..) -> True
        _ -> False
      }
    })
  let names =
    list.append(
      list.filter_map(attributes, fn(attribute) {
        case attribute {
          Value(name:, ..) | Flag(name:) -> Ok(name)
          _ -> Error(Nil)
        }
      }),
      list.filter_map(slots, fn(node) {
        case node {
          Slot(name:, ..) -> Ok(name)
          _ -> Error(Nil)
        }
      }),
    )
  let duplicate =
    list.find(names, fn(name) { list.count(names, fn(n) { n == name }) > 1 })
  let check = case slots, string.ends_with(tag, ".element"), duplicate {
    [], _, _ -> Ok(Nil)
    _, True, _ ->
      Error(cursor.error(
        start,
        "A call to an element function has no {#slot}. Give a child the attribute slot=\"name\".",
      ))
    _, _, Ok(name) ->
      Error(cursor.error(
        start,
        "This component call has two values for the argument " <> name <> ".",
      ))
    _, _, _ -> Ok(Nil)
  }
  use rest <- result.map(checked(rest, check))
  case slots, list.all(others, is_blank) {
    [], _ -> #(children, rest)
    _, True -> #(slots, rest)
    _, False -> #(trim_space_nodes(children), rest)
  }
}

/// Reads the content of a nested `<script>` or `<style>` element up to its
/// closing tag, without changes.
fn raw_text(
  start: Cursor,
  tag: String,
  attributes: List(Attribute),
  cur: Cursor,
) -> Result(#(Node, Cursor), Diagnostic) {
  let close = "</" <> tag <> ">"
  case cursor.take_until(cur, close) {
    Ok(#(content, rest)) ->
      Ok(#(RawText(tag, attributes, content), cursor.skip(rest, close)))
    Error(Nil) ->
      Error(cursor.error(start, "This <" <> tag <> "> element has no " <> close))
  }
}

fn children(
  start: Cursor,
  tag: String,
  cur: Cursor,
  context: Context,
) -> Result(#(List(Node), Cursor), Diagnostic) {
  use #(children, rest) <- result.try(nodes(cur, context))
  let #(name, after) = cursor.take_while(cursor.skip(rest, "</"), is_tag_char)
  let after = cursor.skip_space(after)
  let closes = cursor.starts_with(rest, "</") && name == tag
  case closes && cursor.peek(after) == Ok(">") {
    True -> Ok(#(children, cursor.advance(after)))
    False -> {
      let error = tag_error(rest, tag, start.line)
      let rest = case closes {
        True -> after
        False -> rest
      }
      use rest <- result.map(cursor.report_result(rest, position(start), error))
      #(children, rest)
    }
  }
}

fn tag_error(at: Cursor, tag: String, line: Int) -> Diagnostic {
  cursor.error(
    at,
    "Expected </"
      <> tag
      <> "> to close the <"
      <> tag
      <> "> on line "
      <> int.to_string(line)
      <> ".",
  )
}

fn is_tag_char(char: String) -> Bool {
  char == "-"
  || char == "_"
  || char == "."
  || char == ":"
  || string.lowercase(char) != string.uppercase(char)
  || string.contains("0123456789", char)
  && char != ""
}

fn check_tag(start: Cursor, tag: String) -> Result(Nil, Diagnostic) {
  let first = string.first(tag) |> result.unwrap("")
  case tag {
    "" ->
      Error(cursor.error(start, "Expected a tag name. To write <, use &lt;."))
    _ ->
      case first != string.lowercase(first), other_syntax.element(tag) {
        _, Ok(message) -> Error(cursor.error(start, message))
        True, _ -> Error(cursor.error(start, other_syntax.component_name(tag)))
        False, _ -> Ok(Nil)
      }
  }
}

/// Finds a call of a `{#view}` with no dot. A browser accepts each tag name, so
/// the page shows nothing useful and gives no error.
fn check_dot(
  start: Cursor,
  tag: String,
  context: Context,
) -> Result(Nil, Diagnostic) {
  case list.contains(context.views, tag) && !html_names.is_element(tag) {
    True ->
      Error(cursor.error(
        start,
        "To call the {#view} of this file, write a dot before its name: <."
          <> tag
          <> " />.",
      ))
    False -> Ok(Nil)
  }
}

/// Makes sure that a component call can become a Gleam function call.
fn check_call(
  start: Cursor,
  tag: String,
  attributes: List(Attribute),
) -> Result(Nil, Diagnostic) {
  let is_function = case string.split(tag, ".") {
    ["", function] -> text.is_label(function)
    [module, function] -> text.is_label(module) && text.is_label(function)
    _ -> False
  }
  let bad =
    list.find_map(attributes, fn(attribute) {
      case attribute {
        Spread(code) ->
          case text.is_label(code) {
            True -> Ok(other_syntax.no_name(code))
            False -> Ok(not_an_argument)
          }
        Event(..) | SpreadList(..) | ClassIf(..) | StyleOf(..) ->
          Ok(not_an_argument)
        AttributeIf(..) ->
          Ok(
            "{#if} is not permitted in a component call. Write the condition in the value of the argument.",
          )
        Value(name:, ..) | Flag(name:) ->
          case text.is_label(name), other_syntax.argument(name) {
            True, _ -> Error(Nil)
            False, Ok(message) -> Ok(message)
            False, Error(Nil) ->
              Ok(
                name
                <> " is not a Gleam argument name. Use lowercase letters, digits, and _, and no reserved word.",
              )
          }
      }
    })
  // A call to a function named `element` takes HTML-style attributes.
  case is_function, string.ends_with(tag, ".element"), bad {
    False, _, _ ->
      Error(cursor.error(
        start,
        "A component call needs a module and a function, for example <button.view />. For a {#view} of this file, write <.name />.",
      ))
    True, False, Ok(message) -> Error(cursor.error(start, message))
    True, _, _ -> Ok(Nil)
  }
}

const not_an_argument =
  "Event, class, style, and spread attributes are not permitted on a component call. Pass the value as an argument."

// ATTRIBUTES ------------------------------------------------------------------

/// The tag that has the attributes. `start` is the place after its name.
type Tag {
  Tag(name: String, is_html: Bool, start: #(Int, Int))
}

/// Reads the attributes and the end of a tag. The `Bool` is True for `/>`.
fn attributes(
  cur: Cursor,
  name: String,
  is_html: Bool,
) -> Result(#(List(Attribute), Bool, Cursor), Diagnostic) {
  let tag = Tag(name:, is_html:, start: position(cur))
  use #(found, cur) <- result.try(attribute_list(cur, tag, []))
  case cursor.peek(cur) {
    Error(Nil) -> Error(cause(cur, tag, "This tag has no closing >."))
    Ok(">") -> Ok(#(found, False, cursor.advance(cur)))
    Ok("/") ->
      case cursor.starts_with(cur, "/>") {
        True -> Ok(#(found, True, cursor.skip(cur, "/>")))
        False -> Error(cause(cur, tag, "Expected /> here."))
      }
    Ok(_) ->
      Error(cursor.error(
        cur,
        "This tag has no open {#if} before this. Remove it, or write {#if condition} before the attributes.",
      ))
  }
}

/// Reads attributes up to the end of the tag, or up to a tag that ends a
/// branch of an `{#if}`.
fn attribute_list(
  cur: Cursor,
  tag: Tag,
  found: List(Attribute),
) -> Result(#(List(Attribute), Cursor), Diagnostic) {
  let cur = cursor.skip_space(cur)
  let ends_branch =
    cursor.starts_with(cur, "{:")
    || cursor.starts_with(cur, "{/")
    && !cursor.starts_with(cur, "{//")
    && !cursor.starts_with(cur, "{/*")
  case cursor.peek(cur) {
    Error(Nil) | Ok(">") | Ok("/") -> Ok(#(list.reverse(found), cur))
    Ok("{") if ends_branch -> Ok(#(list.reverse(found), cur))
    Ok("{") -> {
      use #(attribute, rest) <- result.try(case tag_word(cur, "{#") {
        "if" -> attribute_if(cur, tag)
        _ -> spread(cur, tag)
      })
      attribute_list(rest, tag, [attribute, ..found])
    }
    Ok(_) -> {
      use #(attribute, rest) <- result.try(attribute(cur, tag))
      let rest = case option.then(attribute, attribute_name) {
        Some(name) if tag.is_html -> {
          let is_second =
            !other_syntax.can_repeat(name)
            && list.any(found, fn(other) { attribute_name(other) == Some(name) })
          case is_second {
            True -> cursor.warn(rest, cur, other_syntax.second_attribute(name))
            False -> rest
          }
        }
        _ -> rest
      }
      attribute_list(
        rest,
        tag,
        option.values([attribute]) |> list.append(found),
      )
    }
  }
}

/// The name of an attribute as it is in the file. Two attributes with the same
/// name have one value.
fn attribute_name(attribute: Attribute) -> Option(String) {
  case attribute {
    Value(name:, ..) | Flag(name:) -> Some(name)
    Event(name:, ..) -> Some("on:" <> name)
    _ -> None
  }
}

/// Reads `{expression}` in a tag.
fn spread(cur: Cursor, tag: Tag) -> Result(#(Attribute, Cursor), Diagnostic) {
  use <- bool.guard(
    cursor.starts_with(cur, "{/*"),
    Error(cursor.error(cur, "A comment is not permitted in a tag.")),
  )
  let word = tag_word(cur, "{#")
  let message = case word {
    "else" | "elseif" | "elif" -> other_syntax.block(word)
    _ -> Error(Nil)
  }
  let message =
    result.unwrap(
      message,
      "In a tag, {#if} is the only control block. For other conditions, use a case expression in the value.",
    )
  let is_block =
    cursor.starts_with(cur, "{#") && !cursor.starts_with(cur, "{#(")
  use <- bool.guard(is_block, Error(cursor.error(cur, message)))
  use #(code, rest) <- result.try(attribute_expression(cur, message))
  case plain_tag(code), code {
    Ok(message), _ -> Error(cursor.error(cur, message))
    _, "..." <> _ if !tag.is_html ->
      Error(cursor.error(cur, other_syntax.no_argument_list))
    _, "..." <> list ->
      Error(cursor.error(
        cur,
        "Write two dots, not three: {.." <> string.trim(list) <> "}.",
      ))
    _, ".." <> list ->
      case string.trim(list) {
        "" -> Error(cursor.error(cur, "Expected a list of attributes after .."))
        list -> Ok(#(SpreadList(list), rest))
      }
    _, _ -> Ok(#(Spread(code), rest))
  }
}

fn attribute_if(
  start: Cursor,
  tag: Tag,
) -> Result(#(Attribute, Cursor), Diagnostic) {
  use #(condition, rest) <- result.try(if_condition(start, "{#if"))
  use #(found, rest) <- result.try(attribute_list(rest, tag, []))
  attribute_branches(start, rest, tag, [#(condition, found)])
}

fn attribute_branches(
  start: Cursor,
  cur: Cursor,
  tag: Tag,
  branches: List(#(String, List(Attribute))),
) -> Result(#(Attribute, Cursor), Diagnostic) {
  use #(stop, rest) <- result.try(closer(cur))
  case stop {
    ElseIf(condition) -> {
      use #(found, rest) <- result.try(attribute_list(rest, tag, []))
      attribute_branches(start, rest, tag, [#(condition, found), ..branches])
    }
    Else -> {
      use #(otherwise, rest) <- result.try(attribute_list(rest, tag, []))
      use rest <- result.map(expect_end(start, rest, "if"))
      #(AttributeIf(list.reverse(branches), otherwise), rest)
    }
    End("if") -> Ok(#(AttributeIf(list.reverse(branches), []), rest))
    _ ->
      Error(block_error(start, cur, "{:else}, {:else if ...}, or {/if}", "if"))
  }
}

/// Without one of its quotes, a value can end with a character that is wrong in
/// a tag. The value is then the real error.
fn cause(cur: Cursor, tag: Tag, message: String) -> Diagnostic {
  let value =
    list.find(cursor.errors(cur), fn(error) {
      list.contains([no_quotes, no_end_quote], error.message)
      && is_after(error, tag.start)
    })
  result.unwrap(value, cursor.error(cur, message))
}

/// Reads one attribute. After an error that does not hide the next attribute,
/// a tolerant parser goes on, and the result has no attribute.
fn attribute(
  cur: Cursor,
  tag: Tag,
) -> Result(#(Option(Attribute), Cursor), Diagnostic) {
  let #(name, rest) = cursor.take_while(cur, is_attribute_char)
  use <- bool.guard(
    name == "",
    Error(cause(cur, tag, "Expected an attribute name here.")),
  )
  let has_comma = string.starts_with(name, ",") || string.ends_with(name, ",")
  use <- bool.guard(
    has_comma,
    Error(cursor.error(
      cur,
      "Remove the comma. Between two attributes, write only a space.",
    )),
  )
  let has_space = case cursor.peek(rest) {
    Ok("=") ->
      cursor.peek(cursor.advance(rest))
      |> result.map(cursor.is_space)
      |> result.unwrap(False)
    Ok(_) -> cursor.peek(cursor.skip_space(rest)) == Ok("=")
    Error(Nil) -> False
  }
  use <- bool.guard(
    has_space,
    Error(cursor.error(cur, "Write no space before and after =.")),
  )
  let is_quoted =
    cursor.starts_with(rest, "=\"") || cursor.starts_with(rest, "='")
  use #(parts, rest) <- result.try(case cursor.peek(rest) {
    Ok("=") -> {
      use #(parts, rest) <- result.map(attribute_value(cursor.advance(rest)))
      #(Some(parts), rest)
    }
    _ -> Ok(#(None, rest))
  })
  let #(is_code, literal) = case parts {
    Some([Code(_)]) -> #(True, None)
    Some([Literal(text)]) -> #(False, Some(text))
    _ -> #(False, None)
  }
  let foreign = case tag.is_html {
    True ->
      other_syntax.attribute_error(tag.name, name, is_code)
      |> result.map_error(cursor.error(cur, _))
    False -> Ok(Nil)
  }
  let warning = case tag.is_html {
    True -> other_syntax.attribute_warning(tag.name, name, literal)
    False -> Error(Nil)
  }
  let rest = case warning {
    Ok(message) -> cursor.warn(rest, cur, message)
    Error(Nil) -> rest
  }
  case
    result.try(foreign, fn(_) { typed_attribute(cur, name, parts, is_quoted) })
  {
    Ok(attribute) -> Ok(#(Some(attribute), rest))
    Error(error) -> {
      use rest <- result.map(cursor.report(rest, error))
      #(None, rest)
    }
  }
}

/// Finds the type of an attribute from its name.
fn typed_attribute(
  cur: Cursor,
  name: String,
  parts: Option(List(Part)),
  is_quoted: Bool,
) -> Result(Attribute, Diagnostic) {
  case name, parts {
    "on:" <> event, Some([Code(handler)]) if event != "" ->
      event_attribute(cur, event, Some(handler))
    "on:" <> event, None if event != "" -> event_attribute(cur, event, None)
    "on:" <> _, _ -> Error(no_handler(cur, parts))
    "style:" <> property, Some(parts) if property != "" ->
      Ok(StyleOf(property, parts))
    "style:" <> _, _ ->
      Error(cursor.error(
        cur,
        "A style property needs a value, for example style:width=\"{percent}%\".",
      ))
    "class:" <> class, Some([Code(condition)]) if class != "" ->
      Ok(ClassIf(class, condition))
    "class:" <> _, _ ->
      Error(cursor.error(
        cur,
        "A conditional class needs a Bool in braces, for example class:active={model.active}.",
      ))
    // In quotes, the expression of an ARIA attribute is always a `String`.
    // The empty text keeps `"{code}"` different from `{code}`.
    "aria-" <> _, Some([Code(_)] as parts) if is_quoted ->
      Ok(Value(name, [Literal(""), ..parts]))
    _, Some(parts) -> Ok(Value(name, parts))
    _, None -> Ok(Flag(name))
  }
}

fn no_handler(cur: Cursor, value: Option(a)) -> Diagnostic {
  let hint = case value {
    Some(_) -> ""
    None ->
      " gleamfc does not pass the event to the parent, so give this component an argument for the message."
  }
  cursor.error(
    cur,
    "An event handler needs a Gleam expression in braces, for example on:click={Clicked}."
      <> hint,
  )
}

/// Splits the modifiers from an event name, as in `input.debounce(300)`.
fn event_attribute(
  cur: Cursor,
  name: String,
  handler: Option(String),
) -> Result(Attribute, Diagnostic) {
  let #(name, words) = case string.split(name, ".") {
    [name, ..words] -> #(name, words)
    [] -> #(name, [])
  }
  use modifiers <- result.try(
    list.try_map(words, fn(word) {
      result.replace_error(
        modifier(word),
        cursor.error(
          cur,
          "Unknown event modifier: "
            <> word
            <> ". Use prevent_default, stop_propagation, debounce(300), throttle(300), or decode. The number is the time in milliseconds.",
        ),
      )
    }),
  )
  // Without a handler, there is no message to delay.
  let is_complete =
    modifiers != []
    && list.all(modifiers, fn(modifier) {
      modifier == PreventDefault || modifier == StopPropagation
    })
  let problem =
    option.map(handler, handler_problem(name, modifiers, _))
    |> option.unwrap(Ok(Nil))
  case handler, is_complete, problem {
    None, False, _ -> Error(no_handler(cur, None))
    _, _, Error(message) -> Error(cursor.error(cur, message))
    _, _, Ok(Nil) -> Ok(Event(name, modifiers, handler))
  }
}

/// The events that always give a value to the handler. For all other events,
/// the handler is a message.
pub const value_events = [
  "input",
  "change",
  "check",
  "keydown",
  "keyup",
  "keypress",
]

/// Finds a handler that cannot be correct for its event.
fn handler_problem(
  name: String,
  modifiers: List(Modifier),
  code: String,
) -> Result(Nil, String) {
  let on = "on:" <> name
  let is_message =
    !list.contains(modifiers, Decode) && !list.contains(value_events, name)
  let is_decoder =
    string.starts_with(code, "decode.") || string.starts_with(code, "use ")
  let is_function = takes_value(code)
  let is_empty_function =
    string.starts_with(code, "fn()") || string.starts_with(code, "fn ()")
  case is_message, name {
    False, _ -> Ok(Nil)
    True, _ if is_decoder ->
      Error(
        on
        <> " takes a message. For a decoder, write "
        <> on
        <> ".decode={decoder}.",
      )
    True, "submit" if is_empty_function ->
      Error(
        "on:submit takes a message, for example on:submit={Saved}. To get the fields of the form, write on:submit={Sent(_)}.",
      )
    True, "submit" -> Ok(Nil)
    True, _ if is_function ->
      Error(
        on
        <> " takes a message, not a function. Write the message only, for example "
        <> on
        <> "={Clicked}. To read data from the event, write "
        <> on
        <> ".decode={decoder}.",
      )
    True, _ -> Ok(Nil)
  }
}

/// True if the code is a function that is written there: `fn(a) { ... }`, or
/// a call with `_` as an argument, for example `Sent(_)` or `sent(form)(_)`.
/// gleamfc does not know the types, so a name such as `Sent` is not a function
/// here.
pub fn takes_value(code: String) -> Bool {
  let #(callee, arguments) = last_call(text.graphemes(code), 0, [], [])
  let is_name =
    string.split(callee, ".")
    |> list.all(fn(part) { text.is_name(string.lowercase(part)) })
  let is_hole = fn(argument) {
    let argument = string.trim(argument)
    argument == "_"
    || case string.split_once(argument, ":") {
      Ok(#(_, value)) -> string.trim(value) == "_"
      Error(Nil) -> False
    }
  }
  let is_capture =
    is_name
    && string.ends_with(code, ")")
    && list.any(text.split_top_level(arguments, ","), is_hole)
  is_capture
  || string.starts_with(code, "fn(")
  || string.starts_with(code, "fn (")
}

/// Reads code such as `a.b(c)(d)`. The result is the text that is not in
/// parentheses, `a.b`, and the arguments of the last call, `d`.
fn last_call(
  chars: List(String),
  depth: Int,
  callee: List(String),
  arguments: List(String),
) -> #(String, String) {
  let join = fn(chars) { string.concat(list.reverse(chars)) }
  case chars, depth {
    [], _ -> #(join(callee), join(arguments))
    ["(", ..rest], 0 -> last_call(rest, 1, callee, [])
    [")", ..rest], 1 -> last_call(rest, 0, callee, arguments)
    [char, ..rest], 0 -> last_call(rest, 0, [char, ..callee], arguments)
    ["\"", ..rest], _ -> {
      let #(arguments, rest) = text.take_string(rest, "\"", ["\"", ..arguments])
      last_call(rest, depth, callee, arguments)
    }
    [char, ..rest], _ -> {
      let depth = case char {
        "(" | "[" | "{" -> depth + 1
        ")" | "]" | "}" -> depth - 1
        _ -> depth
      }
      last_call(rest, depth, callee, [char, ..arguments])
    }
  }
}

fn modifier(word: String) -> Result(Modifier, Nil) {
  case word {
    "prevent_default" -> Ok(PreventDefault)
    "stop_propagation" -> Ok(StopPropagation)
    "decode" -> Ok(Decode)
    "debounce(" <> rest -> milliseconds(rest) |> result.map(Debounce)
    "throttle(" <> rest -> milliseconds(rest) |> result.map(Throttle)
    _ -> Error(Nil)
  }
}

/// Reads the number in `300)`.
fn milliseconds(text: String) -> Result(Int, Nil) {
  let number = string.drop_end(text, 1)
  use <- bool.guard(text != number <> ")", Error(Nil))
  use delay <- result.try(int.parse(number))
  case delay >= 0 {
    True -> Ok(delay)
    False -> Error(Nil)
  }
}

/// Reads `{code}` in a tag. For a control block, the error is `message`.
fn attribute_expression(
  cur: Cursor,
  message: String,
) -> Result(#(String, Cursor), Diagnostic) {
  let names = ["if", "each", "case", "key", "slot", "view"]
  let tags =
    list.flat_map(names, fn(name) { ["{#" <> name, "{/" <> name] })
    |> list.append(["{:", "{@"])
  case first_prefix(cur, tags) {
    "" -> expression(cur)
    _ -> Error(cursor.error(cur, message))
  }
}

fn is_attribute_char(char: String) -> Bool {
  !cursor.is_space(char)
  && !list.contains(["=", ">", "/", "{", "}", "\"", "'", "<"], char)
}

const no_quotes = "Put the attribute value in quotes or braces."

const no_end_quote = "This value has no closing quote."

const block_in_value =
  "A control block is not permitted in a value. Put {#if} around the full attribute, or use a case expression or class:name={condition}."

fn attribute_value(cur: Cursor) -> Result(#(List(Part), Cursor), Diagnostic) {
  case cursor.peek(cur) {
    Ok("{") -> {
      use #(code, rest) <- result.try(attribute_expression(cur, block_in_value))
      Ok(#([Code(code)], rest))
    }
    Ok("\"" as quote) | Ok("'" as quote) ->
      quoted_parts(cursor.advance(cur), cur, quote, cursor.advance(cur), [], [])
    _ -> {
      let error = cursor.error(cur, no_quotes)
      let #(word, rest) = cursor.take_while(cur, is_attribute_char)
      let is_complete = case cursor.peek(rest) {
        Ok(">") -> True
        Ok("/") -> cursor.starts_with(rest, "/>")
        Ok("{") -> first_prefix(rest, ["{/if", "{:else"]) != ""
        Ok(char) -> cursor.is_space(char)
        Error(Nil) -> False
      }
      use <- bool.guard(word == "" || !is_complete, Error(error))
      use rest <- result.map(cursor.report(rest, error))
      #([Literal(word)], rest)
    }
  }
}

/// Reads the parts of a quoted value up to the closing quote. `literal` has
/// the static characters since `from`, in reverse order.
fn quoted_parts(
  cur: Cursor,
  start: Cursor,
  quote: String,
  from: Cursor,
  literal: List(String),
  parts: List(Part),
) -> Result(#(List(Part), Cursor), Diagnostic) {
  let flush = fn() {
    case literal {
      [] -> Ok(#(parts, cur))
      _ -> {
        let content = string.concat(list.reverse(literal))
        use #(content, cur) <- result.map(decode_entities(from, content, cur))
        #([Literal(content), ..parts], cur)
      }
    }
  }
  case cursor.peek(cur) {
    Error(Nil) -> open_value(start)
    Ok(char) if char == quote -> {
      let end = cursor.advance(cur)
      use <- bool.lazy_guard(is_next_quote(literal, parts, end), fn() {
        open_value(start)
      })
      use #(parts, cur) <- result.map(flush())
      #(list.reverse(parts), cursor.advance(cur))
    }
    Ok("{") -> {
      let found = attribute_expression(cur, block_in_value)
      use <- bool.lazy_guard(
        result.is_error(found)
          && { has_tag_end(literal, parts) || is_before_value(cur, quote) },
        fn() { open_value(start) },
      )
      use #(parts, cur) <- result.try(flush())
      use #(code, rest) <- result.try(attribute_expression(cur, block_in_value))
      quoted_parts(rest, start, quote, rest, [], [Code(code), ..parts])
    }
    Ok(char) ->
      quoted_parts(
        cursor.advance(cur),
        start,
        quote,
        from,
        [char, ..literal],
        parts,
      )
  }
}

/// Reports a value with no closing quote. A tolerant parser goes on after the
/// first word of the value, because the rest can have other attributes or the
/// end of the tag.
fn open_value(start: Cursor) -> Result(#(List(Part), Cursor), Diagnostic) {
  let error = cursor.error(start, no_end_quote)
  let #(word, rest) = first_word(cursor.advance(start), [])
  use rest <- result.map(cursor.report(rest, error))
  #([Literal(word)], rest)
}

fn first_word(cur: Cursor, taken: List(String)) -> #(String, Cursor) {
  let is_end = case cur.chars {
    [] | [">", ..] | ["/", ">", ..] -> True
    [char, ..] -> cursor.is_space(char)
  }
  case is_end, cursor.peek(cur) {
    False, Ok(char) -> first_word(cursor.advance(cur), [char, ..taken])
    _, _ -> #(string.concat(list.reverse(taken)), cur)
  }
}

/// True if the closing quote of a value is the first quote of a later value, as
/// the second quote in `title="a class="b"`. `end` is the cursor after it.
fn is_next_quote(
  literal: List(String),
  parts: List(Part),
  end: Cursor,
) -> Bool {
  let is_joined = case end.chars {
    ["/", ">", ..] -> False
    ["{", ..] | ["\"", ..] | ["/", ..] -> True
    [char, ..] -> is_attribute_char(char)
    [] -> False
  }
  let has_more =
    list.any(literal, cursor.is_space) || has_tag_end(literal, parts)
  list.first(literal) == Ok("=") && is_joined && has_more
}

/// True if the next quote is the first quote of a value.
fn is_before_value(cur: Cursor, quote: String) -> Bool {
  let #(text, _) = cursor.take_while(cur, fn(char) { char != quote })
  string.ends_with(text, "=")
}

/// True if a value has the end of a tag. A `>` with a space on each side is
/// usually text.
fn has_tag_end(literal: List(String), parts: List(Part)) -> Bool {
  let has = fn(text) { string.replace(text, " > ", "") |> string.contains(">") }
  has(string.concat(list.reverse(literal)))
  || list.any(parts, fn(part) {
    case part {
      Literal(text) -> has(text)
      Code(_) -> False
    }
  })
}

// BRACES ----------------------------------------------------------------------

/// Reads `{code}` at the cursor. The code must not be empty.
fn expression(cur: Cursor) -> Result(#(String, Cursor), Diagnostic) {
  tagged_expression(cur, "{")
}

/// Reads `prefix code}` at the cursor, for example `{#if code}`.
fn tagged_expression(
  cur: Cursor,
  prefix: String,
) -> Result(#(String, Cursor), Diagnostic) {
  let start = cursor.skip(cur, prefix)
  let found = cursor.take_expression(start)
  case cursor.open_string(start, result.is_error(found)), found {
    Ok(quote), _ -> open_string(start, quote)
    _, Error(Nil) -> Error(cursor.error(cur, "This { has no matching }."))
    _, Ok(#("", rest)) -> {
      let message = "Expected a Gleam expression in the braces."
      use rest <- result.map(cursor.report(rest, cursor.error(cur, message)))
      #("", rest)
    }
    _, Ok(#(code, rest)) -> {
      use rest <- result.map(check_complete(start, code, rest))
      #(code, rest)
    }
  }
}

/// Reports code that is not complete. `start` is the cursor before the code.
fn check_complete(
  start: Cursor,
  code: String,
  rest: Cursor,
) -> Result(Cursor, Diagnostic) {
  case unfinished.problem(code) {
    Error(Nil) -> Ok(rest)
    Ok(#(message, count)) -> {
      let place = cursor.drop(cursor.skip_space(start), count)
      cursor.report(rest, cursor.error(place, message))
    }
  }
}

/// Reads the condition of an `{#if}`.
fn if_condition(
  cur: Cursor,
  prefix: String,
) -> Result(#(String, Cursor), Diagnostic) {
  use #(condition, rest) <- result.try(tagged_expression(cur, prefix))
  use rest <- result.map(check_condition(cur, condition, rest))
  #(condition, rest)
}

/// Reports a wrong condition. Without this check, Gleam reports generated code
/// that the user did not write.
fn check_condition(
  start: Cursor,
  condition: String,
  rest: Cursor,
) -> Result(Cursor, Diagnostic) {
  case condition_error(condition) {
    Ok(message) -> cursor.report(rest, cursor.error(start, message))
    Error(Nil) -> Ok(rest)
  }
}

/// The message for a condition that is not correct.
fn condition_error(code: String) -> Result(String, Nil) {
  // The text of a comment is not code.
  use <- bool.guard(string.contains(code, "//"), Error(Nil))
  use <- bool.guard(
    string.ends_with(code, " is") && ends_value(string.drop_end(code, 3)),
    Ok("There is no pattern after is. Write {#if value is Some(name)}."),
  )
  case condition(code), text.split_top_level(code, " = ") {
    Matches(subject, pattern), _ -> pattern_error(subject, pattern)
    _, [before, value] -> {
      let pattern = case string.trim(before) {
        "let assert " <> pattern | "let " <> pattern -> pattern
        pattern -> pattern
      }
      case pattern == string.trim(before) && !has_upper_start(pattern) {
        True ->
          Ok("A condition must be a Bool. To compare two values, write ==.")
        False ->
          Ok(
            "To match a pattern in a condition, write {#if "
            <> string.trim(value)
            <> " is "
            <> string.trim(pattern)
            <> "}.",
          )
      }
    }
    _, _ -> other_syntax.condition(code)
  }
}

fn pattern_error(subject: String, pattern: String) -> Result(String, Nil) {
  let #(start, guard) = case text.split_top_level(pattern, " if ") {
    [start] -> #(start, "")
    [start, ..rest] -> #(start, " if " <> string.join(rest, " if "))
    [] -> #(pattern, "")
  }
  let has_operator = fn(code) {
    list.any(["&&", "||"], fn(operator) {
      list.length(text.split_top_level(code, operator)) > 1
    })
  }
  use <- bool.guard(
    has_operator(subject) || has_operator(start),
    Ok(
      "Only one value can be before is, and only its pattern after it. Write another test after the pattern with if, for example {#if user is Some(name) if is_open}.",
    ),
  )
  case text.is_name(start) || start == "_", guard {
    True, "" ->
      Ok(
        "The pattern "
        <> start
        <> " matches each value. To compare two values, write ==.",
      )
    _, _ -> Error(Nil)
  }
}

/// True if the code can end a value. Thus, the word after it is not a name.
fn ends_value(code: String) -> Bool {
  let code = string.trim(code)
  let is_word_end = case string.last(code) {
    Ok(char) -> is_word_char(char) || string.contains(")]}\"", char)
    Error(Nil) -> False
  }
  is_word_end && code != "case"
}

fn starts_pattern(code: String) -> Bool {
  case string.first(string.trim_start(code)) {
    Ok(char) -> is_word_char(char) || string.contains("#[<-\"", char)
    Error(Nil) -> False
  }
}

fn is_word_char(char: String) -> Bool {
  text.is_name_char(string.lowercase(char))
}

fn has_upper_start(code: String) -> Bool {
  case string.first(code) {
    Ok(char) -> string.lowercase(char) != char
    Error(Nil) -> False
  }
}

/// Reports a string with no closing quote in the expression at `start`. A
/// tolerant parser goes on after the first `}` that can end the expression.
fn open_string(
  start: Cursor,
  quote: Cursor,
) -> Result(#(String, Cursor), Diagnostic) {
  let error = cursor.error(quote, "This string has no closing quote.")
  let first = cursor.advance(quote)
  use end <- result.try(end_in_line(first) |> result.replace_error(error))
  use rest <- result.map(cursor.report(cursor.advance(end), error))
  // With an empty string at the quote, the text after it is code again.
  let code =
    cursor.text_between(start, quote)
    <> "\"\""
    <> cursor.text_between(first, end)
  #(string.trim(code), rest)
}

fn end_in_line(cur: Cursor) -> Result(Cursor, Nil) {
  case cur.chars {
    [] | ["\n", ..] -> Error(Nil)
    ["}"] -> Ok(cur)
    ["}", after, ..] ->
      case cursor.is_space(after) || string.contains("<>/{'\"", after) {
        True -> Ok(cur)
        False -> end_in_line(cursor.advance(cur))
      }
    _ -> end_in_line(cursor.advance(cur))
  }
}

/// Reads a block, a render tag, or an expression at `{`. The code `{#(` is
/// an expression that starts with a tuple.
fn brace(cur: Cursor, context: Context) -> Result(#(Node, Cursor), Diagnostic) {
  use <- bool.lazy_guard(cursor.starts_with(cur, "{/*"), fn() {
    let error = cursor.error(cur, other_syntax.comment)
    let rest = case cursor.take_until(cur, "*/}") {
      Ok(#(_, rest)) -> cursor.skip(rest, "*/}")
      Error(Nil) -> cursor.advance(cur)
    }
    use rest <- result.map(cursor.report(rest, error))
    #(Text(""), rest)
  })
  let is_tag =
    cursor.starts_with(cur, "{@")
    || cursor.starts_with(cur, "{#")
    && !cursor.starts_with(cur, "{#(")
  let word = tag_word(cur, "{#")
  let at_word = tag_word(cur, "{@")
  use cur <- result.try(case is_tag {
    True -> check_text_only(cur, context, cur)
    False -> Ok(cur)
  })
  let is_known = list.contains(["if", "each", "case", "key", "slot"], _)
  let wrong_word = case is_known(at_word) {
    True -> at_word
    False -> plain_block(cur)
  }
  use <- bool.lazy_guard(wrong_word != "", fn() {
    wrong_block(cur, wrong_word, context)
  })
  case is_tag, cursor.starts_with(cur, "{#"), is_known(word) {
    True, True, True -> block(cur, word, context)
    True, True, _ ->
      wrong_tag(
        cur,
        other_syntax.block(word)
          |> result.unwrap(
            "Unknown block. Use {#if}, {#each}, {#case}, {#key}, {#slot}, or {#view}.",
          ),
      )
    True, False, _ if at_word == "render" -> {
      use #(code, rest) <- result.map(tagged_expression(cur, "{@render"))
      #(Render(code), rest)
    }
    True, False, _ ->
      wrong_tag(
        cur,
        other_syntax.block(at_word)
          |> result.unwrap(
            "Unknown tag. Use {@render element} or {@let name = value}.",
          ),
      )
    False, _, _ -> {
      use cur <- result.try(check_text(cur, context, cur))
      use #(code, rest) <- result.try(expression(cur))
      use rest <- result.map(
        checked(rest, case plain_tag(code) {
          Ok(message) -> Error(cursor.error(cur, message))
          Error(Nil) -> Ok(Nil)
        }),
      )
      #(Expression(code), rest)
    }
  }
}

fn block(
  cur: Cursor,
  word: String,
  context: Context,
) -> Result(#(Node, Cursor), Diagnostic) {
  case word {
    "if" -> if_block(cur, context)
    "each" -> each_block(cur, context)
    "case" -> case_block(cur, context)
    "key" -> key_block(cur, context)
    _ -> slot_block(cur, context)
  }
}

/// Reports a block with a wrong sign or no sign, for example `{if a}`. A
/// tolerant parser then reads it as `{#if a}`. If not, its `{/if}` closes the
/// block around it, and correct code after it looks wrong.
fn wrong_block(
  cur: Cursor,
  word: String,
  context: Context,
) -> Result(#(Node, Cursor), Diagnostic) {
  let message = other_syntax.block(word) |> result.unwrap("")
  use cur <- result.try(cursor.report(cur, cursor.error(cur, message)))
  block(cursor.with_block_sign(cur), word, context)
}

/// Reports a wrong tag. A tolerant parser goes on after its `}`.
fn wrong_tag(
  cur: Cursor,
  message: String,
) -> Result(#(Node, Cursor), Diagnostic) {
  let error = cursor.error(cur, message)
  case cursor.take_expression(cursor.advance(cur)) {
    Error(Nil) -> Error(error)
    Ok(#(code, rest)) -> {
      use rest <- result.map(cursor.report(rest, error))
      #(Expression(code), rest)
    }
  }
}

/// The word of a block with no sign, for example `if` in `{if a}`. If there is
/// no such block at the cursor, the result is empty.
fn plain_block(cur: Cursor) -> String {
  let word = tag_word(cur, "{")
  let is_block = list.contains(["if", "each", "key", "slot"], word)
  use <- bool.guard(!is_block, "")
  let code =
    cursor.take_expression(cursor.advance(cur)) |> result.map(pair.first)
  case result.try(code, plain_tag) {
    Ok(_) -> word
    Error(Nil) -> ""
  }
}

/// Finds a tag with no sign, for example `{else}` or `{each items as item}`.
/// `if` and `else` are not names in Gleam. The other words can be names, but
/// no Gleam expression has two names with only a space between them.
fn plain_tag(code: String) -> Result(String, Nil) {
  let #(word, rest) = string.split_once(code, " ") |> result.unwrap(#(code, ""))
  let has_name =
    string.first(string.trim_start(rest))
    |> result.map(fn(char) {
      char == "_" || text.is_name(string.lowercase(char))
    })
    |> result.unwrap(False)
  case word {
    "if" | "else" -> other_syntax.block(word)
    "case" | "let" -> Error(Nil)
    _ if has_name -> other_syntax.block(word)
    "each" ->
      case string.contains(rest, " as ") {
        True -> other_syntax.block(word)
        False -> Error(Nil)
      }
    _ -> Error(Nil)
  }
}

/// The word after `prefix`, for example `if` in `{#if a}`. It is empty if the
/// cursor is not on the prefix.
fn tag_word(cur: Cursor, prefix: String) -> String {
  case cursor.starts_with(cur, prefix) {
    True -> cursor.take_while(cursor.skip(cur, prefix), is_tag_char).0
    False -> ""
  }
}

/// Reads `{@let pattern = expression}`. `found` has the nodes before it.
fn let_tag(
  cur: Cursor,
  context: Context,
  found: List(Node),
) -> Result(#(Node, Cursor), Diagnostic) {
  use #(code, rest) <- result.try(tagged_expression(cur, "{@let"))
  let is_binding = case text.split_top_level(code, "=") {
    [pattern, value, ..] ->
      string.trim(pattern) != "" && string.trim(value) != ""
    _ -> False
  }
  let is_late = context.continues || has_content(found)
  let start = open_start(context)
  let error = cursor.error(cur, _)
  use rest <- result.map(case is_binding, context.in_call, is_late {
    False, _, _ -> cursor.report(rest, error("Expected {@let name = value}."))
    _, True, _ ->
      cursor.report(
        rest,
        error(
          "A {@let} is not permitted directly in a component call. Put it in a {#slot} or in the element around the call.",
        ),
      )
    _, _, True ->
      cursor.report_result(
        rest,
        start,
        error(
          "Put {@let} before all other content of its element or block. The name is valid only there.",
        ),
      )
    True, False, False -> Ok(rest)
  })
  // The white space after the tag is not text of the view.
  let rest = case context.preserve, cursor.peek(rest) {
    False, _ -> cursor.skip_space(rest)
    True, Ok("\n") -> cursor.advance(rest)
    True, _ -> rest
  }
  #(Let(code), rest)
}

/// Returns the first prefix in `prefixes` that the text at the cursor starts
/// with, or an empty string.
fn first_prefix(cur: Cursor, prefixes: List(String)) -> String {
  list.find(prefixes, cursor.starts_with(cur, _)) |> result.unwrap("")
}

/// The thing that stopped a list of nodes.
type Closer {
  EndOfInput
  CloseTag(name: String)
  /// `{:else}`.
  Else
  /// `{:else if condition}`.
  ElseIf(condition: String)
  /// `{:is pattern}`.
  Is(pattern: String)
  /// Another `{:text}`. It is always an error.
  Branch(text: String)
  /// `{/text}`, for example `{/if}`.
  End(text: String)
}

fn closer(cur: Cursor) -> Result(#(Closer, Cursor), Diagnostic) {
  case first_prefix(cur, ["{:", "{/", "</"]) {
    "{:" -> {
      use #(code, rest) <- result.try(tagged_expression(cur, "{:"))
      let tag = branch_tag(code)
      use rest <- result.map(case tag {
        ElseIf(condition) -> check_condition(cur, condition, rest)
        _ -> Ok(rest)
      })
      #(tag, rest)
    }
    "{/" -> {
      use #(code, rest) <- result.map(tagged_expression(cur, "{/"))
      #(End(code), rest)
    }
    "</" -> {
      let #(name, rest) = cursor.take_while(cursor.skip(cur, "</"), is_tag_char)
      Ok(#(CloseTag(name), rest))
    }
    _ -> Ok(#(EndOfInput, cur))
  }
}

fn branch_tag(code: String) -> Closer {
  case code, after_word(code, "is"), after_word(code, "else") {
    "else", _, _ -> Else
    _, Some(pattern), _ -> Is(pattern)
    _, _, Some(rest) ->
      case after_word(rest, "if") {
        Some(condition) -> ElseIf(condition)
        None -> Branch(code)
      }
    _, _, _ -> Branch(code)
  }
}

/// The code after `word` and white space, if `code` starts with them.
fn after_word(code: String, word: String) -> Option(String) {
  let rest = text.drop_start(code, string.length(word))
  let trimmed = string.trim_start(rest)
  case string.starts_with(code, word) && rest != trimmed {
    True -> Some(trimmed)
    False -> None
  }
}

fn if_block(
  start: Cursor,
  context: Context,
) -> Result(#(Node, Cursor), Diagnostic) {
  let context = inside_block(context, start, "if")
  use #(condition, rest) <- result.try(if_condition(start, "{#if"))
  use #(children, rest) <- result.try(branch(rest, context))
  if_branches(start, rest, context, [#(condition, children)])
}

fn if_branches(
  start: Cursor,
  cur: Cursor,
  context: Context,
  branches: List(#(String, List(Node))),
) -> Result(#(Node, Cursor), Diagnostic) {
  use #(stop, rest) <- result.try(closer(cur))
  case stop {
    ElseIf(condition) -> {
      use #(children, rest) <- result.try(branch(rest, context))
      if_branches(start, rest, context, [#(condition, children), ..branches])
    }
    Else -> {
      use #(otherwise, rest) <- result.try(branch(rest, context))
      use rest <- result.map(expect_end(start, rest, "if"))
      #(If(list.reverse(branches), otherwise), rest)
    }
    End("if") -> Ok(#(If(list.reverse(branches), []), rest))
    _ -> {
      let expected = "{:else}, {:else if ...}, or {/if}"
      use rest <- result.map(not_closed(start, cur, expected, "if"))
      #(If(list.reverse(branches), []), rest)
    }
  }
}

fn each_block(
  start: Cursor,
  context: Context,
) -> Result(#(Node, Cursor), Diagnostic) {
  let context = inside_block(context, start, "each")
  use #(header, rest) <- result.try(tagged_expression(start, "{#each"))
  use #(items, binding, rest) <- result.try(
    case text.split_top_level(header, " as ") {
      [items, first, ..more] ->
        Ok(#(items, string.join([first, ..more], " as "), rest))
      _ -> {
        let error =
          cursor.error(
            start,
            "Expected {#each items as item} or {#each items as item, index}.",
          )
        let place = #(start.line, start.column)
        use rest <- result.map(cursor.report_result(rest, place, error))
        #(header, "_", rest)
      }
    },
  )
  use #(binding, key, rest) <- result.try(each_key(start, binding, rest))
  let #(pattern, index) = case
    list.reverse(text.split_top_level(binding, ","))
  {
    [last, _, ..] as parts ->
      case text.is_name(string.trim(last)) {
        True -> #(
          parts |> list.drop(1) |> list.reverse |> string.join(","),
          Some(string.trim(last)),
        )
        False -> #(binding, None)
      }
    _ -> #(binding, None)
  }
  use #(body, rest) <- result.try(branch(rest, context))
  use #(stop, after) <- result.try(closer(rest))
  use #(otherwise, rest) <- result.try(case stop {
    Else -> {
      use #(otherwise, rest) <- result.try(branch(after, context))
      use rest <- result.map(expect_end(start, rest, "each"))
      #(otherwise, rest)
    }
    End("each") -> Ok(#([], after))
    _ -> {
      use rest <- result.map(not_closed(
        start,
        rest,
        "{:else} or {/each}",
        "each",
      ))
      #([], rest)
    }
  })
  let items = string.trim(items)
  let pattern = string.trim(pattern)
  Ok(#(Each(items:, pattern:, index:, key:, body:, otherwise:), rest))
}

/// Splits the key from the end of an `{#each}` binding, as in
/// `item, index (item.id)`. A space must come before the open parenthesis,
/// so a pattern such as `#(a, b)` is not a key.
fn each_key(
  start: Cursor,
  binding: String,
  rest: Cursor,
) -> Result(#(String, Option(String), Cursor), Diagnostic) {
  case list.reverse(text.split_top_level(binding, " (")) {
    [last, _, ..] as parts ->
      case string.ends_with(string.trim_end(last), ")") {
        False -> Ok(#(binding, None, rest))
        True -> {
          let key = string.drop_end(string.trim_end(last), 1) |> string.trim
          let pattern =
            parts |> list.drop(1) |> list.reverse |> string.join(" (")
          case key {
            "" -> {
              let error = cursor.error(start, "The key of {#each} is empty.")
              use rest <- result.map(cursor.report(rest, error))
              #(pattern, None, rest)
            }
            _ -> Ok(#(pattern, Some(key), rest))
          }
        }
      }
    _ -> Ok(#(binding, None, rest))
  }
}

fn case_block(
  start: Cursor,
  context: Context,
) -> Result(#(Node, Cursor), Diagnostic) {
  let context = inside_block(context, start, "case")
  use #(subject, rest) <- result.try(tagged_expression(start, "{#case"))
  let rest = cursor.skip_space(rest)
  use #(stop, _) <- result.try(closer(rest))
  case stop {
    Is(_) -> case_clauses(start, rest, context, subject, [])
    _ -> {
      let error = cursor.error(rest, "Expected a {:is pattern} clause here.")
      use rest <- result.try(cursor.report(rest, error))
      use #(_, rest) <- result.try(branch(rest, context))
      case_clauses(start, rest, context, subject, [])
    }
  }
}

fn case_clauses(
  start: Cursor,
  cur: Cursor,
  context: Context,
  subject: String,
  clauses: List(#(String, List(Node))),
) -> Result(#(Node, Cursor), Diagnostic) {
  use #(stop, rest) <- result.try(closer(cur))
  case stop {
    Is(pattern) -> {
      use #(children, rest) <- result.try(branch(rest, context))
      case_clauses(start, rest, context, subject, [
        #(pattern, children),
        ..clauses
      ])
    }
    End("case") -> Ok(#(Case(subject, list.reverse(clauses)), rest))
    _ -> {
      let expected = "{:is pattern} or {/case}"
      use rest <- result.map(not_closed(start, cur, expected, "case"))
      #(Case(subject, list.reverse(clauses)), rest)
    }
  }
}

fn key_block(
  start: Cursor,
  context: Context,
) -> Result(#(Node, Cursor), Diagnostic) {
  let context = inside_block(context, start, "key")
  use #(value, rest) <- result.try(tagged_expression(start, "{#key"))
  use #(body, rest) <- result.try(branch(rest, context))
  use rest <- result.map(expect_end(start, rest, "key"))
  #(Key(value:, body:), rest)
}

/// Reads `{#slot name}` or `{#slot name as parameter, parameter}`.
fn slot_block(
  start: Cursor,
  context: Context,
) -> Result(#(Node, Cursor), Diagnostic) {
  let around = open_start(context)
  use start <- result.try(case context.in_call {
    True -> Ok(start)
    False ->
      cursor.report_result(
        start,
        around,
        cursor.error(
          start,
          "A {#slot} must be directly in a component call, for example in <panel.view>.",
        ),
      )
  })
  let context = inside_block(context, start, "slot")
  let header = cursor.take_expression(cursor.skip(start, "{#slot"))
  use #(header, rest) <- result.try(case header {
    // The check of the name reports a slot with no name.
    Ok(#("", _) as empty) -> Ok(empty)
    _ -> tagged_expression(start, "{#slot")
  })
  let #(name, parameters) = case text.split_top_level(header, " as ") {
    [name, ..parameters] -> #(
      string.trim(name),
      parameters
        |> list.flat_map(text.split_top_level(_, ","))
        |> list.map(string.trim),
    )
    [] -> #("", [])
  }
  let valid = case
    name,
    text.is_label(name) && list.all(parameters, text.is_label)
  {
    "children", _ ->
      Error(
        "Write the children directly in the component call, not in a {#slot}.",
      )
    _, False ->
      Error("Expected {#slot name} or {#slot name as parameter, parameter}.")
    _, True -> Ok(Nil)
  }
  use rest <- result.try(checked(
    rest,
    result.map_error(valid, cursor.error(start, _)),
  ))
  use #(body, rest) <- result.try(branch(rest, Context(..context, parents: [])))
  use rest <- result.map(expect_end(start, rest, "slot"))
  #(Slot(name:, parameters:, body:), rest)
}

/// Reads `{#view name(argument: Type)}`. `top` is True at the top level.
fn view_block(
  start: Cursor,
  context: Context,
  top: Bool,
) -> Result(#(Node, Cursor), Diagnostic) {
  let error = cursor.error(start, _)
  use <- bool.lazy_guard(!top, fn() {
    Error(error(
      "Put {#view} at the top level of the file, not in an element or a block.",
    ))
  })
  let header = cursor.take_expression(cursor.skip(start, "{#view"))
  use #(header, rest) <- result.try(case header {
    Ok(#("", _) as empty) -> Ok(empty)
    _ -> tagged_expression(start, "{#view")
  })
  let #(name, args) = view_header(header) |> result.unwrap(#("", ""))
  let has_upper_name = has_upper_start(string.trim(header))
  use rest <- result.try(
    checked(rest, case name {
      "" if has_upper_name ->
        Error(error(
          "The name of a {#view} must start with a lowercase letter, for example {#view row(item: Item)}.",
        ))
      "" ->
        Error(error(
          "Expected {#view name(argument: Type)}. With no arguments, write {#view name()}.",
        ))
      "view" | "element" ->
        Error(error(
          "A {#view} must not have the name " <> name <> ". gleamfc uses it.",
        ))
      _ -> Ok(Nil)
    }),
  )
  let inner = Context(..root, views: context.views)
  use #(body, rest) <- result.try(branch(
    rest,
    inside_block(inner, start, "view"),
  ))
  use rest <- result.map(expect_end(start, rest, "view"))
  let start = #(start.line, start.column)
  #(Define(name:, args:, body:, start:, end: #(rest.line, rest.column)), rest)
}

/// Splits the text after `{#view` into the name and the arguments.
pub fn view_header(header: String) -> Result(#(String, String), Nil) {
  let header = string.trim(header)
  use #(name, args) <- result.try(string.split_once(header, "("))
  let name = string.trim_end(name)
  let is_complete =
    text.is_label(name)
    && !string.starts_with(name, "_")
    && string.ends_with(args, ")")
  case is_complete {
    True -> Ok(#(name, string.drop_end(args, 1)))
    False -> Error(Nil)
  }
}

fn expect_end(
  start: Cursor,
  cur: Cursor,
  name: String,
) -> Result(Cursor, Diagnostic) {
  use #(stop, rest) <- result.try(closer(cur))
  case stop {
    End(text) if text == name -> Ok(rest)
    _ -> not_closed(start, cur, "{/" <> name <> "}", name)
  }
}

/// Reports a block with no end. A tolerant parser ends the block at `at`.
fn not_closed(
  start: Cursor,
  at: Cursor,
  expected: String,
  name: String,
) -> Result(Cursor, Diagnostic) {
  let error = block_error(start, at, expected, name)
  cursor.report_result(at, position(start), error)
}

fn block_error(
  start: Cursor,
  at: Cursor,
  expected: String,
  name: String,
) -> Diagnostic {
  cursor.error(
    at,
    "Expected "
      <> expected
      <> " to close the {#"
      <> name
      <> "} on line "
      <> int.to_string(start.line)
      <> ".",
  )
}
