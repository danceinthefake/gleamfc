//// The names and the signs in Gleam code, with their positions.
////
//// `gleam lsp` 1.19 and 1.20 omit some places of a name. The functions here
//// find these places in the text, and `gleamfc/language_server/search` asks
//// Gleam if they are correct.

import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order.{Lt}
import gleam/string
import gleamfc/language_server/positions.{
  type Position, type Range, Position, Range,
}
import gleamfc/text

/// A name, a number, or one other character. Strings, comments, and white
/// space are not tokens.
pub type Token {
  Token(text: String, at: Position)
}

/// A place in a guard that can be a use of a name.
pub type Use {
  Variable(at: Position)
  /// A record field. `record` is the place of the variable before the dot.
  Field(at: Position, record: Position)
}

/// The uses of a name in the guards of a module. In Gleam, `if` occurs only in
/// a guard, and the guard ends at `->`.
pub fn in_guards(code: String, name: String) -> List(Use) {
  use <- bool.guard(!string.contains(code, " if "), [])
  guards(tokens(code), name, False, [])
}

fn guards(
  tokens: List(Token),
  name: String,
  is_guard: Bool,
  found: List(Use),
) -> List(Use) {
  case tokens {
    [] -> list.reverse(found)
    [Token("if", _), ..rest] -> guards(rest, name, True, found)
    [Token("-", _), Token(">", _), ..rest] -> guards(rest, name, False, found)
    // In `a.b.name`, Gleam does not tell the type of `a.b`.
    [Token(".", _), _, ..rest] if is_guard -> guards(rest, name, True, found)
    [Token(text, record), Token(".", dot), Token(field, at), ..rest]
      if is_guard
    -> {
      let found = case text == name {
        True -> [Variable(record), ..found]
        False -> found
      }
      let found = case field == name {
        True -> [Field(at:, record:), ..found]
        False -> found
      }
      guards([Token(".", dot), Token(field, at), ..rest], name, True, found)
    }
    [Token(text, at), ..rest] if is_guard && text == name ->
      case rest {
        [Token(":", _), ..] | [Token("(", _), ..] ->
          guards(rest, name, is_guard, found)
        _ -> guards(rest, name, is_guard, [Variable(at), ..found])
      }
    [_, ..rest] -> guards(rest, name, is_guard, found)
  }
}

/// The place of the name of an imported module: the `b` of `import a/b` or
/// the `c` of `import a/b as c`.
pub fn import_name(code: String, name: String) -> Result(Position, Nil) {
  // Most modules do not have the name of the module at all.
  use <- bool.guard(!string.contains(code, name), Error(Nil))
  import_name_loop(string.split(code, "\n"), name, 0)
}

fn import_name_loop(
  lines: List(String),
  name: String,
  index: Int,
) -> Result(Position, Nil) {
  case lines {
    [] -> Error(Nil)
    ["import " <> _ as line, ..rest] -> {
      // The names in the braces can be on the next lines.
      let more = list.take_while(rest, fn(line) { !is_definition(line) })
      let tokens = tokens(string.join([line, ..more], "\n"))
      case imported(list.drop(tokens, 1)) {
        Ok(Token(text, at)) if text == name ->
          Ok(Position(at.line + index, at.character))
        _ -> import_name_loop(rest, name, index + 1)
      }
    }
    [_, ..rest] -> import_name_loop(rest, name, index + 1)
  }
}

/// True if a line starts a definition or an import.
fn is_definition(line: String) -> Bool {
  list.any(["import ", "pub ", "fn ", "type ", "const ", "@", "//"], fn(start) {
    string.starts_with(line, start)
  })
}

/// True for the `a` of `import a/b`.
pub fn is_directory(code: String, at: Position) -> Bool {
  let line =
    string.split(code, "\n")
    |> list.drop(at.line)
    |> list.take(1)
    |> string.concat
  use <- bool.guard(!string.starts_with(line, "import "), False)
  tokens(line)
  |> list.window_by_2
  |> list.any(fn(pair) {
    let #(Token(text, start), next) = pair
    let end = start.character + string.length(text)
    next.text == "/" && start.character <= at.character && at.character <= end
  })
}

