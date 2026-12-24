//// The CSS scoper. It adds a scope class to the selectors of a style block,
//// so that the rules apply only to the elements of one component.

import gleam/list
import gleam/string
import gleamfc/text

/// Scopes each rule in `css` with `class`. The class name has no dot. The
/// keyframes get the class as the start of their names.
pub fn scope(css: String, class: String) -> String {
  let chars = css |> remove_comments |> string.to_graphemes
  let scope =
    Scope(mark: "." <> class, prefix: class, keyframes: keyframes(chars, []))
  items(chars, scope, "", []) |> string.join("\n")
}

type Scope {
  Scope(
    /// The selector to add to each selector. It is empty in a global rule.
    mark: String,
    prefix: String,
    /// The names of the scoped keyframes in the style.
    keyframes: List(String),
  )
}

/// Removes the comments and keeps the CSS as it is.
pub fn unscoped(css: String) -> String {
  css |> remove_comments |> string.trim
}

const scoped_at_rules = [
  "@media", "@supports", "@container", "@layer", "@scope", "@starting-style",
]

/// Reads the rules and the declarations of a style block or of a rule body.
/// CSS permits rules in rules, so both have the same items. `margin` is the
/// white space before each item.
fn items(
  chars: List(String),
  scope: Scope,
  margin: String,
  out: List(String),
) -> List(String) {
  let chars = list.drop_while(chars, is_space)
  case chars {
    [] -> list.reverse(out)
    _ -> {
      let #(prelude, stop, rest) = read_prelude(chars, 0, [])
      let prelude = string.trim(prelude)
      let is_property = string.starts_with(prelude, "--")
      let #(item, rest) = case stop {
        "{" -> {
          let #(body, rest) = read_block(rest, 0, [])
          case is_property {
            // A custom property can have braces in its value.
            True -> {
              let #(tail, _, rest) = read_prelude(rest, 0, [])
              #(prelude <> " {" <> body <> "}" <> tail <> ";", rest)
            }
            False -> #(rule(prelude, body, scope, margin), rest)
          }
        }
        _ if prelude == "" -> #("", rest)
        _ -> #(declaration(prelude, scope) <> ";", rest)
      }
      case item {
        "" -> items(rest, scope, margin, out)
        _ -> items(rest, scope, margin, [margin <> item, ..out])
      }
    }
  }
}

fn rule(prelude: String, body: String, scope: Scope, margin: String) -> String {
  let block = fn(prelude, scope) {
    let inner = items(string.to_graphemes(body), scope, margin <> "  ", [])
    string.join([prelude <> " {", ..inner], "\n") <> "\n" <> margin <> "}"
  }
  let is_at_rule = string.starts_with(prelude, "@")
  case is_at_rule, has_scoped_rules(prelude) {
    True, True -> block(prelude, scope)
    True, False -> {
      let prelude = case keyframes_name(prelude) {
        Local(name) -> at_keyword(prelude) <> " " <> scope.prefix <> "-" <> name
        Global(name) -> at_keyword(prelude) <> " " <> name
        NoKeyframes -> prelude
      }
      prelude <> " {" <> body <> "}"
    }
    False, _ -> {
      // The rules in a global rule are global too, as in `:global(.a) .b`.
      // A nested rule has the priority of its outer selector, which has the
      // scope class. `:where` adds no priority, so the class counts once, as
      // in a rule that is not nested. `:host` has no scope class.
      let inner = case is_global(prelude), string.contains(prelude, ":host") {
        True, _ -> Scope(..scope, mark: "")
        False, True -> scope
        False, False if scope.mark == "" -> scope
        False, False -> Scope(..scope, mark: ":where(." <> scope.prefix <> ")")
      }
      block(mark_selectors(prelude, scope.mark), inner)
    }
  }
}

/// True for an at-rule that has rules to scope, for example `@media`.
pub fn has_scoped_rules(prelude: String) -> Bool {
  list.contains(scoped_at_rules, at_keyword(prelude))
}

/// True if each selector of a rule has `:global(...)`.
pub fn is_global(prelude: String) -> Bool {
  text.split_css(prelude, ",") |> list.all(string.contains(_, ":global("))
}

/// The keyword of an at-rule, for example `@media` in `@media(width > 1px)`.
fn at_keyword(prelude: String) -> String {
  prelude
  |> string.to_graphemes
  |> list.take_while(fn(c) { !is_space(c) && c != "(" })
  |> string.concat
  |> string.lowercase
}

// KEYFRAMES -------------------------------------------------------------------

