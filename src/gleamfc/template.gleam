//// The markup parser. It changes the markup of a component file into a tree
//// of nodes. The code generator changes the tree into Gleam.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleamfc/cursor.{type Cursor}
import gleamfc/diagnostic.{type Diagnostic}
import gleamfc/text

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
  /// optional. A key makes a keyed list.
  Each(
    items: String,
    pattern: String,
    index: Option(String),
    key: Option(String),
    body: List(Node),
  )
  /// `{#case subject}` with its `{:is pattern}` clauses.
  Case(subject: String, clauses: List(#(String, List(Node))))
}

pub type Attribute {
  /// `name="text {code}"` or `name={code}`.
  Value(name: String, parts: List(Part))
  /// A boolean attribute with no value, for example `disabled`.
  Flag(name: String)
  /// `on:name={handler}`.
  Event(name: String, handler: String)
  /// `{expression}` in a tag: one Lustre `Attribute`.
  Spread(String)
}

pub type Part {
  Literal(String)
  Code(String)
}

/// Parses template text that has no top-level blocks. `line` and `column`
/// give the position of the text in the component file.
pub fn parse(
  source: String,
  line: Int,
  column: Int,
) -> Result(List(Node), Diagnostic) {
  let start = cursor.new(source, line, column)
  use #(nodes, rest) <- result.try(nodes(start, False))
  use Nil <- result.map(check_end(rest))
  nodes
}

/// Parses top-level markup of a component file. It stops at the end of the
/// input or at a top-level `<script>` or `<style>` block, which the cursor
/// stays on. A text node of one space at either edge is removed.
pub fn segment(cur: Cursor) -> Result(#(List(Node), Cursor), Diagnostic) {
  use #(nodes, rest) <- result.try(nodes_loop(cur, False, True, []))
  use Nil <- result.map(case is_block_start(rest) {
    True -> Ok(Nil)
    False -> check_end(rest)
  })
  #(trim_space_nodes(nodes), rest)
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
/// `{/`. The cursor stays on the closer. `preserve` keeps white space.
fn nodes(
  cur: Cursor,
  preserve: Bool,
) -> Result(#(List(Node), Cursor), Diagnostic) {
  nodes_loop(cur, preserve, False, [])
}

/// `top` is True only at the top level of a component file. There, a
/// `<script>` or `<style>` block also stops the list.
fn nodes_loop(
  cur: Cursor,
  preserve: Bool,
  top: Bool,
  found: List(Node),
) -> Result(#(List(Node), Cursor), Diagnostic) {
  let at_closer =
    cursor.is_end(cur)
    || cursor.starts_with(cur, "</")
    || cursor.starts_with(cur, "{:")
    || cursor.starts_with(cur, "{/")
    || top
    && is_block_start(cur)
  use <- bool.guard(at_closer, Ok(#(list.reverse(found), cur)))
  let parsed = case cursor.peek(cur) {
    Ok("<") ->
      case cursor.starts_with(cur, "<!--") {
        True -> comment(cur) |> result.map(fn(rest) { #(None, rest) })
        False -> element(cur, preserve) |> result.map(some_node)
      }
    Ok("{") -> brace(cur) |> result.map(some_node)
    _ -> Ok(static_text(cur, preserve))
  }
  use #(node, rest) <- result.try(parsed)
  case node {
    Some(node) -> nodes_loop(rest, preserve, top, [node, ..found])
    None -> nodes_loop(rest, preserve, top, found)
  }
}

/// Parses the children of a control block branch. A text node that is only
/// one space at the start or the end of the branch is removed.
fn branch(cur: Cursor) -> Result(#(List(Node), Cursor), Diagnostic) {
  use #(children, rest) <- result.map(nodes(cur, False))
  #(trim_space_nodes(children), rest)
}

fn trim_space_nodes(children: List(Node)) -> List(Node) {
  let is_space_node = fn(node) { node == Text(" ") }
  children
  |> list.drop_while(is_space_node)
  |> list.reverse
  |> list.drop_while(is_space_node)
  |> list.reverse
}

fn some_node(pair: #(Node, Cursor)) -> #(Option(Node), Cursor) {
  #(Some(pair.0), pair.1)
}

fn comment(cur: Cursor) -> Result(Cursor, Diagnostic) {
  case cursor.take_until(cur, "-->") {
    Ok(#(_, rest)) -> Ok(cursor.skip(rest, "-->"))
    Error(Nil) -> Error(cursor.error(cur, "This comment has no closing -->."))
  }
}

fn static_text(cur: Cursor, preserve: Bool) -> #(Option(Node), Cursor) {
  let #(raw, rest) = cursor.take_while(cur, fn(c) { c != "<" && c != "{" })
  let cleaned = case preserve {
    True -> raw
    False -> clean_space(raw)
  }
  case cleaned {
    "" -> #(None, rest)
    _ -> #(Some(Text(text.decode_entities(cleaned))), rest)
  }
}

/// Applies the white space rules of the spec to one text node.
pub fn clean_space(raw: String) -> String {
  let chars = string.to_graphemes(raw)
  let #(lead, chars) = list.split_while(chars, cursor.is_space)
  let #(trail, middle) =
    chars |> list.reverse |> list.split_while(cursor.is_space)
  let edge = fn(space: List(String)) {
    case space == [] || list.contains(space, "\n") {
      True -> ""
      False -> " "
    }
  }
  let middle = collapse(list.reverse(middle), False, [])
  case middle {
    "" -> edge(list.append(lead, trail))
    _ -> edge(lead) <> middle <> edge(list.reverse(trail))
  }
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

const void_elements = [
  "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta",
  "source", "track", "wbr",
]

fn element(
  start: Cursor,
  preserve: Bool,
) -> Result(#(Node, Cursor), Diagnostic) {
  let #(tag, after_tag) = cursor.take_while(cursor.advance(start), is_tag_char)
  use Nil <- result.try(check_tag(start, tag))
  use #(attributes, self_closing, rest) <- result.try(attributes(after_tag, []))
  use <- bool.lazy_guard(
    { tag == "script" || tag == "style" } && !self_closing,
    fn() { raw_text(start, tag, attributes, rest) },
  )
  let is_call = string.contains(tag, ".")
  use Nil <- result.try(check_call_attributes(start, tag, is_call, attributes))
  let no_children =
    self_closing || { !is_call && list.contains(void_elements, tag) }
  use #(children, rest) <- result.try(case no_children {
    True -> Ok(#([], rest))
    False ->
      children(start, tag, rest, preserve || tag == "pre" || tag == "textarea")
  })
  case is_call {
    True -> Ok(#(Call(tag, attributes, children), rest))
    False -> Ok(#(Element(tag, attributes, children), rest))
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
  preserve: Bool,
) -> Result(#(List(Node), Cursor), Diagnostic) {
  use #(children, rest) <- result.try(nodes(cur, preserve))
  let close = "</" <> tag <> ">"
  case cursor.starts_with(rest, close) {
    True -> Ok(#(children, cursor.skip(rest, close)))
    False ->
      Error(cursor.error(
        rest,
        "Expected "
          <> close
          <> " to close the <"
          <> tag
          <> "> on line "
          <> int.to_string(start.line)
          <> ".",
      ))
  }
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
      case first != string.lowercase(first) {
        True ->
          Error(cursor.error(
            start,
            "A tag name must not start with an uppercase letter. To call a component, write <module.view ... />.",
          ))
        False -> Ok(Nil)
      }
  }
}

fn check_call_attributes(
  start: Cursor,
  tag: String,
  is_call: Bool,
  attributes: List(Attribute),
) -> Result(Nil, Diagnostic) {
  let bad =
    list.any(attributes, fn(attribute) {
      case attribute {
        Event(..) | Spread(..) -> True
        Value(..) | Flag(..) -> False
      }
    })
  // A call to a function named `element` takes HTML-style attributes.
  let element_call = string.ends_with(tag, ".element")
  case is_call && bad && !element_call {
    True ->
      Error(cursor.error(
        start,
        "Event and spread attributes are not permitted on a component call. Pass the handler as an argument.",
      ))
    False -> Ok(Nil)
  }
}

// ATTRIBUTES ------------------------------------------------------------------

fn attributes(
  cur: Cursor,
  found: List(Attribute),
) -> Result(#(List(Attribute), Bool, Cursor), Diagnostic) {
  let cur = cursor.skip_space(cur)
  case cursor.peek(cur) {
    Error(Nil) -> Error(cursor.error(cur, "This tag has no closing >."))
    Ok(">") -> Ok(#(list.reverse(found), False, cursor.advance(cur)))
    Ok("/") ->
      case cursor.starts_with(cur, "/>") {
        True -> Ok(#(list.reverse(found), True, cursor.skip(cur, "/>")))
        False -> Error(cursor.error(cur, "Expected /> here."))
      }
    Ok("{") -> {
      use #(code, rest) <- result.try(expression(cur))
      attributes(rest, [Spread(code), ..found])
    }
    Ok(_) -> {
      use #(attribute, rest) <- result.try(attribute(cur))
      attributes(rest, [attribute, ..found])
    }
  }
}

fn attribute(cur: Cursor) -> Result(#(Attribute, Cursor), Diagnostic) {
  let #(name, rest) = cursor.take_while(cur, is_attribute_char)
  use <- bool.guard(
    name == "",
    Error(cursor.error(cur, "Expected an attribute name here.")),
  )
  let event = case name {
    "on:" <> event -> Some(event)
    _ -> None
  }
  case cursor.peek(rest), event {
    Ok("="), _ -> {
      use #(parts, rest) <- result.try(attribute_value(cursor.advance(rest)))
      case event, parts {
        None, _ -> Ok(#(Value(name, parts), rest))
        Some(event), [Code(handler)] -> Ok(#(Event(event, handler), rest))
        Some(_), _ -> Error(event_error(cur))
      }
    }
    _, None -> Ok(#(Flag(name), rest))
    _, Some(_) -> Error(event_error(cur))
  }
}

fn event_error(cur: Cursor) -> Diagnostic {
  cursor.error(
    cur,
    "An event handler needs a Gleam expression in braces, for example on:click={Clicked}.",
  )
}

fn is_attribute_char(char: String) -> Bool {
  !cursor.is_space(char)
  && !list.contains(["=", ">", "/", "{", "}", "\"", "'", "<"], char)
}

fn attribute_value(cur: Cursor) -> Result(#(List(Part), Cursor), Diagnostic) {
  case cursor.peek(cur) {
    Ok("{") -> {
      use #(code, rest) <- result.try(expression(cur))
      Ok(#([Code(code)], rest))
    }
    Ok("\"" as quote) | Ok("'" as quote) ->
      quoted_parts(cursor.advance(cur), cur, quote, [], [])
    _ ->
      Error(cursor.error(cur, "Put the attribute value in quotes or braces."))
  }
}

fn quoted_parts(
  cur: Cursor,
  start: Cursor,
  quote: String,
  literal: List(String),
  parts: List(Part),
) -> Result(#(List(Part), Cursor), Diagnostic) {
  let flush = fn() {
    case literal {
      [] -> parts
      _ -> [
        Literal(text.decode_entities(string.concat(list.reverse(literal)))),
        ..parts
      ]
    }
  }
  case cursor.peek(cur) {
    Error(Nil) -> Error(cursor.error(start, "This value has no closing quote."))
    Ok(char) if char == quote ->
      Ok(#(list.reverse(flush()), cursor.advance(cur)))
    Ok("{") -> {
      use #(code, rest) <- result.try(expression(cur))
      quoted_parts(rest, start, quote, [], [Code(code), ..flush()])
    }
    Ok(char) ->
      quoted_parts(cursor.advance(cur), start, quote, [char, ..literal], parts)
  }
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
  case cursor.take_expression(cursor.skip(cur, prefix)) {
    Error(Nil) -> Error(cursor.error(cur, "This { has no matching }."))
    Ok(#("", _)) ->
      Error(cursor.error(cur, "Expected a Gleam expression in the braces."))
    Ok(found) -> Ok(found)
  }
}

fn brace(cur: Cursor) -> Result(#(Node, Cursor), Diagnostic) {
  case
    first_prefix(cur, ["{#if ", "{#each ", "{#case ", "{@render ", "{#", "{@"])
  {
    "{#if " -> if_block(cur)
    "{#each " -> each_block(cur)
    "{#case " -> case_block(cur)
    "{@render " -> {
      use #(code, rest) <- result.map(tagged_expression(cur, "{@render "))
      #(Render(code), rest)
    }
    "{#" ->
      Error(cursor.error(cur, "Unknown block. Use {#if}, {#each}, or {#case}."))
    "{@" -> Error(cursor.error(cur, "Unknown tag. Use {@render element}."))
    _ -> {
      use #(code, rest) <- result.map(expression(cur))
      #(Expression(code), rest)
    }
  }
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
  /// `{:text}`, for example `{:else}` or `{:is Some(x)}`.
  Branch(text: String)
  /// `{/text}`, for example `{/if}`.
  End(text: String)
}

fn closer(cur: Cursor) -> Result(#(Closer, Cursor), Diagnostic) {
  case first_prefix(cur, ["{:", "{/", "</"]) {
    "{:" -> {
      use #(code, rest) <- result.map(tagged_expression(cur, "{:"))
      #(Branch(code), rest)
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

fn if_block(start: Cursor) -> Result(#(Node, Cursor), Diagnostic) {
  use #(condition, rest) <- result.try(tagged_expression(start, "{#if "))
  use #(children, rest) <- result.try(branch(rest))
  if_branches(start, rest, [#(condition, children)])
}

fn if_branches(
  start: Cursor,
  cur: Cursor,
  branches: List(#(String, List(Node))),
) -> Result(#(Node, Cursor), Diagnostic) {
  use #(stop, rest) <- result.try(closer(cur))
  case stop {
    Branch("else if " <> condition) -> {
      use #(children, rest) <- result.try(branch(rest))
      if_branches(start, rest, [#(string.trim(condition), children), ..branches])
    }
    Branch("else") -> {
      use #(otherwise, rest) <- result.try(branch(rest))
      use rest <- result.map(expect_end(start, rest, "if"))
      #(If(list.reverse(branches), otherwise), rest)
    }
    End("if") -> Ok(#(If(list.reverse(branches), []), rest))
    _ ->
      Error(block_error(start, cur, "{:else}, {:else if ...}, or {/if}", "if"))
  }
}

fn each_block(start: Cursor) -> Result(#(Node, Cursor), Diagnostic) {
  use #(header, rest) <- result.try(tagged_expression(start, "{#each "))
  use #(items, binding) <- result.try(
    case text.split_top_level(header, " as ") {
      [items, first, ..more] ->
        Ok(#(items, string.join([first, ..more], " as ")))
      _ ->
        Error(cursor.error(
          start,
          "Expected {#each items as item} or {#each items as item, index}.",
        ))
    },
  )
  use #(binding, key) <- result.try(each_key(start, binding))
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
  use #(body, rest) <- result.try(branch(rest))
  use rest <- result.map(expect_end(start, rest, "each"))
  #(Each(string.trim(items), string.trim(pattern), index, key, body), rest)
}

/// Splits the key from the end of an `{#each}` binding, as in
/// `item, index (item.id)`. A space must come before the open parenthesis,
/// so a pattern such as `#(a, b)` is not a key.
fn each_key(
  start: Cursor,
  binding: String,
) -> Result(#(String, Option(String)), Diagnostic) {
  case list.reverse(text.split_top_level(binding, " (")) {
    [last, _, ..] as parts ->
      case string.ends_with(string.trim_end(last), ")") {
        False -> Ok(#(binding, None))
        True -> {
          let key = string.drop_end(string.trim_end(last), 1) |> string.trim
          let pattern =
            parts |> list.drop(1) |> list.reverse |> string.join(" (")
          case key {
            "" -> Error(cursor.error(start, "The key of {#each} is empty."))
            _ -> Ok(#(pattern, Some(key)))
          }
        }
      }
    _ -> Ok(#(binding, None))
  }
}

fn case_block(start: Cursor) -> Result(#(Node, Cursor), Diagnostic) {
  use #(subject, rest) <- result.try(tagged_expression(start, "{#case "))
  let rest = cursor.skip_space(rest)
  case cursor.starts_with(rest, "{:is ") {
    True -> case_clauses(start, rest, subject, [])
    False -> Error(cursor.error(rest, "Expected a {:is pattern} clause here."))
  }
}

fn case_clauses(
  start: Cursor,
  cur: Cursor,
  subject: String,
  clauses: List(#(String, List(Node))),
) -> Result(#(Node, Cursor), Diagnostic) {
  use #(stop, rest) <- result.try(closer(cur))
  case stop {
    Branch("is " <> pattern) -> {
      use #(children, rest) <- result.try(branch(rest))
      case_clauses(start, rest, subject, [
        #(string.trim(pattern), children),
        ..clauses
      ])
    }
    End("case") -> Ok(#(Case(subject, list.reverse(clauses)), rest))
    _ -> Error(block_error(start, cur, "{:is pattern} or {/case}", "case"))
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
    _ -> Error(block_error(start, cur, "{/" <> name <> "}", name))
  }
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