/// The token that has the name of the module, from the tokens after `import`.
fn imported(tokens: List(Token)) -> Result(Token, Nil) {
  case tokens {
    [_, Token("/", _), ..rest] -> imported(rest)
    [_, Token("as", _), alias, ..] -> Ok(alias)
    [module, Token(".", _), Token("{", _), ..rest] ->
      case list.drop_while(rest, fn(token) { token.text != "}" }) {
        [_, Token("as", _), alias, ..] -> Ok(alias)
        _ -> Ok(module)
      }
    [module, ..] -> Ok(module)
    [] -> Error(Nil)
  }
}

/// The places where a module name is before a type or a constructor, for
/// example `route` in `route.Route`. A variable cannot be there.
pub fn before_types(code: String, module: String) -> List(Range) {
  before_types_loop(tokens(code), module, [])
}

fn before_types_loop(
  tokens: List(Token),
  module: String,
  found: List(Range),
) -> List(Range) {
  case tokens {
    [Token(text, at), Token(".", _), Token(name, _), ..rest] if text == module -> {
      let first = string.slice(name, 0, 1)
      let is_type = string.lowercase(first) != first
      let end = Position(at.line, at.character + string.length(text))
      let found = case is_type {
        True -> [Range(at, end), ..found]
        False -> found
      }
      before_types_loop(rest, module, found)
    }
    [_, ..rest] -> before_types_loop(rest, module, found)
    [] -> list.reverse(found)
  }
}