pub type Keyframes {
  /// Keyframes for this style only.
  Local(name: String)
  /// `@keyframes :global(name)`.
  Global(name: String)
  /// The rule is not `@keyframes`.
  NoKeyframes
}

/// Reads the name in a prelude such as `@keyframes spin`.
pub fn keyframes_name(prelude: String) -> Keyframes {
  let keyword = at_keyword(prelude)
  let name = string.trim(string.drop_start(prelude, string.length(keyword)))
  case string.ends_with(keyword, "keyframes"), name {
    False, _ -> NoKeyframes
    True, ":global(" <> name -> Global(string.trim(string.drop_end(name, 1)))
    True, _ -> Local(unquote(name))
  }
}

/// A name of keyframes can also be a string.
fn unquote(name: String) -> String {
  case string.first(name) {
    Ok("\"") | Ok("'") -> name |> string.drop_start(1) |> string.drop_end(1)
    _ -> name
  }
}

/// The names of all scoped keyframes. They can be in `@media` and in other
/// at-rules that have rules.
fn keyframes(chars: List(String), found: List(String)) -> List(String) {
  let chars = list.drop_while(chars, is_space)
  let #(prelude, stop, rest) = read_prelude(chars, 0, [])
  case chars, stop {
    [], _ -> found
    _, "{" -> {
      let #(body, rest) = read_block(rest, 0, [])
      let found = case keyframes_name(prelude) {
        Local(name) -> [name, ..found]
        _ ->
          case has_scoped_rules(prelude) {
            True -> keyframes(string.to_graphemes(body), found)
            False -> found
          }
      }
      keyframes(rest, found)
    }
    _, _ -> keyframes(rest, found)
  }
}

fn declaration(text: String, scope: Scope) -> String {
  rename_animations(text, scope.keyframes, scope.prefix)
}

/// True if a declaration such as `animation: spin 1s` uses the keyframes.
pub fn uses_keyframes(declaration: String, name: String) -> Bool {
  rename_animations(declaration, [name], "x") != declaration
}

/// Words that have a meaning of their own in the `animation` property. A
/// browser does not read them as a name there.
const animation_words = [
  "linear", "ease", "ease-in", "ease-out", "ease-in-out", "step-start",
  "step-end", "infinite", "normal", "reverse", "alternate", "alternate-reverse",
  "none", "forwards", "backwards", "both", "running", "paused", "auto",
]

fn rename_animations(
  declaration: String,
  names: List(String),
  prefix: String,
) -> String {
  case string.split_once(declaration, ":") {
    Error(Nil) -> declaration
    Ok(#(property, value)) -> {
      let names = case string.lowercase(string.trim(property)) {
        "animation" | "-webkit-animation" ->
          list.filter(names, fn(name) { !list.contains(animation_words, name) })
        "animation-name" | "-webkit-animation-name" -> names
        _ -> []
      }
      case names {
        [] -> declaration
        _ ->
          property
          <> ":"
          <> rename_words(string.to_graphemes(value), names, prefix, [], [])
      }
    }
  }
}

/// Adds the prefix to each word or string in `names`. `word` has the
/// characters of the current word, in reverse order.
fn rename_words(
  chars: List(String),
  names: List(String),
  prefix: String,
  word: List(String),
  out: List(String),
) -> String {
  let flush = fn() {
    let word = string.concat(list.reverse(word))
    case list.contains(names, word) {
      True -> [prefix <> "-" <> word, ..out]
      False -> [word, ..out]
    }
  }
  case chars {
    [] -> string.concat(list.reverse(flush()))
    // The arguments of a function, for example `var(--spin)`.
    ["(", ..rest] -> {
      let after = skip_group(rest)
      let group = list.take(rest, list.length(rest) - list.length(after))
      let word = string.concat(list.reverse(word))
      rename_words(after, names, prefix, [], [
        "(" <> string.concat(group),
        word,
        ..out
      ])
    }
    ["\"" as quote, ..rest] | ["'" as quote, ..rest] -> {
      let #(text, rest) = text.take_string(rest, quote, [])
      let name = string.concat(list.reverse(list.drop(text, 1)))
      let name = case list.contains(names, name) {
        True -> prefix <> "-" <> name
        False -> name
      }
      rename_words(rest, names, prefix, [], [quote <> name <> quote, ..flush()])
    }
    [c, ..rest] ->
      case is_space(c) || c == "," || c == "!" {
        True -> rename_words(rest, names, prefix, [], [c, ..flush()])
        False -> rename_words(rest, names, prefix, [c, ..word], out)
      }
  }
}

