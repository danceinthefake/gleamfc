import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string
import gleamfc/compiler
import gleamfc/language_server/complete_text
import gleamfc/language_server/components
import gleamfc/language_server/positions.{Position}
import gleamfc/unfinished

/// The message and the column of the error in a markup.
fn error(markup: String) -> #(String, Int) {
  let assert Error(error) =
    compiler.compile(source: markup, path: "src/a.gleamfc", module_name: "a")
  #(error.message, error.column)
}

pub fn an_operator_needs_two_values_test() {
  assert error("{name <>}") == #("There is no value after <>.", 7)
  assert error("<p class={ a <> }>b</p>")
    == #("There is no value after <>.", 14)
  assert error("{#if a && !}b{/if}") == #("There is no value after !.", 11)
  assert error("{#if a}b{:else if a >=}c{/if}")
    == #("There is no value after >=.", 21)
  assert error("{&& a}") == #("There is no value before &&.", 2)
  assert error("{a // <> \n |>}") == #("There is no value after |>.", 2)
}

pub fn a_bracket_needs_its_pair_test() {
  assert error("{f(a}") == #("This ( has no closing ).", 3)
  assert error("{f(a, [b)}") == #("This [ has no closing ].", 7)
  assert error("{f(a))}") == #("This ) has no opening (.", 6)
  assert error("{fn(x) { g([x }}") == #("This [ has no closing ].", 12)
  // The missing `)` hides `as item`, so there is only one error.
  let source = "{#each f(a as item}b{/each}"
  let assert Error(first) =
    compiler.compile(source:, path: "src/a.gleamfc", module_name: "a")
  assert compiler.errors(source:, first:) == [first]
  assert first.message == "This ( has no closing )."
}

pub fn a_condition_needs_its_operator_test() {
  let and = "Gleam has no and. Write && between two conditions."
  assert error("{#if a and}b{/if}").0 == and
  assert error("{#if and a}b{/if}").0 == and
  assert error("{#if a & b}c{/if}").0
    == "Gleam has no &. Write && between two conditions."
  assert error("{#if a | b}c{/if}").0
    == "Gleam has no |. Write || between two conditions."
  assert error("{#if a is}b{/if}").0
    == "There is no pattern after is. Write {#if value is Some(name)}."
}

pub fn correct_code_has_no_problem_test() {
  use code <- list.each([
    "a", "-1", "-a", "!a", "<<1>>", "<<>>", "<<a:size(8)>>", "1.0", "1.", "a.0",
    "\"(\"", "\"<>\"", "\"\\\"(\"", "a // (", "a // <>", "// (\na", "[..a]",
    "fn(a) { a }", "#(a, b)", "{ a + b } * c", "case a { [] -> b _ -> c }",
    "a |> b", "Ok(\"a\" <> b)", "and", "or(a)", "is", "todo", "\"it's (\"",
  ])
  assert #(code, unfinished.problem(code)) == #(code, Error(Nil))
}

pub fn other_languages_have_their_own_messages_test() {
  use code <- list.each(["a && <b>c</b>", "a && <br/>", "t('(')", "`${a(`"])
  assert unfinished.problem(code) == Error(Nil)
}

pub fn the_ending_makes_code_complete_test() {
  use #(code, ending) <- list.each([
    #("a", Ok("")),
    #("a.", Ok("")),
    #("f(a, ", Ok(")")),
    #("f([#(a.", Ok(")])")),
    #("f(", Ok(" todo)")),
    #("a <> ", Ok(" todo")),
    #("fn(x) { x.", Ok("}")),
    #("", Ok("todo")),
    #("f(\"(", Error(Nil)),
    #("a // b", Error(Nil)),
    #("a)", Error(Nil)),
  ])
  assert #(code, unfinished.ending(code)) == #(code, ending)
}

