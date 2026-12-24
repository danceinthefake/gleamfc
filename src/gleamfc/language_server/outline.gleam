//// The outline of a component file: its markup, its small views, the types and
//// the functions of its script, and the rules of its style. It uses only the
//// text of the file, so it also works if the file has an error.

import gleam/bool
import gleam/dict.{type Dict}
import gleam/list
import gleam/result
import gleam/string
import gleamfc/css
import gleamfc/cursor.{type Cursor}
import gleamfc/language_server/json_value.{
  type JsonValue, Array, Int, Object, String,
}
import gleamfc/language_server/positions.{
  type Position, type Range, Position, Range,
}
import gleamfc/language_server/tokens.{type Token, Token}
import gleamfc/sfc.{type Block}
import gleamfc/template

/// One item of the outline. An editor goes to the start of `name_range`.
pub type Symbol {
  Symbol(
    name: String,
    detail: String,
    kind: Kind,
    range: Range,
    name_range: Range,
    children: List(Symbol),
  )
}

pub type Kind {
  /// The style, or a rule such as `@media`.
  Group
  /// A type, or a rule with a selector.
  Class
  Field
  Constructor
  Function
  Constant
}

/// The items of a component file, in the order of the file.
pub fn symbols(source: String) -> List(Symbol) {
  let source = string.replace(source, "\r\n", "\n")
  let lines =
    string.split(source, "\n")
    |> list.index_map(fn(line, index) { #(index + 1, line) })
    |> dict.from_list
  let #(markup, found) = walk(cursor.new(source, 1, 1), lines, NoMarkup, [])
  let args = sfc.arguments(source) |> result.unwrap("")
  let view = case markup {
    NoMarkup -> []
    Open(start:, end:) | Closed(start:, end:) -> {
      let start = position(start, lines)
      let range = Range(start, position(end, lines))
      let name_range = Range(start, start)
      let detail = parameters(args)
      [Symbol("view", detail, Function, range, name_range, [])]
    }
  }
  use a, b <- list.sort(list.append(view, found))
  positions.compare_positions(a.range.start, b.range.start)
}

/// The items as an answer of the protocol.
pub fn to_json(symbols: List(Symbol)) -> JsonValue {
  Array(
    list.map(symbols, fn(symbol) {
      Object([
        #("name", String(symbol.name)),
        #("detail", String(symbol.detail)),
        #("kind", Int(kind_number(symbol.kind))),
        #("range", positions.range_to_json(symbol.range)),
        #("selectionRange", positions.range_to_json(symbol.name_range)),
        #("children", to_json(symbol.children)),
      ])
    }),
  )
}

/// The numbers of the protocol. `gleam lsp` uses the same ones.
fn kind_number(kind: Kind) -> Int {
  case kind {
    Group -> 3
    Class -> 5
    Field -> 8
    Constructor -> 9
    Function -> 12
    Constant -> 14
  }
}

/// The arguments on one line, as in a function.
fn parameters(args: String) -> String {
  let args = one_line(args)
  let args = case string.ends_with(args, ",") {
    True -> string.drop_end(args, 1)
    False -> args
  }
  "(" <> args <> ")"
}

fn one_line(text: String) -> String {
  string.split(text, "\n")
  |> list.map(string.trim)
  |> list.filter(fn(line) { line != "" })
  |> string.join(" ")
}

type Lines =
  Dict(Int, String)

fn position(cur: Cursor, lines: Lines) -> Position {
  dict.get(lines, cur.line)
  |> result.unwrap("")
  |> positions.from_column(cur.line, cur.column)
}

// THE FILE --------------------------------------------------------------------

/// The main markup, up to the first block or small view after it.
type Markup {
  NoMarkup
  Open(start: Cursor, end: Cursor)
  Closed(start: Cursor, end: Cursor)
}

/// Reads the file from the cursor, which is not in a block.
fn walk(
  cur: Cursor,
  lines: Lines,
  markup: Markup,
  found: List(Symbol),
) -> #(Markup, List(Symbol)) {
  case cursor.peek(cur) {
    Error(Nil) -> #(markup, found)
    Ok(char) ->
      case cursor.is_space(char), item(char, cur, lines) {
        True, _ -> walk(cursor.advance(cur), lines, markup, found)
        _, Ok(#([], rest)) -> walk(rest, lines, markup, found)
        _, Ok(#(symbols, rest)) ->
          walk(rest, lines, close(markup), list.append(found, symbols))
        _, Error(Nil) -> {
          let rest = cursor.advance(cur)
          walk(rest, lines, grow(markup, cur, rest), found)
        }
      }
  }
}

fn close(markup: Markup) -> Markup {
  case markup {
    Open(start:, end:) -> Closed(start:, end:)
    _ -> markup
  }
}

fn grow(markup: Markup, from: Cursor, to: Cursor) -> Markup {
  case markup {
    NoMarkup -> Open(from, to)
    Open(start:, ..) -> Open(start, to)
    Closed(..) -> markup
  }
}

/// The items of the comment, the block, or the small view at the cursor. The
/// result is an error for other markup.
fn item(
  char: String,
  cur: Cursor,
  lines: Lines,
) -> Result(#(List(Symbol), Cursor), Nil) {
  case char {
    "<" -> {
      use <- bool.lazy_guard(cursor.starts_with(cur, "<!--"), fn() {
        use #(_, rest) <- result.map(cursor.take_until(cur, "-->"))
        #([], cursor.skip(rest, "-->"))
      })
      use <- bool.guard(!template.is_block_start(cur), Error(Nil))
      use #(name, block, rest) <- result.try(sfc.block_at(cur))
      case is_own(name, block, cur) {
        True -> Ok(#(block_symbols(name, block, cur, rest, lines), rest))
        False -> Error(Nil)
      }
    }
    "{" -> small_view(cur, lines)
    _ -> Error(Nil)
  }
}

/// False for a `<script>` or a `<style>` that is an element of the page. The
/// editors use the same rule for the colors.
fn is_own(name: String, block: Block, cur: Cursor) -> Bool {
  let has = fn(names) {
    list.any(block.attributes, fn(pair) { list.contains(names, pair.0) })
  }
  case name {
    "script" ->
      has(["args", "component", "lang"])
      || { cur.column == 1 && !has(["src", "type"]) }
    _ -> cur.column == 1 || has(["global"])
  }
}

fn small_view(
  cur: Cursor,
  lines: Lines,
) -> Result(#(List(Symbol), Cursor), Nil) {
  use <- bool.guard(!cursor.starts_with(cur, "{#view"), Error(Nil))
  let start = cursor.skip(cur, "{#view")
  use #(header, body) <- result.try(cursor.take_expression(start))
  use #(name, args) <- result.map(template.view_header(header))
  // With no end tag, the view has the rest of the file.
  let rest = case cursor.take_until(body, "{/view}") {
    Ok(#(_, rest)) -> cursor.skip(rest, "{/view}")
    Error(Nil) -> cursor.take_while(body, fn(_) { True }).1
  }
  let at = position(cursor.skip_space(start), lines)
  let end = Position(..at, character: at.character + string.length(name))
  let range = Range(position(cur, lines), position(rest, lines))
  let detail = parameters(args)
  #([Symbol(name, detail, Function, range, Range(at, end), [])], rest)
}

fn block_symbols(
  name: String,
  block: Block,
  cur: Cursor,
  rest: Cursor,
  lines: Lines,
) -> List(Symbol) {
  let start = position(cursor.new("", block.line, block.column), lines)
  case name {
    "script" -> definitions(block.content, start)
    _ -> {
      let at = position(cur, lines)
      let name_end = Position(..at, character: at.character + 6)
      let content = string.to_graphemes(css.blank_comments(block.content))
      let range = Range(at, position(rest, lines))
      let children = rules(content, start)
      [Symbol("style", "", Group, range, Range(at, name_end), children)]
    }
  }
}

// THE SCRIPT ------------------------------------------------------------------

fn definitions(code: String, start: Position) -> List(Symbol) {
  use tokens <- list.filter_map(split_definitions(tokens.tokens(code), 0, []))
  definition(tokens, code)
  |> result.map(moved(_, start))
}

/// Splits the tokens before each top-level definition. A definition at the
/// start of a line also counts if a bracket before it has no end, because the
/// file can have an error.
fn split_definitions(
  tokens: List(Token),
  depth: Int,
  current: List(Token),
) -> List(List(Token)) {
  case tokens {
    [] -> [list.reverse(current)]
    [Token(text, at) as token, ..rest] -> {
      let is_start =
        list.contains(["pub", "fn", "type", "const", "import", "@"], text)
        && { depth == 0 || at.character == 0 }
      // `pub fn` and `pub opaque type` are one definition.
      let is_after_pub = case current {
        [Token("pub", _), ..] | [Token("opaque", _), ..] -> True
        _ -> False
      }
      // `fn` can also be a type, for example in `-> fn(Int) -> Int`.
      let is_type = case text, rest {
        "fn", [Token("(", _), ..] -> True
        _, _ -> False
      }
      case is_start && !is_after_pub && !is_type {
        True -> [list.reverse(current), ..split_definitions(rest, 0, [token])]
        False ->
          split_definitions(rest, depth + bracket(text), [token, ..current])
      }
    }
  }
}

/// The change of the depth at a token.
fn bracket(text: String) -> Int {
  case text {
    "(" | "{" | "[" -> 1
    ")" | "}" | "]" -> -1
    _ -> 0
  }
}

fn definition(tokens: List(Token), code: String) -> Result(Symbol, Nil) {
  use first <- result.try(list.first(tokens))
  use last <- result.try(list.last(tokens))
  let range = Range(first.at, line_end(code, end(last)))
  let words =
    list.drop_while(tokens, fn(token) {
      token.text == "pub" || token.text == "opaque"
    })
  case words {
    [Token("fn", _), name, ..rest] -> {
      let detail = "fn" <> signature(name, rest, code)
      Ok(Symbol(name.text, detail, Function, range, range_of(name), []))
    }
    [Token("const", _), name, ..] ->
      Ok(Symbol(name.text, "", Constant, range, range_of(name), []))
    [Token("type", _), name, ..rest] -> {
      let children =
        list.drop_while(rest, fn(token) { token.text != "{" })
        |> list.drop(1)
        |> constructors
      Ok(Symbol(name.text, "", Class, range, range_of(name), children))
    }
    _ -> Error(Nil)
  }
}

/// The text from the name of a function to its body. An external function can
/// have no body.
fn signature(name: Token, rest: List(Token), code: String) -> String {
  let stop =
    list.find(rest, fn(token) { token.text == "{" })
    |> result.map(fn(token) { token.at })
    |> result.unwrap(list.last(rest) |> result.unwrap(name) |> end)
  let #(before, _) = positions.split_at(code, stop)
  let #(_, text) = positions.split_at(before, end(name))
  one_line(text)
  |> string.replace("( ", "(")
  |> string.replace(", )", ")")
}

/// The constructors of a type, from the tokens after its `{`.
fn constructors(tokens: List(Token)) -> List(Symbol) {
  case tokens {
    [] | [Token("}", _), ..] -> []
    // An attribute, for example `@deprecated("...")`.
    [Token("@", _), _, ..rest] -> constructors(group(rest).1)
    [name, ..rest] -> {
      let #(inside, after) = group(rest)
      let end = list.last(inside) |> result.unwrap(name) |> end
      let range = Range(name.at, end)
      let fields = fields(inside, 0)
      [
        Symbol(name.text, "", Constructor, range, range_of(name), fields),
        ..constructors(after)
      ]
    }
  }
}

/// Takes the tokens of the parentheses at the start, with the parentheses.
fn group(tokens: List(Token)) -> #(List(Token), List(Token)) {
  case tokens {
    [Token("(", _), ..] -> group_loop(tokens, 0, [])
    _ -> #([], tokens)
  }
}

fn group_loop(
  tokens: List(Token),
  depth: Int,
  taken: List(Token),
) -> #(List(Token), List(Token)) {
  case tokens {
    [] -> #(list.reverse(taken), [])
    [token, ..rest] -> {
      let depth = depth + bracket(token.text)
      let taken = [token, ..taken]
      case depth {
        0 -> #(list.reverse(taken), rest)
        _ -> group_loop(rest, depth, taken)
      }
    }
  }
}

/// The fields with a name, from the tokens of a constructor.
fn fields(tokens: List(Token), depth: Int) -> List(Symbol) {
  case tokens {
    [name, Token(":", _), ..rest] if depth == 1 -> {
      let range = range_of(name)
      [Symbol(name.text, "", Field, range, range, []), ..fields(rest, depth)]
    }
    [Token(text, _), ..rest] -> fields(rest, depth + bracket(text))
    [] -> []
  }
}

fn range_of(token: Token) -> Range {
  Range(token.at, end(token))
}

fn end(token: Token) -> Position {
  let length = positions.utf16_length(token.text)
  Position(..token.at, character: token.at.character + length)
}

/// The end of the line of a position. A string at the end has no token.
fn line_end(code: String, at: Position) -> Position {
  let #(_, after) = positions.split_at(code, at)
  let rest = string.split(after, "\n") |> list.first |> result.unwrap("")
  let length = positions.utf16_length(string.trim_end(rest))
  Position(..at, character: at.character + length)
}

/// Moves an item from its place in the script to its place in the file.
fn moved(symbol: Symbol, start: Position) -> Symbol {
  let at = fn(at: Position) {
    case at.line {
      0 -> Position(start.line, start.character + at.character)
      line -> Position(start.line + line, at.character)
    }
  }
  let range = fn(range: Range) { Range(at(range.start), at(range.end)) }
  Symbol(
    ..symbol,
    range: range(symbol.range),
    name_range: range(symbol.name_range),
    children: list.map(symbol.children, moved(_, start)),
  )
}

// THE STYLE -------------------------------------------------------------------

/// The rules in a style or in the body of a rule. `at` is the place of the
/// first character.
fn rules(chars: List(String), at: Position) -> List(Symbol) {
  use <- bool.guard(chars == [], [])
  let #(prelude, stop, rest) = css.read_prelude(chars, 0, [])
  let body_start = place_after(at, prelude <> stop)
  use <- bool.lazy_guard(stop != "{", fn() { rules(rest, body_start) })
  let #(body, rest) = css.read_block(rest, 0, [])
  let body_end = place_after(body_start, body)
  let end = Position(..body_end, character: body_end.character + 1)
  let selector = string.trim(prelude)
  let spaces =
    string.length(prelude) - string.length(string.trim_start(prelude))
  let start = place_after(at, string.slice(prelude, 0, spaces))
  let name_range = Range(start, place_after(start, selector))
  let children = rules(string.to_graphemes(body), body_start)
  let kind = case string.starts_with(selector, "@") {
    True -> Group
    False -> Class
  }
  let others = rules(rest, end)
  case selector {
    // The protocol does not permit an empty name.
    "" -> others
    _ -> [
      Symbol(
        one_line(selector),
        "",
        kind,
        Range(start, end),
        name_range,
        children,
      ),
      ..others
    ]
  }
}

/// The place after a text that starts at a position.
fn place_after(at: Position, text: String) -> Position {
  case string.split(text, "\n") |> list.reverse {
    [last, _, ..] as lines ->
      Position(at.line + list.length(lines) - 1, positions.utf16_length(last))
    _ -> Position(..at, character: at.character + positions.utf16_length(text))
  }
}