/// The uses of a type that the module imports by its name, for example `Box`
/// for `import app/shape.{type Box}`. The first range is the import. The list
/// is empty if a constructor has the same name.
pub fn imported_type(code: String, name: String) -> List(Range) {
  use <- bool.guard(!string.contains(code, "type " <> name), [])
  let names = imported_names(tokens(code), None, [])
  let range = fn(at: Position) {
    Range(at, Position(..at, character: at.character + string.length(name)))
  }
  let is_constructor =
    list.contains(list.map(names, fn(item) { #(item.0, item.1) }), #(
      False,
      name,
    ))
    || defines_constructor(code, name)
  case list.find(names, fn(item) { item.0 && item.1 == name }) {
    Ok(#(_, _, at)) if !is_constructor -> [
      range(at),
      ..uses(tokens(code), name, at, [])
    ]
    _ -> []
  }
}

/// The names in the braces of the imports: true for a type, the name, and its
/// place. For `Box as Other`, this is `Other`.
fn imported_names(
  tokens: List(Token),
  previous: Option(Bool),
  found: List(#(Bool, String, Position)),
) -> List(#(Bool, String, Position)) {
  // `previous` is the kind of the names, and it is `None` outside of braces.
  case tokens, previous {
    [Token("import", Position(character: 0, ..)), ..rest], _ -> {
      let is_end = fn(token: Token) {
        token.at.character == 0 && token.text != "}"
      }
      let after =
        list.drop_while(rest, fn(token) { token.text != "{" && !is_end(token) })
      case after {
        [Token("{", _), ..rest] -> imported_names(rest, Some(False), found)
        _ -> imported_names(after, None, found)
      }
    }
    [Token("}", _), ..rest], _ -> imported_names(rest, None, found)
    [Token(",", _), ..rest], Some(_) -> imported_names(rest, Some(False), found)
    [Token("type", _), ..rest], Some(_) ->
      imported_names(rest, Some(True), found)
    [_, Token("as", _), Token(name, at), ..rest], Some(is_type)
    | [Token(name, at), ..rest], Some(is_type)
    -> imported_names(rest, previous, [#(is_type, name, at), ..found])
    [_, ..rest], None -> imported_names(rest, None, found)
    [], _ -> found
  }
}

/// True if a type of the module can have a constructor with this name.
fn defines_constructor(code: String, name: String) -> Bool {
  use pair <- list.any(list.window_by_2(tokens(code)))
  let #(before, token) = pair
  // A constructor is the first name on its line or after the brace.
  let is_first = before.text == "{" || before.at.line < token.at.line
  is_first && token.text == name && is_in_type(code, token.at)
}

fn uses(
  tokens: List(Token),
  name: String,
  import_: Position,
  found: List(Range),
) -> List(Range) {
  case tokens {
    [] -> list.reverse(found)
    // The type of a different module: `other.Box`.
    [Token(".", _), Token(_, _), ..rest] -> uses(rest, name, import_, found)
    [Token(text, at), ..rest] if text == name && at != import_ -> {
      let end = Position(..at, character: at.character + string.length(name))
      uses(rest, name, import_, [Range(at, end), ..found])
    }
    [_, ..rest] -> uses(rest, name, import_, found)
  }
}

/// The place where the type at a line defines a field.
pub fn field_of_type(
  code: String,
  line: Int,
  name: String,
) -> Result(Position, Nil) {
  tokens(code)
  |> list.window_by_2
  |> list.find_map(fn(pair) {
    let #(field, next) = pair
    let is_field =
      field.text == name
      && next.text == ":"
      && is_in_definition(code, line, field.at)
    case is_field {
      True -> Ok(field.at)
      False -> Error(Nil)
    }
  })
}

/// True if a position is in the definition of a type.
pub fn is_in_type(code: String, at: Position) -> Bool {
  let start =
    string.split(code, "\n")
    |> list.take(at.line + 1)
    |> list.reverse
    |> list.find(fn(line) {
      case line {
        "" | " " <> _ | "\t" <> _ | "}" <> _ | ")" <> _ | "//" <> _ -> False
        _ -> True
      }
    })
  case start {
    Ok("type " <> _) | Ok("pub type " <> _) | Ok("pub opaque type " <> _) ->
      True
    _ -> False
  }
}

/// True if a position is in the top-level definition that starts at a line.
pub fn is_in_definition(code: String, line: Int, at: Position) -> Bool {
  let length =
    string.split(code, "\n")
    |> list.drop(line + 1)
    |> list.take_while(fn(text) {
      case text {
        "" | " " <> _ | "\t" <> _ | "}" <> _ | ")" <> _ -> True
        _ -> False
      }
    })
    |> list.length
  at.line >= line && at.line <= line + length
}

/// True if two ranges have a common position. The ends are a part of them.
pub fn touches(a: Range, b: Range) -> Bool {
  positions.compare_positions(a.end, b.start) != Lt
  && positions.compare_positions(b.end, a.start) != Lt
}

pub fn is_keyword(name: String) -> Bool {
  case name {
    "as" | "assert" | "case" | "const" | "echo" | "fn" | "if" | "import" -> True
    "let" | "opaque" | "panic" | "pub" | "todo" | "type" | "use" -> True
    _ -> False
  }
}

type Place {
  Code
  InString
  InComment
}

pub fn tokens(code: String) -> List(Token) {
  tokens_loop(text.graphemes(code), Position(0, 0), Code, "", [])
}

/// `name` has the characters of a name that is not complete.
fn tokens_loop(
  chars: List(String),
  at: Position,
  place: Place,
  name: String,
  found: List(Token),
) -> List(Token) {
  let found_all = fn() {
    let length = string.length(name)
    case name {
      "" -> found
      _ -> [Token(name, Position(at.line, at.character - length)), ..found]
    }
  }
  let right = fn(char) {
    Position(at.line, at.character + positions.utf16_length(char))
  }
  case chars, place {
    [], _ -> list.reverse(found_all())
    ["\n", ..rest], InString ->
      tokens_loop(rest, Position(at.line + 1, 0), InString, "", found)
    ["\n", ..rest], _ ->
      tokens_loop(rest, Position(at.line + 1, 0), Code, "", found_all())
    [char, ..rest], InComment ->
      tokens_loop(rest, right(char), InComment, "", found)
    ["\\", char, ..rest], InString ->
      tokens_loop(rest, right("\\" <> char), InString, "", found)
    ["\"" as char, ..rest], InString ->
      tokens_loop(rest, right(char), Code, "", found)
    [char, ..rest], InString ->
      tokens_loop(rest, right(char), InString, "", found)
    ["\"" as char, ..rest], Code ->
      tokens_loop(rest, right(char), InString, "", found_all())
    ["/", "/", ..rest], Code ->
      tokens_loop(rest, right("//"), InComment, "", found_all())
    [" " as char, ..rest], Code | ["\t" as char, ..rest], Code ->
      tokens_loop(rest, right(char), Code, "", found_all())
    [char, ..rest], Code ->
      case positions.is_name_char(char) {
        True -> tokens_loop(rest, right(char), Code, name <> char, found)
        False ->
          tokens_loop(rest, right(char), Code, "", [
            Token(char, at),
            ..found_all()
          ])
      }
  }
}