/// The complete text for a text with `|` at the cursor.
fn complete(text: String) -> Result(String, Nil) {
  let assert Ok(#(before, after)) = string.split_once(text, "|")
  let lines = string.split(before, "\n")
  let last = list.last(lines) |> result.unwrap("")
  let at = Position(list.length(lines) - 1, positions.utf16_length(last))
  complete_text.at(before <> after, at)
}

pub fn the_text_after_the_cursor_becomes_complete_test() {
  use #(text, expected) <- list.each([
    #("<p>{a.|", "<p>{a.}</p>"),
    #("<p>{a.|}</p><b", "<p>{a.}</p>"),
    #("<p>{na|me.first}</p>", "<p>{name}</p>"),
    #("<p id=\"a {b.|", "<p id=\"a {b.}\"></p>"),
    #(
      "<ul><li><input value={f(a.|",
      "<ul><li><input value={f(a.)} /></li></ul>",
    ),
    #("<a.view b={c.|", "<a.view b={c.} />"),
    #("<a.view>{#slot b}{c.|", "<a.view>{#slot b}{c.}{/slot}</a.view>"),
    #("{#if a.|", "{#if a.}{/if}"),
    #("{#if a}b{:else if c.|", "{#if a} {:else if c.}{/if}"),
    #("<p {#if a} id={b.|", "<p {#if a} id={b.}{/if}></p>"),
    #("<p {#if a.|", "<p {#if a.}{/if}></p>"),
    #("{#each a.|", "{#each a. as _}{/each}"),
    #("{#each a as b (b.|", "{#each a as b (b.)}{/each}"),
    #("{#case a.|", "{#case a.}{:is _}{/case}"),
    #("{#case a}{:is b}{b.|", "{#case a}{:is b}{b.}{/case}"),
    #("{#key a.|", "{#key a.}{/key}"),
    #("{@let a = b.|", "{@let a = b.} "),
    #("{@render a.|", "{@render a.}"),
    #(
      "{a.|}\n<b>\n\n{#view c()}d{/view}\n<script>\nimport e\n</script>",
      "{a.}\n\n\n\n<script>\nimport e\n</script>\n{#view c()}{/view}",
    ),
  ])
  assert #(text, complete(text)) == #(text, Ok(expected))
}

pub fn only_the_needed_parts_before_the_cursor_stay_test() {
  use #(text, expected) <- list.each([
    // Finished parts, also with errors.
    #("<b>a</b>\n {c and} {d.|", "        \n         {d.}"),
    #("{#if a and b}c{/if}{d.|", "                   {d.}"),
    #("<!-- {a --><img a>{b.|", "                  {b.}"),
    #("<style>\n.a {{</style>\n{b.|", "       \n             \n{b.}"),
    #("é😀{b.|", "   {b.}"),
    // Open items. A condition with a pattern gives a name.
    #("<p a={b and}>c<i>{d.|", "<p          > <i>{d.}</i></p>"),
    #("<a.view b={c}>d{e.|", "<a.view b={c}> {e.}</a.view>"),
    #("{#if a and b}c{d.|", "{#if True   } {d.}{/if}"),
    #("{#if a is Ok(b)}c{d.|", "{#if a is Ok(b)} {d.}{/if}"),
    #("{#if abc}{d.|", "{#if abc}{d.}{/if}"),
    #("{#if a}b{:else if c and d}{e.|", "{#if a} {:else if True   }{e.}{/if}"),
    // Only the branch of the cursor.
    #("{#case a}{:is b}c{:is d}{e.|", "{#case a}        {:is d}{e.}{/case}"),
    // A name of `{@let}` ends with the item around it.
    #("{@let a = b}c{d.|", "{@let a = b} {d.}"),
    #("<p>{@let a = b}</p>{d.|", "                   {d.}"),
    #("<p>{@let a = b}<b>c</b>{d.|", "<p>{@let a = b}        {d.}</p>"),
    // The start of each small view, and the script.
    #("{#view a(b: C)}{d and}{/view}{e.|", "{#view a(b: C)}       {/view}{e.}"),
    #("<script>\nlet a</script>b{c.|", "<script>\nlet a</script> {c.}"),
  ])
  assert #(text, complete(text)) == #(text, Ok(expected))
}

pub fn each_complete_text_compiles_test() {
  use text <- list.each([
    "<p>{a.|", "<p id=\"a {b.|", "<ul><li><input value={f(a.|", "{#if a.|",
    "{#if a}b{:else if c.|", "<p {#if a} id={b.|", "{#each a.|",
    "{#each a as b (b.|", "{#case a.|", "{#case a}{:is b}{b.|", "{#key a.|",
    "{@let a = b.|", "{@render a.|", "{|", "{#if |", "{a <> |", "{f(|",
    "{a.|}\n<b>\n{#view c()}d{/view}\n<script>\nimport e\n</script>",
    "{#if a and b}c{d.|", "{#if a}b{:else if c and d}{e.|",
    "{#case a}{:is b}{c and}{:is d}{e.|", "<p a={b and}><i>{c.|",
    "{#view a(b: C)}{d and}{/view}<ul>x<li><b></li>{e.|",
    "{a.|}\n{#view c(d: E)}{f and}{/view}",
  ])
  let assert Ok(source) = complete(text)
  let compiled =
    compiler.compile(source:, path: "src/a.gleamfc", module_name: "a")
  assert #(text, result.replace(compiled, Nil)) == #(text, Ok(Nil))
}