// READING ---------------------------------------------------------------------

/// Reads up to the first `{` or `;` that is not in parentheses or a string.
pub fn read_prelude(
  chars: List(String),
  depth: Int,
  taken: List(String),
) -> #(String, String, List(String)) {
  let done = fn(stop, rest) {
    #(string.concat(list.reverse(taken)), stop, rest)
  }
  case chars {
    [] -> done("", [])
    ["\\", c, ..rest] -> read_prelude(rest, depth, [c, "\\", ..taken])
    ["\"" as quote, ..rest] | ["'" as quote, ..rest] -> {
      let #(taken, rest) = text.take_string(rest, quote, [quote, ..taken])
      read_prelude(rest, depth, taken)
    }
    ["{", ..rest] if depth == 0 -> done("{", rest)
    [";", ..rest] if depth == 0 -> done(";", rest)
    ["(" as c, ..rest] | ["[" as c, ..rest] ->
      read_prelude(rest, depth + 1, [c, ..taken])
    [")" as c, ..rest] | ["]" as c, ..rest] ->
      read_prelude(rest, depth - 1, [c, ..taken])
    [c, ..rest] -> read_prelude(rest, depth, [c, ..taken])
  }
}

/// Reads a block body up to the `}` that closes it.
pub fn read_block(
  chars: List(String),
  depth: Int,
  taken: List(String),
) -> #(String, List(String)) {
  case chars {
    [] -> #(string.concat(list.reverse(taken)), [])
    ["\\", c, ..rest] -> read_block(rest, depth, [c, "\\", ..taken])
    ["\"" as quote, ..rest] | ["'" as quote, ..rest] -> {
      let #(taken, rest) = text.take_string(rest, quote, [quote, ..taken])
      read_block(rest, depth, taken)
    }
    ["}", ..rest] if depth == 0 -> #(string.concat(list.reverse(taken)), rest)
    ["}", ..rest] -> read_block(rest, depth - 1, ["}", ..taken])
    ["{", ..rest] -> read_block(rest, depth + 1, ["{", ..taken])
    [c, ..rest] -> read_block(rest, depth, [c, ..taken])
  }
}

/// Removes each comment that is not in a string.
fn remove_comments(css: String) -> String {
  comments_loop(string.to_graphemes(css), False, [])
}

/// Changes each comment to spaces, so that the rest keeps its position.
pub fn blank_comments(css: String) -> String {
  comments_loop(string.to_graphemes(css), True, [])
}

fn comments_loop(
  chars: List(String),
  blank: Bool,
  taken: List(String),
) -> String {
  case chars {
    [] -> string.concat(list.reverse(taken))
    ["\\", c, ..rest] -> comments_loop(rest, blank, [c, "\\", ..taken])
    ["\"" as quote, ..rest] | ["'" as quote, ..rest] -> {
      let #(taken, rest) = text.take_string(rest, quote, [quote, ..taken])
      comments_loop(rest, blank, taken)
    }
    ["/", "*", ..rest] -> {
      let #(comment, rest) = take_comment(rest, [" ", " "])
      case blank {
        True -> comments_loop(rest, blank, list.append(comment, taken))
        False -> comments_loop(rest, blank, taken)
      }
    }
    [c, ..rest] -> comments_loop(rest, blank, [c, ..taken])
  }
}

/// Reads the rest of a comment. `blank` has its line breaks, and a space for
/// each other character.
fn take_comment(
  chars: List(String),
  blank: List(String),
) -> #(List(String), List(String)) {
  case chars {
    [] -> #(blank, [])
    ["*", "/", ..rest] -> #([" ", " ", ..blank], rest)
    ["\n", ..rest] -> take_comment(rest, ["\n", ..blank])
    [_, ..rest] -> take_comment(rest, [" ", ..blank])
  }
}

// THE CSS FILE ----------------------------------------------------------------