pub fn no_complete_text_in_other_places_test() {
  use text <- list.each([
    "<p|", "<p cl|", "<p class=\"a|", "a|", "{f(\"a|", "{a // b|",
    "<script>\nlet a = b.|", "<style>\n.a { c|",
  ])
  assert #(text, complete(text)) == #(text, Error(Nil))
}

pub fn only_the_script_of_a_text_with_an_error_test() {
  use #(source, script) <- list.each([
    #("<p>{a", ""),
    #(
      "<script args='a: Int'>\nimport b\n</script>\n<p>{a.",
      "<script args='a: Int'>\nimport b\n</script>",
    ),
    #(
      "<!-- <script>c</script> -->\n <script>d</script>{e",
      "<script>d</script>",
    ),
    #("<script>\nimport b", ""),
  ])
  assert #(source, complete_text.only_script(source)) == #(source, script)
}

pub fn a_trial_makes_each_argument_optional_test() {
  let source =
    components.ComponentFile(
      "<script args=\"a: String, b: Int = 1\"></script>\n{#view c(d: Int)}e{/view}",
    )
  let components = fn(module) {
    Ok(components.with_optional_arguments(module, source))
  }
  let assert Ok(output) =
    compiler.compile_in_project(
      source: "<script>import x</script><x.view b={2} /><x.c />",
      path: "src/a.gleamfc",
      module_name: "a",
      components:,
    )
  assert string.contains(output.module, "x.view(b: 2, a: x.default_a())")
  assert string.contains(output.module, "x.c(d: x.c_default_d())")
  assert output.css == None
}

/// A complete text needs a trial only if a call omits an argument that has no
/// default. In all other cases, the trial module is the same as the module.
pub fn a_call_that_omits_an_argument_needs_a_trial_test() {
  let source_of = fn(module) {
    case module {
      "x" ->
        Ok(components.ComponentFile(
          "<script args=\"a: String, b: Int = 1\"></script>\n{#view c(d: Element(m), children: List(Element(m)))}e{/view}",
        ))
      "y" ->
        Ok(components.GleamModule(
          "pub fn f(g g: Int) -> Element(m) {\n  todo\n}\n",
        ))
      _ -> Error(Nil)
    }
  }
  let compile = fn(source, components) {
    let assert Ok(output) =
      compiler.compile_in_project(
        source:,
        path: "src/a.gleamfc",
        module_name: "a",
        components:,
      )
    output
  }
  use #(markup, omits) <- list.each([
    #("<p>b</p>", False),
    #("<x.view a=\"1\" />", False),
    #("<x.view a />", False),
    #("<x.view a=\"1\" b={2} />", False),
    #("<x.view b={2} />", True),
    #("{#if c}<p><x.view /></p>{/if}", True),
    #("{#if c}<p>d</p>{:else}<x.view />{/if}", True),
    #("<x.c>{#slot d}e{/slot}f</x.c>", False),
    #("<x.c>{#slot d}e{/slot}</x.c>", True),
    #("<x.c>f</x.c>", True),
    #("<x.c>{#slot d}<x.view />{/slot}f</x.c>", True),
    #("<y.f g={1} />", False),
    #("<y.f />", True),
    // gleamfc does not know these.
    #("<z.view />", False),
    #("<x.other />", False),
  ])
  let source = "<script>\nimport x\nimport y\nimport z\n</script>\n" <> markup
  let output =
    compile(source, fn(module) {
      case source_of(module) {
        Ok(components.ComponentFile(text)) -> Ok(text)
        _ -> Error(Nil)
      }
    })
  let trial =
    compile(source, fn(module) {
      source_of(module)
      |> result.map(components.with_optional_arguments(module, _))
    })
  assert #(markup, components.omits_argument(source, output.views, source_of))
    == #(markup, omits)
  assert #(markup, output.module != trial.module) == #(markup, omits)
}

pub fn only_a_component_name_is_a_call_test() {
  assert components.has_call("<p><a.view /></p>")
  assert components.has_call("<.row />")
  assert !components.has_call("<p>a.b</p>{1 <. 2.0}<b title=\"a.b\">")
}