/// Joins the styles of all components for one CSS file. Each style is the
/// path of its component file and its CSS. A browser reads an `@import` only
/// before all rules, so each of them goes to the start.
pub fn bundle(styles: List(#(String, String))) -> String {
  let parts =
    list.map(styles, fn(style) {
      let #(imports, others) =
        string.split(style.1, "\n")
        |> list.partition(fn(line) {
          string.starts_with(string.trim_start(line), "@import ")
        })
      #(style.0, string.join(imports, "\n"), string.join(others, "\n"))
    })
  list.append(
    list.map(parts, fn(part) { #(part.0, part.1) }),
    list.map(parts, fn(part) { #(part.0, part.2) }),
  )
  |> list.filter(fn(part) { string.trim(part.1) != "" })
  |> list.map(fn(part) { "/* " <> part.0 <> " */\n" <> part.1 <> "\n" })
  |> string.concat
}

// SELECTORS -------------------------------------------------------------------

/// Scopes each selector in a comma-separated list with `class`.
pub fn scope_selectors(selectors: String, class: String) -> String {
  mark_selectors(selectors, "." <> class)
}

fn mark_selectors(selectors: String, mark: String) -> String {
  selectors
  |> text.split_css(",")
  |> list.map(normalize_space)
  |> list.map(scope_selector(_, mark))
  |> string.join(", ")
}

fn scope_selector(selector: String, mark: String) -> String {
  case mark == "" || string.contains(selector, ":global(") {
    True -> remove_global(selector)
    False -> {
      let chars = string.to_graphemes(selector)
      let cut = last_combinator(chars, 0, 0, 0)
      let #(head, compound) = list.split(chars, cut)
      let #(base, pseudo) =
        list.split(compound, pseudo_element_index(compound, 0, 0))
      let base = string.concat(base)
      // The host element is outside the markup, so it has no scope class.
      // In a nested rule, `&` is the outer selector, which has its scope.
      let is_scoped =
        string.starts_with(base, ":host") || has_parent_selector(compound, 0)
      let mark = case is_scoped {
        True -> ""
        False -> mark
      }
      string.concat(head) <> base <> mark <> string.concat(pseudo)
    }
  }
}

/// The part of a selector after its last combinator. The rule applies to the
/// element that this part matches.
pub fn last_compound(selector: String) -> List(String) {
  let chars = string.to_graphemes(selector)
  list.drop(chars, last_combinator(chars, 0, 0, 0))
}

/// Skips to the character after the `)` or the `]` that closes a group.
pub fn skip_group(chars: List(String)) -> List(String) {
  skip_group_loop(chars, 0)
}

fn skip_group_loop(chars: List(String), depth: Int) -> List(String) {
  case chars {
    [] -> []
    ["\\", _, ..rest] -> skip_group_loop(rest, depth)
    ["\"" as quote, ..rest] | ["'" as quote, ..rest] ->
      skip_group_loop(text.take_string(rest, quote, []).1, depth)
    [")", ..rest] | ["]", ..rest] if depth == 0 -> rest
    [")", ..rest] | ["]", ..rest] -> skip_group_loop(rest, depth - 1)
    ["(", ..rest] | ["[", ..rest] -> skip_group_loop(rest, depth + 1)
    [_, ..rest] -> skip_group_loop(rest, depth)
  }
}

/// Each selector with the body of its rule, also for a rule in a rule.
pub fn rules(chars: List(String)) -> List(#(String, String)) {
  case chars {
    [] -> []
    _ -> {
      let #(prelude, stop, rest) = read_prelude(chars, 0, [])
      case stop {
        "{" -> {
          let #(body, rest) = read_block(rest, 0, [])
          let selector = string.trim(prelude)
          [#(selector, body), ..rules(string.to_graphemes(body))]
          |> list.append(rules(rest))
        }
        _ -> rules(rest)
      }
    }
  }
}

/// The classes in a selector.
pub fn classes(selector: String) -> List(String) {
  case string.starts_with(selector, "@") {
    True -> []
    False ->
      string.split(selector, ".")
      |> list.drop(1)
      |> list.map(class_at_start)
      |> list.filter(fn(name) { name != "" })
  }
}

/// The characters of a class name at the start of a text.
pub fn class_at_start(text: String) -> String {
  string.to_graphemes(text) |> list.take_while(is_class_char) |> string.concat
}

fn is_class_char(char: String) -> Bool {
  !string.contains(" \t\n.:#<>+~,[](){}=;*&\"'", char)
}

/// The words of a text, for example the names in a `class` attribute.
pub fn words(text: String) -> List(String) {
  normalize_space(text) |> string.split(" ") |> list.filter(fn(w) { w != "" })
}

/// True if a compound selector has `&` outside parentheses and brackets.
fn has_parent_selector(chars: List(String), depth: Int) -> Bool {
  case chars {
    [] -> False
    ["\\", _, ..rest] -> has_parent_selector(rest, depth)
    ["\"" as quote, ..rest] | ["'" as quote, ..rest] ->
      has_parent_selector(text.take_string(rest, quote, []).1, depth)
    ["&", ..] if depth == 0 -> True
    ["(", ..rest] | ["[", ..rest] -> has_parent_selector(rest, depth + 1)
    [")", ..rest] | ["]", ..rest] -> has_parent_selector(rest, depth - 1)
    [_, ..rest] -> has_parent_selector(rest, depth)
  }
}

/// Returns the index after the last combinator that is not in parentheses
/// or brackets. If there is no combinator, the result is 0.
fn last_combinator(
  chars: List(String),
  index: Int,
  depth: Int,
  cut: Int,
) -> Int {
  case chars {
    [] -> cut
    ["\\", _, ..rest] -> last_combinator(rest, index + 2, depth, cut)
    ["\"" as quote, ..rest] | ["'" as quote, ..rest] -> {
      let #(skipped, rest) = text.take_string(rest, quote, [quote])
      last_combinator(rest, index + list.length(skipped), depth, cut)
    }
    ["(", ..rest] | ["[", ..rest] ->
      last_combinator(rest, index + 1, depth + 1, cut)
    [")", ..rest] | ["]", ..rest] ->
      last_combinator(rest, index + 1, depth - 1, cut)
    [c, ..rest]
      if depth == 0 && { c == " " || c == ">" || c == "+" || c == "~" }
    -> last_combinator(rest, index + 1, depth, index + 1)
    [_, ..rest] -> last_combinator(rest, index + 1, depth, cut)
  }
}

const legacy_pseudo_elements = ["before", "after", "first-line", "first-letter"]

/// Returns the index of the pseudo-element in a compound selector, or the
/// length of the compound if it has no pseudo-element.
fn pseudo_element_index(chars: List(String), index: Int, depth: Int) -> Int {
  case chars {
    [] -> index
    ["\\", _, ..rest] -> pseudo_element_index(rest, index + 2, depth)
    ["\"" as quote, ..rest] | ["'" as quote, ..rest] -> {
      let #(skipped, rest) = text.take_string(rest, quote, [quote])
      pseudo_element_index(rest, index + list.length(skipped), depth)
    }
    ["(", ..rest] -> pseudo_element_index(rest, index + 1, depth + 1)
    [")", ..rest] -> pseudo_element_index(rest, index + 1, depth - 1)
    [":", ":", ..] if depth == 0 -> index
    [":", ..rest] if depth == 0 -> {
      let name =
        rest |> list.take_while(fn(c) { c != ":" && c != "(" }) |> string.concat
      case list.contains(legacy_pseudo_elements, string.lowercase(name)) {
        True -> index
        False -> pseudo_element_index(rest, index + 1, depth)
      }
    }
    [_, ..rest] -> pseudo_element_index(rest, index + 1, depth)
  }
}

/// Changes each `:global(x)` into `x`.
fn remove_global(selector: String) -> String {
  case string.split_once(selector, ":global(") {
    Error(Nil) -> selector
    Ok(#(before, after)) -> {
      let #(inner, rest) = until_close(string.to_graphemes(after), 0, [])
      before <> inner <> remove_global(rest)
    }
  }
}

fn until_close(
  chars: List(String),
  depth: Int,
  taken: List(String),
) -> #(String, String) {
  case chars {
    [] -> #(string.concat(list.reverse(taken)), "")
    [")", ..rest] if depth == 0 -> #(
      string.concat(list.reverse(taken)),
      string.concat(rest),
    )
    [")", ..rest] -> until_close(rest, depth - 1, [")", ..taken])
    ["(", ..rest] -> until_close(rest, depth + 1, ["(", ..taken])
    [c, ..rest] -> until_close(rest, depth, [c, ..taken])
  }
}

/// Changes each white space run that is not in a string to one space.
fn normalize_space(selector: String) -> String {
  space_loop(string.to_graphemes(string.trim(selector)), [])
}

fn space_loop(chars: List(String), taken: List(String)) -> String {
  case chars, taken {
    [], _ -> string.concat(list.reverse(taken))
    ["\\", c, ..rest], _ -> space_loop(rest, [c, "\\", ..taken])
    ["\"" as quote, ..rest], _ | ["'" as quote, ..rest], _ -> {
      let #(taken, rest) = text.take_string(rest, quote, [quote, ..taken])
      space_loop(rest, taken)
    }
    [c, ..rest], [" ", ..] if c == " " || c == "\n" || c == "\t" ->
      space_loop(rest, taken)
    [c, ..rest], _ ->
      case is_space(c) {
        True -> space_loop(rest, [" ", ..taken])
        False -> space_loop(rest, [c, ..taken])
      }
  }
}

fn is_space(char: String) -> Bool {
  char == " " || char == "\n" || char == "\t" || char == "\r"
}
