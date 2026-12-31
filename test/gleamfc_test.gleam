import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/compiler
import gleamfc/css
import gleamfc/diagnostic.{Diagnostic}
import gleamfc/formatter
import gleamfc/hydration
import gleamfc/misspelled
import gleamfc/sfc
import gleamfc/sourcemap
import gleamfc/template.{
  Call, Case, Code, Debounce, Each, Element, Event, Expression, Flag, If, Let,
  Literal, PreventDefault, RawText, Render, Slot, Spread, Text, Value,
}
import gleamfc/text
import gleeunit
import lustre/element

pub fn main() -> Nil {
  gleeunit.main()
}

// FILE PARSER -----------------------------------------------------------------

pub fn splits_script_style_and_markup_test() {
  let source =
    "<script args=\"x: Int\">\nconst a = 1\n</script>\n\n<p>Hi</p>\n<style global>p {}</style>\n"
  let assert Ok(component) = sfc.parse(source)
  let assert Some(script) = component.script
  assert script.content == "\nconst a = 1\n"
  assert script.attributes == [#("args", "x: Int")]
  assert script.line == 1
  assert script.column == 23
  assert component.markup == [Element("p", [], [Text("Hi")])]
  let assert Some(style) = component.style
  assert style.attributes == [#("global", "")]
}

pub fn blocks_can_be_missing_and_in_any_order_test() {
  let assert Ok(component) = sfc.parse("<!-- c -->\n<style>a{}</style><p>x</p>")
  assert component.script == None
  assert component.markup == [Element("p", [], [Text("x")])]
}

pub fn markup_can_surround_blocks_test() {
  let assert Ok(component) =
    sfc.parse("<h1>A</h1>\n<script>x</script>\n<p>B</p>")
  assert component.markup
    == [Element("h1", [], [Text("A")]), Element("p", [], [Text("B")])]
}

pub fn file_with_only_markup_test() {
  let assert Ok(component) = sfc.parse("Hello {name}")
  assert component.markup == [Text("Hello "), Expression("name")]
}

pub fn template_is_an_ordinary_element_test() {
  let assert Ok(component) = sfc.parse("<template><b /></template>")
  assert component.markup == [Element("template", [], [Element("b", [], [])])]
}

pub fn similar_tag_names_are_elements_test() {
  let assert Ok(component) = sfc.parse("<scripts></scripts><style-guide />")
  assert component.script == None
  assert component.markup
    == [Element("scripts", [], []), Element("style-guide", [], [])]
}

pub fn crlf_is_normalized_test() {
  let assert Ok(component) = sfc.parse("<script>\r\na\r\n</script>")
  let assert Some(script) = component.script
  assert script.content == "\na\n"
}

pub fn duplicate_block_is_an_error_test() {
  let assert Error(Diagnostic(message:, line: 2, column: 1)) =
    sfc.parse("<script></script>\n<script></script>")
  assert string.contains(message, "more than one <script>")
}

pub fn nested_blocks_are_raw_text_elements_test() {
  let assert Ok(component) =
    sfc.parse(
      "<head><style>p { a: b }</style><script type=\"module\" src={url}></script></head>",
    )
  assert component.style == None
  assert component.script == None
  assert component.markup
    == [
      Element("head", [], [
        RawText("style", [], "p { a: b }"),
        RawText(
          "script",
          [Value("type", [Literal("module")]), Value("src", [Code("url")])],
          "",
        ),
      ]),
    ]
}

pub fn raw_text_element_generates_unsafe_raw_html_test() {
  let assert Ok(nodes) =
    parse("<div><script>if (a < b) { go() }</script></div>")
  let module =
    codegen.module(
      source_path: "x",
      script: "",
      views: [codegen.main_view("", nodes)],
      scope_class: Some("gleamfc-x"),
      stateful: None,
      optional: [],
    )
  assert string.contains(
    module,
    "gleamfc_element.unsafe_raw_html(\"\", \"script\", [], \"if (a < b) { go() }\")",
  )
}

pub fn stray_closer_at_top_level_is_an_error_test() {
  let assert Error(Diagnostic(message:, ..)) = sfc.parse("<p></p></div>")
  assert string.contains(message, "</div>")
}

pub fn missing_close_tag_is_an_error_test() {
  let assert Error(Diagnostic(message:, ..)) = sfc.parse("<script>\nx")
  assert string.contains(message, "</script>")
}

// TEMPLATE PARSER -------------------------------------------------------------

fn parse(source: String) {
  template.parse(source, 1, 1)
}

pub fn elements_and_attributes_test() {
  let assert Ok(nodes) =
    parse(
      "<div class=\"a {b}\" id={c} hidden on:click={Go} {attribute.value(v)}><br></div>",
    )
  assert nodes
    == [
      Element(
        "div",
        [
          Value("class", [Literal("a "), Code("b")]),
          Value("id", [Code("c")]),
          Flag("hidden"),
          Event("click", [], Some("Go")),
          Spread("attribute.value(v)"),
        ],
        [Element("br", [], [])],
      ),
    ]
}

pub fn text_whitespace_rules_test() {
  let assert Ok(nodes) = parse("<p>\n  Count: {n}\n</p>\n<b>a</b> <i>b</i>")
  assert nodes
    == [
      Element("p", [], [Text("Count: "), Expression("n")]),
      Element("b", [], [Text("a")]),
      Text(" "),
      Element("i", [], [Text("b")]),
    ]
}

pub fn a_line_break_next_to_text_is_a_space_test() {
  let b = Element("b", [], [Text("x")])
  let cases = [
    #("Read the\n  <b>x</b>\n  first.", [Text("Read the "), b, Text(" first.")]),
    #("{a}\n<b>x</b>", [Expression("a"), Text(" "), b]),
    #("{a}\n{b}", [Expression("a"), Text(" "), Expression("b")]),
    #("a\n{#if c}<b>x</b>{/if}", [Text("a "), If([#("c", [b])], [])]),
    // Two tags, and the edges of the content.
    #("<b>x</b>\n<b>x</b>", [b, b]),
    #("\n  a\n", [Text("a")]),
    #("{@let a = b}\n\n{a}\n", [Let("a = b"), Expression("a")]),
    // A comment adds no space and removes no space.
    #("a\n<!-- n -->\nb", [Text("a b")]),
    #("\n<!-- n -->\na", [Text("a")]),
    #("a <!-- n --> b", [Text("a b")]),
    #("a<!-- n -->b", [Text("ab")]),
    #("<b>x</b>\n<!-- n -->\n<b>x</b>", [b, b]),
  ]
  list.each(cases, fn(pair) {
    let #(source, expected) = pair
    assert #(source, parse("<p>" <> source <> "</p>"))
      == #(source, Ok([Element("p", [], expected)]))
  })
}

pub fn an_expression_can_start_with_a_comment_test() {
  let assert Ok([Element("p", [], [Expression(code), Text(" b")])]) =
    parse("<p>{// a } note\n  a\n} b</p>")
  assert string.ends_with(string.trim(code), "a")
}

/// Text in a block needs markers. Without them, an HTML parser joins it with
/// the text around the block, and hydration finds other nodes.
pub fn text_next_to_other_text_has_markers_test() {
  let has = fn(source, code) {
    assert #(source, True)
      == #(source, string.contains(module_of(source), code))
  }
  let text = fn(code) { "gleamfc_element.text(" <> code <> ")" }
  let marked = fn(code) { "gleamfc_element.fragment([" <> code <> "])" }
  has("a {#if b}c{/if}", "True -> " <> marked(text("\"c\"")))
  has("a {#if b}{@render c}{/if}", "True -> " <> marked("c"))
  has("<p>a {@render b}</p>", "[" <> text("\"a \"") <> ", " <> marked("b"))
  has("<p>{@render a}{@render b}</p>", marked("a") <> ", " <> marked("b"))
  has("<p>{@render a}</p>", "[], [a])")
  has("<p>{@render a}<br /></p>", "[], [a, ")
  // The text can be empty, and then the server HTML has no node for it.
  has("<p>{a}<br /></p>", "[], [" <> marked(text("a")) <> ", ")
  has("<p>{a}{b}<br /></p>", marked(text("{ a } <> { b }")))
  has("<p>{a}</p>", "[], [" <> text("a") <> "])")
  has("<p>{a}: <br /></p>", "[], [" <> text("{ a } <> \": \"") <> ", ")
}

pub fn pre_keeps_its_first_line_test() {
  let start = "\"pre\", [], [gleamfc_element.fragment([]), "
  assert string.contains(module_of("<pre>\n\na</pre>"), start)
  assert string.contains(module_of("<pre>{a}</pre>"), start)
  assert !string.contains(module_of("<pre>\na</pre>"), start)
}

pub fn a_block_keeps_a_space_at_its_edge_test() {
  let assert Ok([If(branches, [])]) = parse("{#if n > 0} {n}{/if}")
  assert branches == [#("n > 0", [Text(" "), Expression("n")])]
  let assert Ok([If(branches, [])]) = parse("{#if n > 0}\n  {n}\n{/if}")
  assert branches == [#("n > 0", [Expression("n")])]
}

pub fn pre_keeps_whitespace_test() {
  let assert Ok([Element("pre", [], [Text(content)])]) =
    parse("<pre>\n  a\n    b</pre>")
  assert content == "  a\n    b"
}

pub fn entities_are_decoded_test() {
  let assert Ok([Text(content)]) =
    parse("a &amp; b &lt; &#65;&#x42; &copy; ?a=1&b=2")
  assert content == "a & b < AB © ?a=1&b=2"
}

pub fn braces_in_strings_do_not_close_an_expression_test() {
  let assert Ok([Expression(code)]) = parse("{string.join([\"}\", \"{\"], x)}")
  assert code == "string.join([\"}\", \"{\"], x)"
}

pub fn if_chain_test() {
  let assert Ok([If(branches, otherwise)]) =
    parse("{#if a}<p>A</p>{:else if b}B{:else}{c}{/if}")
  assert branches
    == [#("a", [Element("p", [], [Text("A")])]), #("b", [Text("B")])]
  assert otherwise == [Expression("c")]
}

pub fn each_with_index_test() {
  let assert Ok([Each(items, pattern, index, None, body, [])]) =
    parse("{#each list.take(xs, 3) as x, i}<li>{x}</li>{/each}")
  assert items == "list.take(xs, 3)"
  assert pattern == "x"
  assert index == Some("i")
  assert body == [Element("li", [], [Expression("x")])]
}

pub fn each_with_tuple_pattern_test() {
  let assert Ok([Each(_, pattern, index, None, _, _)]) =
    parse("{#each pairs as #(a, b)}{a}{/each}")
  assert pattern == "#(a, b)"
  assert index == None
}

pub fn each_with_key_test() {
  let assert Ok([Each(_, pattern, index, key, _, _)]) =
    parse("{#each todos as todo, i (todo.id)}{todo.title}{/each}")
  assert pattern == "todo"
  assert index == Some("i")
  assert key == Some("todo.id")
  let assert Ok([Each(_, pattern, None, key, _, _)]) =
    parse("{#each pairs as #(id, name) (int.to_string(id))}{name}{/each}")
  assert pattern == "#(id, name)"
  assert key == Some("int.to_string(id)")
}

pub fn each_with_empty_key_is_an_error_test() {
  let assert Error(Diagnostic(message:, ..)) =
    parse("{#each todos as todo ()}{todo}{/each}")
  assert message == "The key of {#each} is empty."
}

pub fn keyed_each_generates_a_keyed_fragment_test() {
  let assert Ok(output) =
    compiler.compile(
      source: "<script args=\"todos: List(Todo)\"></script>\n<ul>{#each todos as todo (todo.id)}<li>{todo.title}</li>{/each}</ul>",
      path: "todos.gleamfc",
      module_name: "todos",
    )
  assert string.contains(
    output.module,
    "import lustre/element/keyed as gleamfc_keyed",
  )
  assert string.contains(
    output.module,
    "gleamfc_keyed.fragment(gleamfc_list.map(todos, fn(todo) {\n#(gleamfc_string.inspect(todo.id), ",
  )
}

pub fn case_block_test() {
  let assert Ok([Case(subject, clauses)]) =
    parse(
      "{#case user}\n  {:is Some(u) if u.admin}<b>A</b>\n  {:is _}\n    {@render none}\n{/case}",
    )
  assert subject == "user"
  assert clauses
    == [
      #("Some(u) if u.admin", [Element("b", [], [Text("A")])]),
      #("_", [Render("none")]),
    ]
}

pub fn component_call_test() {
  let assert Ok([Call(function, attributes, children)]) =
    parse("<card.view title=\"Hi\" wide><p>x</p></card.view>")
  assert function == "card.view"
  assert attributes == [Value("title", [Literal("Hi")]), Flag("wide")]
  assert children == [Element("p", [], [Text("x")])]
}

pub fn unclosed_element_reports_the_open_line_test() {
  let assert Error(Diagnostic(message:, line: 3, ..)) =
    parse("<div>\n<p>\n</div>")
  assert string.contains(message, "Expected </p>")
  assert string.contains(message, "on line 2")
}

pub fn uppercase_tag_is_an_error_test() {
  let assert Error(Diagnostic(message:, ..)) = parse("<Button />")
  assert string.contains(message, "<button.view />")
}

pub fn event_on_component_call_is_an_error_test() {
  let assert Error(_) = parse("<button.view on:click={Go} />")
}

pub fn unquoted_value_is_an_error_test() {
  let assert Error(Diagnostic(message:, ..)) = parse("<a href=x></a>")
  assert string.contains(message, "quotes")
}

pub fn stray_closer_is_an_error_test() {
  let assert Error(Diagnostic(message:, ..)) = parse("a{/if}")
  assert string.contains(message, "{/if}")
}

// CODE GENERATOR --------------------------------------------------------------

pub fn parameters_get_labels_test() {
  assert codegen.parameters("model: Model") == "model model: Model"
  assert codegen.parameters("label: String, on_press: msg,")
    == "label label: String, on_press on_press: msg"
  assert codegen.parameters("text label: String, _unused: Int, x")
    == "text label: String, _unused: Int, x x"
  assert codegen.parameters("") == ""
}

pub fn imports_are_found_with_aliases_test() {
  let script =
    "import gleam/int\nimport lustre/element.{\n  text,\n} as el\nimport lustre/event as ev\n"
  assert codegen.imports(script)
    == [
      #("gleam/int", "int"),
      #("lustre/element", "el"),
      #("lustre/event", "ev"),
    ]
}

pub fn module_reuses_script_imports_test() {
  let assert Ok(nodes) = parse("<p on:click={Go}>Hi</p>")
  let module =
    codegen.module(
      source_path: "src/a.gleamfc",
      script: "import lustre/event as ev\n\npub type Msg {\n  Go\n}",
      views: [codegen.main_view("", nodes)],
      scope_class: None,
      stateful: None,
      optional: [],
    )
  assert string.starts_with(module, codegen.header_prefix)
  assert string.contains(module, "import lustre/element as gleamfc_element\n")
  assert !string.contains(module, "import lustre/attribute")
  assert !string.contains(module, "as gleamfc_event")
  assert string.contains(module, "ev.on_click(Go)")
  assert string.contains(module, "pub fn view() {")
}

pub fn group_rules_test() {
  let generate = fn(source) {
    let assert Ok(nodes) = parse(source)
    codegen.module(
      source_path: "x",
      script: "",
      views: [codegen.main_view("", nodes)],
      scope_class: None,
      stateful: None,
      optional: [],
    )
  }
  assert string.contains(generate(""), "gleamfc_element.fragment([])")
  assert string.contains(
    generate("a{b}"),
    "gleamfc_element.text(\"a\" <> { b })",
  )
  assert string.contains(generate("<b />{x}"), "gleamfc_element.fragment([")
  assert string.contains(
    generate("<p>{a} and {b}</p>"),
    "[gleamfc_element.text({ a } <> \" and \" <> { b })]",
  )
  assert string.contains(
    generate("{#if c}x{/if}"),
    "False -> gleamfc_element.fragment([])",
  )
  assert string.contains(
    generate("{#each xs as #(a, b)}{a}{/each}"),
    "fn(gleamfc_item) {\ncase gleamfc_item {\n#(a, b) -> gleamfc_element.fragment([gleamfc_element.text(a)])",
  )
  assert string.contains(
    generate("<a href=\"/x?a={b}\" />"),
    "gleamfc_attribute.attribute(\"href\", \"/x?a=\" <> { b })",
  )
  assert string.contains(
    generate("<i on:scroll.decode={decoder} />"),
    "gleamfc_event.on(\"scroll\", decoder)",
  )
}

pub fn scope_class_is_added_to_elements_only_test() {
  let assert Ok(nodes) = parse("<p><x.view a=\"1\" /></p>")
  let module =
    codegen.module(
      source_path: "x",
      script: "",
      views: [codegen.main_view("", nodes)],
      scope_class: Some("gleamfc-x"),
      stateful: None,
      optional: [],
    )
  assert string.contains(
    module,
    "gleamfc_attribute.class(\"gleamfc-x\")], [x.view(a: \"1\")]",
  )
}

pub fn gleam_string_escapes_test() {
  assert text.gleam_string("a\"b\\c\nd") == "\"a\\\"b\\\\c\\nd\""
}

// CSS SCOPER ------------------------------------------------------------------

pub fn scopes_last_compound_selector_test() {
  assert css.scope_selectors(".a .b, p > span", "s") == ".a .b.s, p > span.s"
  assert css.scope_selectors("a:hover::after", "s") == "a:hover.s::after"
  assert css.scope_selectors("a:before", "s") == "a.s:before"
  assert css.scope_selectors("li:not(.x .y)", "s") == "li:not(.x .y).s"
  assert css.scope_selectors(":global(body) .a", "s") == "body .a"
  assert css.scope_selectors(".a\n  .b", "s") == ".a .b.s"
}

pub fn scopes_rules_in_media_and_the_name_of_keyframes_test() {
  let scoped =
    css.scope(
      "/* c */ @media (min-width: 1px) { .a { color: red } } @keyframes k { from { opacity: 0 } }",
      "s",
    )
  assert string.contains(scoped, "@media (min-width: 1px) {\n  .a.s {")
  assert string.contains(scoped, "@keyframes s-k { from { opacity: 0 } }")
  assert !string.contains(scoped, "/* c */")
}

// COMPILER --------------------------------------------------------------------

pub fn compile_full_component_test() {
  let source =
    "<script args=\"n: Int\">\nimport gleam/int\n</script>\n<p class=\"x\">{int.to_string(n)}</p>\n<style>.x { color: red; }</style>"
  let assert Ok(output) =
    compiler.compile(source:, path: "src/ui/num.gleamfc", module_name: "ui/num")
  assert string.contains(output.module, "pub fn view(n n: Int) {")
  assert string.contains(
    output.module,
    "gleamfc_attribute.class(\"gleamfc-ui-num\")",
  )
  assert output.css == Some(".x.gleamfc-ui-num {\n  color: red;\n}")
}

pub fn global_style_is_not_scoped_test() {
  let assert Ok(output) =
    compiler.compile(
      source: "<p /><style global>p { margin: 0 }</style>",
      path: "x",
      module_name: "x",
    )
  assert output.css == Some("p { margin: 0 }")
  assert !string.contains(output.module, "gleamfc-x")
}

pub fn view_exists_only_with_markup_or_args_test() {
  let compile = fn(source) {
    let assert Ok(output) =
      compiler.compile(source:, path: "x", module_name: "x")
    output.module
  }
  assert !string.contains(
    compile("<script>\npub const a = 1\n</script>"),
    "fn view",
  )
  assert string.contains(
    compile("<script args=\"a: Int\">\n</script>"),
    "pub fn view(a a: Int) {\ngleamfc_element.fragment([])",
  )
  assert string.contains(compile("<p />"), "pub fn view() {")
}

pub fn script_must_not_define_view_test() {
  let assert Error(Diagnostic(message:, line: 3, column: 1)) =
    compiler.compile(
      source: "<script>\nimport x\npub fn view() { 1 }\n</script>",
      path: "x",
      module_name: "x",
    )
  assert string.contains(message, "view")
}

pub fn unknown_block_attribute_is_an_error_test() {
  let assert Error(Diagnostic(message:, ..)) =
    compiler.compile(
      source: "<script prop=\"x\"></script>",
      path: "x",
      module_name: "x",
    )
  assert string.contains(message, "prop")
}

pub fn other_script_language_is_an_error_test() {
  let assert Error(_) =
    compiler.compile(
      source: "<script lang=\"ts\"></script>",
      path: "x",
      module_name: "x",
    )
}

pub fn diagnostic_shows_source_line_test() {
  let shown =
    diagnostic.to_string(Diagnostic("bad", 2, 3), "a.gleamfc", "one\ntwo\n")
  assert shown == "a.gleamfc:2:3: error: bad\n2 | two\n      ^"
}

// HYDRATION -------------------------------------------------------------------

pub fn json_script_escapes_closing_tags_test() {
  let html =
    hydration.json_script(id: "model", json: "{\"a\":\"</script><b>&\"}")
    |> element.to_string
  assert html
    == "<script id=\"model\" type=\"application/json\">{\"a\":\"\\u003c/script\\u003e\\u003cb\\u003e\\u0026\"}</script>"
}

pub fn read_json_script_is_an_error_outside_a_browser_test() {
  assert hydration.read_json_script("model") == Error(Nil)
}

// COMPONENTS WITH LOCAL STATE -------------------------------------------------

const stateful_source =
  "<script component=\"my-clicker\" args=\"model: Model\">
pub type Model { Model(clicks: Int) }
pub fn init(_) { #(Model(0), effect.none()) }
pub fn update(model, _msg) { #(model, effect.none()) }
pub fn options() { [] }
</script>
<button>Hi</button>
<style>button { color: red }</style>"

pub fn stateful_component_api_test() {
  let assert Ok(output) =
    compiler.compile(source: stateful_source, path: "x", module_name: "ui/c")
  let module = output.module
  assert string.contains(module, "import lustre as gleamfc_lustre\n")
  assert string.contains(
    module,
    "import gleamfc/component as gleamfc_component\n",
  )
  assert string.contains(module, "pub const tag_name = \"my-clicker\"")
  assert string.contains(
    module,
    "gleamfc_lustre.component(init:, update:, view: gleamfc_shadow_view, options: options())",
  )
  assert string.contains(
    module,
    "gleamfc_lustre.register(component(), tag_name)",
  )
  assert string.contains(
    module,
    "gleamfc_component.render(component(), tag_name, attributes, children)",
  )
  assert string.contains(
    module,
    "const gleamfc_css = \"button.gleamfc-ui-c {\\n  color: red;\\n}\"",
  )
}

pub fn stateful_component_without_style_uses_view_test() {
  let source =
    "<script component=\"my-c\" args=\"m: Int\">\nfn init(_) { 1 }\nfn update(m, _) { m }\n</script><p />"
  let assert Ok(output) = compiler.compile(source:, path: "x", module_name: "x")
  assert string.contains(output.module, "view: view, options: [])")
  assert !string.contains(output.module, "gleamfc_shadow_view")
}

pub fn stateful_component_without_the_model_test() {
  let compile = fn(rest) {
    let source =
      "<script component=\"my-c\">\nfn init(_) { 1 }\nfn update(m, _) { m }\n</script>\n<slot></slot>"
      <> rest
    let assert Ok(output) =
      compiler.compile(source:, path: "x", module_name: "x")
    output.module
  }
  let plain = compile("")
  assert string.contains(plain, "pub fn view() {")
  assert string.contains(plain, "view: fn(_model) { view() }, options: [])")
  let styled = compile("<style>:host { display: block; }</style>")
  assert string.contains(styled, "fn gleamfc_shadow_view(_model) {")
  assert string.contains(styled, "gleamfc_css), view()])")
}

/// No rule needs the class, so the elements do not get it.
pub fn style_without_scoped_rules_has_no_scope_class_test() {
  let module = fn(style) {
    let source = "<p>a</p><style>" <> style <> "</style>"
    let assert Ok(output) =
      compiler.compile(source:, path: "x", module_name: "x")
    output.module
  }
  assert !string.contains(module(":host { color: red; }"), "gleamfc-x")
  assert !string.contains(module(":global(p) { color: red; }"), "gleamfc-x")
  assert string.contains(module("p { color: red; }"), "\"gleamfc-x\"")
  assert string.contains(
    module(":host { color: red; } p { top: 0; }"),
    "\"gleamfc-x\"",
  )
}

pub fn a_condition_with_a_pattern_test() {
  let module = fn(markup) {
    let assert Ok(output) =
      compiler.compile(source: markup, path: "x", module_name: "x")
    output.module
  }
  assert string.contains(
    module("{#if user is Some(name)}<b>{name}</b>{:else}<i />{/if}"),
    "case user {\nSome(name) -> gleamfc_element.element(\"b\", [], [gleamfc_element.text(name)])\n_ -> gleamfc_element.element(\"i\", [], [])\n}",
  )
  assert string.contains(
    module("{#if a}<b />{:else if n is 1 | 2 if b && c}<i />{/if}"),
    "False -> case n {\n1 | 2 if b && c -> gleamfc_element.element(\"i\", [], [])\n_ -> gleamfc_element.fragment([])\n}",
  )
  assert string.contains(
    module("<p {#if user is Some(name)}title={name}{/if} />"),
    "case user {\nSome(name) -> [gleamfc_attribute.attribute(\"title\", name)]\n_ -> []\n}",
  )
  // The value hides the view with the same name.
  assert string.contains(
    module(
      "{#if a is Some(row)}<.row row={row} />{/if}{#view row(row: Int)}<b />{/view}",
    ),
    "Some(row) -> gleamfc_row(row: row)",
  )
}

pub fn a_condition_can_have_the_name_is_test() {
  use code <- list.each([
    "is", "a && is", "is == a", "case is { True -> a False -> b }",
    "a == \" is Some \"", "a == \"b = 1\"", "check({ let a = 1 a })", "a <= 1",
    "a != b", "a // this is b, c = 1\n",
  ])
  let source = "{#if " <> code <> "}<b>a</b>{/if}"
  let assert Ok(output) = compiler.compile(source, "x", "x")
  assert string.contains(output.module, "True -> ")
}

pub fn a_wrong_condition_is_an_error_test() {
  let has = fn(condition) {
    message_of("{#if " <> condition <> "}<b>a</b>{/if}")
  }
  let write =
    "To match a pattern in a condition, write {#if user is Some(name)}."
  assert has("let Some(name) = user") == write
  assert has("let assert Some(name) = user") == write
  assert has("Some(name) = user") == write
  assert string.contains(has("count = 1"), "write ==")
  assert string.contains(has("count is other"), "matches each value")
  assert string.contains(has("count is _"), "matches each value")
  assert has("count is other if other > 3") == ""
  assert string.contains(has("a && b is Some(c)"), "after the pattern with if")
  assert string.contains(has("b is Some(c) && a"), "after the pattern with if")
  assert string.contains(has("b is Some(c) || a"), "after the pattern with if")
  assert has("b is Some(c) if a && c") == ""
  assert message_of("{#if a}b{:else if Some(name) = user}c{/if}") == write
  assert message_of("<p {#if Some(name) = user}id={name}{/if} />") == write
}

pub fn a_condition_with_a_pattern_keeps_its_positions_test() {
  let source =
    "{#if first(1) is Some(a) if second(2)}<b>{third(3)}</b>\n{:else if fourth(4)\n  is Ok(five)}<i />{/if}"
  assert mapped(source, "first(1)") == Ok(#(1, 6))
  assert mapped(source, "Some(a)") == Ok(#(1, 18))
  assert mapped(source, "second(2)") == Ok(#(1, 29))
  assert mapped(source, "third(3)") == Ok(#(1, 43))
  assert mapped(source, "fourth(4)") == Ok(#(2, 11))
  assert mapped(source, "Ok(five)") == Ok(#(3, 6))
}

pub fn a_condition_that_is_always_true_test() {
  let #(module, map) = map_for("{#if pair is #(a, b)}<b>{a <> b}</b>{/if}")
  let #(line, column) = last_position(module, "_ -> ")
  assert sourcemap.condition(map, #(line, column)) == Ok(#(#(1, 6), #(1, 9)))
  let message =
    sourcemap.condition_message(
      "warning: Unreachable pattern\n\nThis pattern cannot be reached as a previous pattern matches the same\nvalues.\n\nHint: It can be safely removed.\n",
    )
  assert string.starts_with(
    message,
    "warning: Unreachable pattern\n\nThe pattern",
  )
  assert string.contains(message, "{@let pattern = value}")
  assert !string.contains(message, "removed")
}

pub fn stateful_component_errors_test() {
  let compile = fn(attributes, body) {
    let source = "<script " <> attributes <> ">\n" <> body <> "\n</script><p />"
    let assert Error(Diagnostic(message:, ..)) =
      compiler.compile(source:, path: "x", module_name: "x")
    message
  }
  let both = "fn init(_) { 1 }\nfn update(m, _) { m }"
  assert string.contains(
    compile("component=\"Clicker\" args=\"m: Int\"", both),
    "hyphen",
  )
  assert string.contains(
    compile("component=\"my-c\" args=\"m: Int\"", "fn init(_) { 1 }"),
    "init and update",
  )
  assert string.contains(
    compile("component=\"my-c\" args=\"a: Int, b: Int\"", both),
    "only one parameter",
  )
  assert string.contains(
    compile(
      "component=\"my-c\" args=\"m: Int\"",
      both <> "\npub fn element() { 1 }",
    ),
    "must not define element",
  )
}

pub fn element_call_takes_html_attributes_test() {
  let assert Ok(nodes) =
    parse("<c.element start=\"3\" on:change={Changed}><b /></c.element>")
  let module =
    codegen.module(
      source_path: "x",
      script: "",
      views: [codegen.main_view("", nodes)],
      scope_class: Some("gleamfc-x"),
      stateful: None,
      optional: [],
    )
  assert string.contains(
    module,
    "c.element([gleamfc_attribute.attribute(\"start\", \"3\"), gleamfc_event.on_change(Changed), gleamfc_attribute.class(\"gleamfc-x\")], [gleamfc_element.element(\"b\"",
  )
}

// SOURCE MAP ------------------------------------------------------------------

const map_source =
  "<script args=\"user: User\">
pub type User {
  User(name: String)
}
</script>

<p class=\"greeting\">
  Hello, {user.name}!
</p>
"

fn map_for(source: String) -> #(String, sourcemap.SourceMap) {
  let assert Ok(output) =
    compiler.compile(source:, path: "src/hello.gleamfc", module_name: "hello")
  let map =
    sourcemap.new(
      generated: output.module,
      source:,
      script: output.script,
      views: output.views,
    )
  #(output.module, map)
}

/// The line and the column of the last occurrence of `part` in `text`.
fn last_position(text: String, part: String) -> #(Int, Int) {
  let lines = string.split(text, "\n")
  let assert Ok(#(line, index)) =
    lines
    |> list.index_map(fn(line, index) { #(line, index + 1) })
    |> list.filter(fn(pair) { string.contains(pair.0, part) })
    |> list.last
  let assert Ok(#(before, _)) = string.split_once(line, part)
  #(index, string.length(before) + 1)
}

pub fn maps_a_markup_position_to_the_component_file_test() {
  let #(module, map) = map_for(map_source)
  let #(line, column) = last_position(module, "user.name")
  assert sourcemap.lookup(map, line, column + 5) == Ok(#(8, 16))
}

pub fn maps_a_view_parameter_to_the_args_attribute_test() {
  let #(module, map) = map_for(map_source)
  let #(line, column) = last_position(module, "user: User")
  assert sourcemap.lookup(map, line, column) == Ok(#(1, 15))
}

pub fn maps_a_script_position_by_its_line_test() {
  let #(module, map) = map_for(map_source)
  let #(line, column) = last_position(module, "name: String")
  assert sourcemap.lookup(map, line, column) == Ok(#(3, 8))
}

pub fn generated_code_has_no_source_position_test() {
  let #(module, map) = map_for(map_source)
  let #(line, column) = last_position(module, "pub fn view(")
  assert sourcemap.lookup(map, line, column) == Error(Nil)
}

pub fn rewrites_a_gleam_error_to_the_component_file_test() {
  let #(module, map) = map_for(map_source)
  let #(line, column) = last_position(module, "user.name")
  let number = string.inspect(line)
  let output = "error: Unknown record field
   ┌─ /project/src/hello.gleam:" <> number <> ":" <> string.inspect(column + 5) <> "
   │
" <> number <> " │ x
   │ ^^^^ Did you mean `name`?
"
  let modules = [
    sourcemap.Module(
      generated_path: "src/hello.gleam",
      source_path: "src/hello.gleamfc",
      source: map_source,
      map:,
    ),
  ]
  assert sourcemap.rewrite(output, modules) == "error: Unknown record field
   ┌─ src/hello.gleamfc:8:16
   │
 8 │   Hello, {user.name}!
   │                ^^^^ Did you mean `name`?
"
}

pub fn keeps_a_location_in_other_modules_test() {
  let output = "   ┌─ /project/src/app.gleam:3:1\n"
  let #(_, map) = map_for(map_source)
  let modules = [
    sourcemap.Module(
      generated_path: "src/hello.gleam",
      source_path: "src/hello.gleamfc",
      source: map_source,
      map:,
    ),
  ]
  assert sourcemap.rewrite(output, modules) == output
}

/// Compiles `source` and maps the last occurrence of `part` in the module.
fn mapped(source: String, part: String) -> Result(#(Int, Int), Nil) {
  let #(module, map) = map_for(source)
  let #(line, column) = last_position(module, part)
  sourcemap.lookup(map, line, column)
}

pub fn maps_a_short_name_that_is_also_in_text_and_in_comments_test() {
  let source =
    "<!-- {name} -->\n<script args=\"name: String\"></script>\n<p title=\"name\">name: {name}</p>\n"
  assert mapped(source, "name })") == Ok(#(3, 24))
}

pub fn maps_code_after_a_script_tag_with_an_arrow_test() {
  let source =
    "<script args=\"f: fn(Int) -> String\">const a = 1</script><p>{f(1)}</p>"
  assert mapped(source, "f(1)") == Ok(#(1, 61))
  assert mapped(source, "f: fn(Int)") == Ok(#(1, 15))
}

pub fn maps_a_condition_of_a_class_test() {
  let source = "<script args=\"on: Bool\"></script>\n<p class:on={on}>on</p>"
  assert mapped(source, "on {") == Ok(#(2, 14))
}

pub fn an_error_on_generated_code_points_to_the_code_in_it_test() {
  let source = "<script args=\"on: Int\"></script>\n<p class:a={on}>x</p>"
  let #(module, map) = map_for(source)
  let #(line, column) = last_position(module, "case on {")
  let number = string.inspect(line)
  let output =
    "  ┌─ src/hello.gleam:"
    <> number
    <> ":"
    <> string.inspect(column)
    <> "\n  │\n"
    <> number
    <> " │ x\n  │ ^^^^^^^^^ Label"
  let modules = [
    sourcemap.Module(
      generated_path: "src/hello.gleam",
      source_path: "src/hello.gleamfc",
      source:,
      map:,
    ),
  ]
  assert sourcemap.rewrite(output, modules)
    == "  ┌─ src/hello.gleamfc:2:13\n  │\n2 │ <p class:a={on}>x</p>\n  │             ^^ Label"
}

// BUGS ------------------------------------------------------------------------

/// The generated module of a component with no script, or the error message.
fn module_of(source: String) -> String {
  case compiler.compile(source:, path: "a.gleamfc", module_name: "a") {
    Ok(output) -> output.module
    Error(diagnostic) -> diagnostic.message
  }
}

pub fn css_strings_can_have_braces_quotes_and_comments_test() {
  assert css.scope(".a::after { content: '}'; color: red } .b { top: 0 }", "x")
    == ".a.x::after {\n  content: '}';\n  color: red;\n}\n.b.x {\n  top: 0;\n}"
  assert css.scope(".a { content: \"/*\"; } .b { top: 0 }", "x")
    == ".a.x {\n  content: \"/*\";\n}\n.b.x {\n  top: 0;\n}"
  assert css.scope(".a { content: 'a;b' }", "x")
    == ".a.x {\n  content: 'a;b';\n}"
  assert css.scope_selectors("[title=\"a,  }b\"] > i", "x")
    == "[title=\"a,  }b\"] > i.x"
}

pub fn css_at_rules_without_a_space_are_scoped_test() {
  assert css.scope("@media(width > 1px) { .a { top: 0 } }", "x")
    == "@media(width > 1px) {\n  .a.x {\n    top: 0;\n  }\n}"
}

pub fn css_host_and_escapes_test() {
  assert css.scope_selectors(":host, :host(.on) p", "x")
    == ":host, :host(.on) p.x"
  assert css.scope_selectors(".a\\+b, .sm\\:before", "x")
    == ".a\\+b.x, .sm\\:before.x"
}

pub fn svg_elements_have_the_svg_namespace_test() {
  let module =
    module_of("<svg><a><path /></a><foreignObject><p /></foreignObject></svg>")
  let svg = "namespaced(\"http://www.w3.org/2000/svg\", "
  assert string.contains(module, svg <> "\"svg\"")
  assert string.contains(module, svg <> "\"a\"")
  assert string.contains(module, svg <> "\"path\"")
  assert string.contains(module, ".element(\"p\"")
  // The root of an icon component can be a part of an SVG.
  assert string.contains(module_of("<g />"), svg <> "\"g\"")
  assert string.contains(module_of("<a />"), ".element(\"a\"")
}

pub fn boolean_attributes_take_a_bool_test() {
  assert string.contains(
    module_of("<input disabled={a} required value={b} />"),
    "[gleamfc_attribute.disabled(a), gleamfc_attribute.attribute(\"required\", \"\"), gleamfc_attribute.attribute(\"value\", b)]",
  )
}

pub fn aria_attributes_take_a_bool_test() {
  assert string.contains(
    module_of("<p aria-hidden={a} aria-multiselectable={b} />"),
    "[gleamfc_attribute.aria_hidden(a), gleamfc_attribute.aria_multiselectable(b)]",
  )
  assert string.contains(
    module_of("<p aria-pressed={a} />"),
    "gleamfc_attribute.aria_pressed(case a {\nTrue -> \"true\"\nFalse -> \"false\"\n})",
  )
  // In quotes, the value is a String.
  assert string.contains(
    module_of(
      "<p aria-pressed=\"{a}\" aria-hidden='{b}' aria-checked=\"mixed\" />",
    ),
    "[gleamfc_attribute.attribute(\"aria-pressed\", a), gleamfc_attribute.attribute(\"aria-hidden\", b), gleamfc_attribute.attribute(\"aria-checked\", \"mixed\")]",
  )
  // The other ARIA attributes are a String too.
  assert string.contains(
    module_of("<p aria-current={a} aria-label={b} />"),
    "[gleamfc_attribute.attribute(\"aria-current\", a), gleamfc_attribute.attribute(\"aria-label\", b)]",
  )
}

pub fn conditional_class_test() {
  assert string.contains(
    module_of("<p class=\"a\" class:is-on={on} class:b={b} id=\"c\" />"),
    "[gleamfc_attribute.class(\"a\" <> case on {
True -> \" is-on\"
False -> \"\"
} <> case b {
True -> \" b\"
False -> \"\"
}), gleamfc_attribute.attribute(\"id\", \"c\")]",
  )
  // The value of `class` can be any expression.
  assert string.contains(
    module_of("<p class={a |> f} class:b={b} />"),
    "class({ a |> f } <> case b {",
  )
  // Without a `class` directly before it, the class is an attribute.
  assert string.contains(
    module_of("<p class=\"a\" id=\"c\" class:b={b} />"),
    "\"c\"), gleamfc_attribute.class(case b {
True -> \"b\"
",
  )
  assert string.contains(module_of("<p class:on />"), "needs a Bool in braces")
}

pub fn comments_in_expressions_test() {
  let assert Ok([Expression(code)]) =
    parse("{\n// don't stop }\nname // the \"name\n}")
  assert code == "// don't stop }\nname // the \"name\n"
  let assert Ok([Expression("\"http://a\"")]) = parse("{\"http://a\"}")
}

pub fn block_tags_can_have_line_breaks_test() {
  let assert Ok([If([#("a", _), #("b", _)], _)]) =
    parse("{#if\n  a}1{:else\n if\n b}2{/if}")
  let assert Ok([Each("xs", "x", Some("i"), Some("k"), _, _)]) =
    parse("{#each xs\n  as x, i\n  (k)}1{/each}")
}

pub fn a_tuple_can_start_an_expression_test() {
  let assert Ok([Expression("#(a, b).0")]) = parse("{#(a, b).0}")
}

pub fn blocks_in_pre_keep_whitespace_test() {
  let assert Ok([Element("pre", _, [If([#("a", [Text(content)])], [])])]) =
    parse("<pre>{#if a}\n  one\n{/if}</pre>")
  assert content == "\n  one\n"
}

pub fn a_closing_tag_can_have_a_space_test() {
  let assert Ok([Element("div", [], [])]) = parse("<div></div\n>")
}

pub fn unknown_character_reference_is_an_error_test() {
  let assert Error(Diagnostic(message:, line:, column:)) =
    parse("<p>\n a &nope; b</p>")
  assert string.starts_with(message, "Unknown character reference &nope;.")
  assert #(line, column) == #(2, 4)
}

pub fn component_calls_must_be_valid_gleam_test() {
  assert string.contains(
    module_of("<b.view data-id=\"x\" />"),
    "data-id is not a Gleam argument name",
  )
  assert string.contains(
    module_of("<b.view type=\"x\" />"),
    "type is not a Gleam argument name",
  )
  assert string.contains(module_of("<my-b.view />"), "a module and a function")
}

pub fn a_block_in_an_attribute_is_an_error_test() {
  assert string.contains(
    module_of("<p class=\"{#if a}x{/if}\" />"),
    "A control block is not permitted in a value",
  )
}

// CONDITIONAL ATTRIBUTES ------------------------------------------------------

pub fn an_if_in_a_tag_is_the_rest_of_the_list_test() {
  let has = fn(source, code) {
    assert string.contains(module_of(source), code)
  }
  has(
    "<p id=\"i\" {#if a}title=\"b\" hidden{/if} />",
    "[gleamfc_attribute.attribute(\"id\", \"i\"), ..case a {\nTrue -> [gleamfc_attribute.attribute(\"title\", \"b\"), gleamfc_attribute.attribute(\"hidden\", \"\")]\nFalse -> []\n}]",
  )
  has(
    "<p {#if a}id=\"b\"{:else if c}id=\"d\"{:else}id=\"e\"{/if}></p>",
    "\"p\", case a {\nTrue -> [gleamfc_attribute.attribute(\"id\", \"b\")]\nFalse -> case c {\nTrue -> [gleamfc_attribute.attribute(\"id\", \"d\")]\nFalse -> [gleamfc_attribute.attribute(\"id\", \"e\")]\n}\n}, [",
  )
  has(
    "<p {#if a}id=\"b\" {#if c}lang=\"d\"{/if}{/if} />",
    "True -> [gleamfc_attribute.attribute(\"id\", \"b\"), ..case c {\nTrue -> [gleamfc_attribute.attribute(\"lang\", \"d\")]",
  )
  has("<x.element {#if a}id=\"b\"{/if} />", "x.element(case a {")
}

pub fn other_places_of_an_if_in_a_tag_make_one_list_test() {
  let module =
    module_of("<p {#if a}id=\"b\"{/if} lang=\"c\" {#if d}{e}{/if} />")
  assert string.contains(module, "import gleam/list as gleamfc_list")
  assert string.contains(
    module,
    "gleamfc_list.flatten([case a {\nTrue -> [gleamfc_attribute.attribute(\"id\", \"b\")]\nFalse -> []\n}, [gleamfc_attribute.attribute(\"lang\", \"c\")], case d {\nTrue -> [e]\nFalse -> []\n}])",
  )
}

pub fn a_list_of_attributes_in_a_tag_test() {
  let has = fn(source, code) {
    assert string.contains(module_of(source), code)
  }
  has("<p {..a} />", "(\"p\", a, [])")
  has("<p {.. f(a) }{b} />", "gleamfc_list.flatten([f(a), [b]])")
  has("<p {b} {..a |> f} />", "[b, ..a |> f]")
  has("<p {#if a}{..b}{/if} />", "True -> b\n")
  assert mapped("<p\n  {..second(2)} />", "second(2)") == Ok(#(2, 6))
  assert mapped("<p id=\"a\"\n  {..second} />", "second") == Ok(#(2, 6))
  assert string.contains(message_of("<p {..} />"), "Expected a list")
  assert string.contains(message_of("<x.view {..a} />"), "not permitted")
  assert unused("<p {..a} /><style>.c { x: y; }</style>") == []
}

pub fn a_default_value_is_a_function_of_lustre_test() {
  let has = fn(source, code) {
    assert string.contains(module_of(source), code)
  }
  has("<input default_value=\"a{b}\" />", ".default_value(\"a\" <> { b })")
  has("<input {#if a}default_checked={b}{/if} />", ".default_checked(b)")
  has("<option default_selected>a</option>", ".default_selected(True)")
  has(
    "<textarea default_value={a} rows=\"2\"></textarea>",
    "\"textarea\", [gleamfc_attribute.attribute(\"rows\", \"2\")], [gleamfc_element.text(a)])",
  )
  // A custom element can have an attribute with this name.
  has("<x-y default_value={a} />", ".attribute(\"default_value\", a)")
  let bad = fn(markup, part) {
    assert string.contains(message_of(markup), part)
  }
  bad("<select default_value={a} />", "attribute default_selected")
  bad("<textarea {#if a}default_value={b}{/if} />", "not permitted in {#if}")
  bad("<textarea default_value={b}>c</textarea>", "Use only one of")
  bad("<textarea value={a} default_value={b} />", "Use only one of")
  bad("<input defaultValue={b} />", "Use default_value")
  assert mapped(
      "<textarea\n  default_value={second(2)}\n  rows={r} />",
      "second(2)",
    )
    == Ok(#(2, 18))
}

pub fn hints_work_for_the_messages_in_the_editor_test() {
  // A message in the editor has no `error: `, and a type can have a module.
  let types = fn(expected, found) {
    "Type mismatch\n\nExpected type:\n\n    "
    <> expected
    <> "\n\nFound type:\n\n    "
    <> found
    <> "\n"
  }
  let assert Ok(hint) =
    sourcemap.hint(types(
      "List(attribute.Attribute(Msg))",
      "List(List(attribute.Attribute(a)))",
    ))
  assert string.contains(hint, "{..attributes}")
  assert sourcemap.hint(types("Attribute(a)", "List(b.Attribute(a))"))
    == Ok(hint)
  assert sourcemap.hint(types("List(a.Attribute(a))", "a.Attribute(a)"))
    == Error(Nil)
  let unknown = "Unknown module\n\nNo module has been found with the name "
  let assert Ok(hint) = sourcemap.hint(unknown <> "`model`.")
  assert string.contains(hint, "args=\"model: Model\"")
  assert sourcemap.hint(unknown <> "`other`.") == Error(Nil)
}

pub fn a_list_without_dots_has_a_hint_test() {
  let assert Ok(hint) =
    sourcemap.hint(
      "error: Type mismatch\n\nExpected type:\n\n    Attribute(a)\n\nFound type:\n\n    List(Attribute(b))\n",
    )
  assert string.contains(hint, "{..attributes}")
}

pub fn an_element_in_braces_has_a_hint_test() {
  let render =
    Ok("Hint: {...} shows text. To show an element, write {@render ...}.")
  assert sourcemap.hint(
      "error: Type mismatch\n\nExpected type:\n\n    String\n\nFound type:\n\n    gleamfc_element.Element(a)\n",
    )
    == render
  assert sourcemap.hint(
      "error: Type mismatch\n\nThe <> operator expects arguments of this type:\n\n    String\n\nBut this argument has this type:\n\n    Element(Msg)\n",
    )
    == render
  assert sourcemap.hint(
      "error: Type mismatch\n\nExpected type:\n\n    String\n\nFound type:\n\n    List(Element(a))\n",
    )
    == Error(Nil)
}

pub fn a_missing_import_of_option_has_a_hint_test() {
  let hint =
    Ok(
      "Hint: Add this import to the script:\nimport gleam/option.{type Option, None, Some}",
    )
  let type_ = "The type `Option` is not defined or imported in this module.\n"
  let constructor = fn(name) {
    "The custom type variant constructor `" <> name <> "` is not in scope here."
  }
  assert sourcemap.hint("error: Unknown type\n\n" <> type_) == hint
  assert sourcemap.hint("Unknown type\n" <> type_) == hint
  assert sourcemap.hint("error: Unknown variable\n\n" <> constructor("Some"))
    == hint
  assert sourcemap.hint("Unknown variable\n" <> constructor("None")) == hint
  assert sourcemap.hint("Unknown variable\n" <> constructor("Someone"))
    == Error(Nil)
}

pub fn messages_have_the_usual_names_of_modules_test() {
  let output =
    sourcemap.rewrite(
      "error: Type mismatch\n  ┌─ src/a.gleam:1:1\n  │\n1 │ gleamfc_element.none()\n  │ ^^^\n\n    List(gleamfc_element.Element(gleamfc_decode.Decoder(a)))",
      [],
    )
  assert string.contains(output, "1 │ gleamfc_element.none()")
  assert string.ends_with(
    output,
    "    List(element.Element(decode.Decoder(a)))",
  )
}

pub fn a_missing_model_has_a_hint_test() {
  let assert Ok(hint) =
    sourcemap.hint(
      "error: Unknown module\n\nNo module has been found with the name `model`.\n",
    )
  assert string.contains(hint, "args=\"model: Model\"")
  assert sourcemap.hint(
      "error: Unknown module\n\nNo module has been found with the name `int`.\n",
    )
    == Error(Nil)
}

pub fn an_if_in_a_tag_with_an_error_test() {
  let bad = fn(markup, part) {
    assert string.contains(message_of(markup), part)
  }
  bad("<p {#if a}id=\"b\" />", "{/if}")
  bad("<p {#if a}id=\"b\"{/each} />", "{/if}")
  bad("<p id=\"b\"{/if} />", "has no open {#if}")
  bad("<p {:else} />", "has no open {#if}")
  bad("<p {#each a as b}{b}{/each} />", "{#if} is the only control block")
  bad("<p {@let a = b} />", "{#if} is the only control block")
  bad("<p {#if a}b{else}c{/if} />", "Write {:else}")
  bad("<p {#if a}b{#else}c{/if} />", "Write {:else}")
  bad("<p {if a}b{/if} />", "Write {#if condition}")
  assert message_of("<p {#(a, b).0} {// c\n d} />") == ""
  bad("<p id={#if a}b{/if} />", "Put {#if} around the full attribute")
  bad("<x.view {#if a}b=\"c\"{/if} />", "not permitted in a component call")
  bad("<.x {#if a}b=\"c\"{/if} />", "not permitted in a component call")
  bad("<textarea {#if a}value={b}{/if} />", "value of a <textarea>")
  bad("<select {#if a}value={b}{/if} />", "<select> has no value")
}

pub fn an_if_in_a_tag_keeps_its_positions_test() {
  let source =
    "<p {#if first(1)}\n  title={second(2)}\n{:else if third(3)}\n  lang={fourth(4)}\n{/if} />"
  assert mapped(source, "first(1)") == Ok(#(1, 9))
  assert mapped(source, "second(2)") == Ok(#(2, 10))
  assert mapped(source, "third(3)") == Ok(#(3, 11))
  assert mapped(source, "fourth(4)") == Ok(#(4, 9))
}

pub fn classes_in_an_if_of_a_tag_are_known_test() {
  let markup =
    "<p {#if a}class=\"card\"{:else}class:wide={b} id=\"i\"{/if} id=\"j\" />"
  assert unused(
      markup <> "<style>.card, .wide, #i, #j, .none { x: y; }</style>",
    )
    == [#(".none", 1, string.length(markup) + 30)]
  assert misspelled_classes(
      "<p {#if a}class=\"crad\"{/if} />\n<style>.card { x: y; }</style>",
    )
    == [#("crad, but it has a rule for card.", 1, 18)]
}

pub fn statements_in_braces_are_a_block_test() {
  assert string.contains(
    module_of("<p>{let a = b\n a}</p>"),
    ".text({ let a = b\n a })",
  )
}

// NESTED CSS ------------------------------------------------------------------

pub fn nested_css_rules_are_scoped_test() {
  assert css.scope(
      ".a { top: 0; .b { left: 0 } &:hover, .c & { left: 1px } > p { left: 2px } }",
      "x",
    )
    == ".a.x {
  top: 0;
  .b:where(.x) {
    left: 0;
  }
  &:hover, .c & {
    left: 1px;
  }
  > p:where(.x) {
    left: 2px;
  }
}"
}

pub fn nested_css_at_rules_are_scoped_test() {
  assert css.scope(
      ".a { @media (width > 1px) { top: 0; i { top: 1px } } }",
      "x",
    )
    == ".a.x {\n  @media (width > 1px) {\n    top: 0;\n    i:where(.x) {\n      top: 1px;\n    }\n  }\n}"
}

pub fn css_rules_in_a_host_rule_have_the_scope_class_test() {
  assert css.scope(":host { p { top: 0 } }", "x")
    == ":host {\n  p.x {\n    top: 0;\n  }\n}"
}

pub fn css_rules_in_a_global_rule_are_global_test() {
  assert css.scope(":global(.a) { .b { top: 0 } }", "x")
    == ".a {\n  .b {\n    top: 0;\n  }\n}"
  assert css.scope(".a { :global(.b) { top: 0 } }", "x")
    == ".a.x {\n  .b {\n    top: 0;\n  }\n}"
}

pub fn css_custom_property_with_braces_is_a_declaration_test() {
  assert css.scope(".a { --x: { b: c }; top: 0 }", "x")
    == ".a.x {\n  --x: { b: c };\n  top: 0;\n}"
}

pub fn css_line_break_in_a_string_stays_test() {
  assert css.scope("@media print { .a { content: 'b\\\nc' } }", "x")
    == "@media print {\n  .a.x {\n    content: 'b\\\nc';\n  }\n}"
}

// NESTING ---------------------------------------------------------------------

/// The message of the error for the markup, or an empty string.
fn message_of(markup: String) -> String {
  case template.parse(markup, 1, 1) {
    Ok(_) -> ""
    Error(diagnostic) -> diagnostic.message
  }
}

pub fn markup_that_a_browser_changes_is_an_error_test() {
  let bad = fn(markup, start) {
    assert string.starts_with(message_of(markup), start)
  }
  bad("<svg><g><div /></g></svg>", "<div> is not permitted in <svg>")
  bad("<table><tr></tr></table>", "<tr> is not permitted directly in <table>")
  bad("<div><td>a</td></div>", "<td> is not permitted directly in <div>")
  bad("<table>{name}</table>", "Text is not permitted directly in <table>")
  bad("<p>a<div>b</div></p>", "<div> is not permitted in <p>")
  bad("<p><b><ul></ul></b></p>", "<ul> is not permitted in <p>")
  bad("<a><b><a>x</a></b></a>", "<a> is not permitted in <a>")
  bad("<li><div><li></li></div></li>", "<li> is not permitted in <li>")
  bad("<h1><h2>a</h2></h1>", "<h2> is not permitted in <h1>")
  // A control block does not change the parent.
  bad("<table>{#if a}<tr></tr>{/if}</table>", "<tr> is not permitted")
  let assert Error(Diagnostic(line: 2, column: 3, ..)) =
    template.parse("<p>\n  <div></div>\n</p>", 1, 1)
}

pub fn markup_that_a_browser_keeps_is_valid_test() {
  let good = fn(markup) {
    assert message_of(markup) == ""
  }
  good("<table> <tbody> <tr> <td><p>a</p></td> </tr> </tbody> </table>")
  good("<ul><li>a<ul><li>b</li></ul></li></ul>")
  good("<button><p>a</p></button>")
  good("<math><mtext><b>a</b></mtext></math>")
  good(
    "<svg><a><title>a</title></a><foreignObject><p>b</p></foreignObject></svg>",
  )
  good(
    "<table><tbody>{#each rows as r}<tr><td>{r}</td></tr>{/each}</tbody></table>",
  )
  // The parent is unknown at the root of a component and in a call.
  good("<tr><td>a</td></tr>")
  good("<table><row.view><tr><td>a</td></tr></row.view></table>")
}

// SLOTS -----------------------------------------------------------------------

pub fn slots_become_labeled_arguments_test() {
  let markup =
    "<panel.view kind=\"a\"> {#slot title}<b>T</b>{/slot} {#slot row as item, i}<i>{item}</i>{/slot} </panel.view>"
  assert template.parse(markup, 1, 1)
    == Ok([
      Call("panel.view", [Value("kind", [Literal("a")])], [
        Slot("title", [], [Element("b", [], [Text("T")])]),
        Slot("row", ["item", "i"], [Element("i", [], [Expression("item")])]),
      ]),
    ])
  let module = module_of(markup)
  assert string.contains(module, "title: gleamfc_element.element(\"b\"")
  assert string.contains(module, "row: fn(item, i) {")
  assert !string.contains(module, "children:")
}

pub fn slots_and_children_test() {
  let module =
    module_of("<panel.view>{#slot title}{/slot}<p>a</p>{name}</panel.view>")
  assert string.contains(module, "title: gleamfc_element.fragment([])")
  assert string.contains(module, "children: [gleamfc_element.element(\"p\"")
}

pub fn wrong_slots_are_errors_test() {
  let bad = fn(markup, part) {
    assert string.contains(message_of(markup), part)
  }
  bad("<p>{#slot a}{/slot}</p>", "directly in a component call")
  bad(
    "<a.view>{#if b}{#slot a}{/slot}{/if}</a.view>",
    "directly in a component",
  )
  bad("<a.view>{#slot b}{#slot a}{/slot}{/slot}</a.view>", "directly in a")
  bad("<a.view>{#slot}{/slot}</a.view>", "Expected {#slot name}")
  bad("<a.view>{#slot B}{/slot}</a.view>", "Expected {#slot name}")
  bad("<a.view>{#slot b as #(c, d)}{/slot}</a.view>", "Expected {#slot name}")
  bad("<a.view>{#slot children}{/slot}</a.view>", "Write the children directly")
  bad("<a.view>{#slot b}{/slot}{#slot b}{/slot}</a.view>", "two values")
  bad("<a.view b=\"c\">{#slot b}{/slot}</a.view>", "two values")
  bad("<a.element>{#slot b}{/slot}</a.element>", "slot=\"name\"")
  bad("<a.view>{#slot b}<p>a</p></a.view>", "{/slot}")
}

pub fn source_map_finds_argument_names_test() {
  let source =
    "<p>titel</p>\n<a.view labl=\"x\">\n{#slot titel as n}{n}{/slot}\n</a.view>"
  let assert Ok(output) =
    compiler.compile(source:, path: "src/b.gleamfc", module_name: "b")
  let map =
    sourcemap.new(
      generated: output.module,
      source:,
      script: output.script,
      views: output.views,
    )
  let place = fn(text) {
    let assert Ok(#(before, _)) = string.split_once(output.module, text)
    let lines = string.split(before, "\n")
    let assert Ok(last) = list.last(lines)
    sourcemap.lookup(map, list.length(lines), string.length(last) + 1)
  }
  assert place("labl:") == Ok(#(2, 9))
  assert place("titel:") == Ok(#(3, 8))
  assert place("n) {") == Ok(#(3, 17))
}

pub fn attribute_expression_can_start_with_a_comment_test() {
  assert message_of("<p title={// note\n a}></p>") == ""
  assert string.contains(message_of("<p title={/slot}></p>"), "control block")
}

// EVENT MODIFIERS -------------------------------------------------------------

pub fn event_modifiers_test() {
  let markup = "<a on:click.prevent_default={Go} on:x.debounce(300)={d}></a>"
  assert template.parse(markup, 1, 1)
    == Ok([
      Element(
        "a",
        [
          Event("click", [PreventDefault], Some("Go")),
          Event("x", [Debounce(300)], Some("d")),
        ],
        [],
      ),
    ])
  let module =
    module_of(
      "<i on:click.stop_propagation.throttle(50)={Go} on:x.debounce(1)={d} />",
    )
  assert string.contains(
    module,
    "gleamfc_event.throttle(gleamfc_event.stop_propagation(gleamfc_event.on_click(Go)), 50)",
  )
  assert string.contains(
    module,
    "gleamfc_event.debounce(gleamfc_event.on(\"x\", gleamfc_decode.success(d)), 1)",
  )
}

pub fn wrong_event_modifiers_are_errors_test() {
  let bad = fn(name) {
    let message = message_of("<a on:click." <> name <> "={Go}></a>")
    assert string.starts_with(message, "Unknown event modifier: ")
  }
  bad("prevent")
  bad("debounce")
  bad("debounce()")
  bad("debounce(a)")
  bad("debounce(-1)")
  bad("debounce(10")
  bad("")
}

// EMPTY LISTS -----------------------------------------------------------------

pub fn each_with_else_test() {
  let assert Ok([Each("xs", "x", None, None, body, otherwise)]) =
    template.parse("{#each xs as x}<b />{:else} none {/each}", 1, 1)
  assert body == [Element("b", [], [])]
  assert otherwise == [Text(" none ")]
  let module = module_of("{#each xs as x (x)}<b />{:else}<i />{/each}")
  assert string.contains(module, "case gleamfc_list.map(xs, fn(x) {")
  assert string.contains(module, "[] -> gleamfc_element.element(\"i\"")
  assert string.contains(
    module,
    "gleamfc_items -> gleamfc_keyed.fragment(gleamfc_items)",
  )
  assert string.contains(
    message_of("{#each xs as x}{:else if a}{/each}"),
    "Expected {:else} or {/each}",
  )
  assert string.contains(
    message_of("{#each xs as x}{:else}{:else}{/each}"),
    "Expected {/each}",
  )
}

// LET -------------------------------------------------------------------------

pub fn let_binds_a_name_for_its_siblings_test() {
  assert template.parse("<p>\n{@let a = b}\n{@let #(c, d) = a} {c}</p>", 1, 1)
    == Ok([
      Element("p", [], [Let("a = b"), Let("#(c, d) = a"), Expression("c")]),
    ])
  let module = module_of("<p>{@let a = b}{a}</p>")
  assert string.contains(module, "{\nlet a = b\n[gleamfc_element.text(a)]\n}")
}

pub fn let_at_the_root_and_in_blocks_test() {
  assert string.contains(
    module_of("{@let a = b}<p />"),
    "pub fn view() {\nlet a = b\ngleamfc_element.element(\"p\"",
  )
  assert string.contains(
    module_of("{#each xs as x}{@let y = x}{y}{/each}"),
    "fn(x) {\nlet y = x\ngleamfc_element.fragment([gleamfc_element.text(y)])\n}",
  )
  assert string.contains(
    module_of("{#if a}{@let b = c}{/if}"),
    "True -> {\nlet b = c\ngleamfc_element.fragment([])\n}",
  )
}

pub fn wrong_let_is_an_error_test() {
  let bad = fn(markup, part) {
    assert string.contains(message_of(markup), part)
  }
  bad("{@let a}", "Expected {@let name = value}")
  bad("{@let a == b}", "Expected {@let name = value}")
  bad("<p>a{@let b = c}</p>", "Put {@let} before all other content")
  bad("<a.view>{@let b = c}</a.view>", "directly in a component call")
  bad("{@letter}", "Unknown tag")
  let assert Error(diagnostic) =
    sfc.parse("<p />\n<style></style>\n{@let a = b}")
  assert diagnostic.line == 3
  let assert Ok(_) = sfc.parse("<!-- a -->\n<style></style>\n{@let a = b}\n{a}")
}

pub fn let_does_not_add_a_line_to_pre_test() {
  let assert Ok([Element("pre", [], [Let("a = b"), Text("  c")])]) =
    template.parse("<pre>\n{@let a = b}\n  c</pre>", 1, 1)
}

// FORM CONTROLS ---------------------------------------------------------------

pub fn textarea_has_its_value_as_text_test() {
  let module = module_of("<textarea value={a} id=\"x\" on:input={T} />")
  assert string.contains(
    module,
    "gleamfc_html.textarea([gleamfc_attribute.attribute(\"id\", \"x\"), gleamfc_event.on_input(T)], a)",
  )
  assert string.contains(module, "import lustre/element/html as gleamfc_html")
  assert string.contains(
    module_of("<textarea>a {b}</textarea>"),
    "gleamfc_html.textarea([], \"a \" <> { b })",
  )
  // A static text is only the first value. The user owns the field.
  assert string.contains(
    module_of("<textarea>a</textarea>"),
    "gleamfc_element.element(\"textarea\", [], [gleamfc_element.text(\"a\")])",
  )
  assert string.contains(
    message_of("<textarea value={a}>b</textarea>"),
    "two values",
  )
}

pub fn textarea_value_keeps_its_source_position_test() {
  let source =
    "<textarea id={a} value={text} title={b} on:input={Typed}></textarea>\n<p title={b}>{a}{text}</p>"
  let assert Ok(output) = compiler.compile(source:, path: "a", module_name: "a")
  let map =
    sourcemap.new(
      generated: output.module,
      source:,
      script: output.script,
      views: output.views,
    )
  let place = fn(before, code) {
    let assert Ok(#(start, _)) =
      string.split_once(output.module, before <> code)
    let lines = string.split(start <> before, "\n")
    let assert Ok(last) = list.last(lines)
    sourcemap.lookup(map, list.length(lines), string.length(last) + 1)
  }
  assert place("\"id\", ", "a)") == Ok(#(1, 15))
  assert place("\"title\", ", "b)") == Ok(#(1, 38))
  assert place("on_input(", "Typed") == Ok(#(1, 51))
  assert place("], ", "text)") == Ok(#(1, 25))
  assert place("[gleamfc_element.text({ ", "a }") == Ok(#(2, 15))
}

pub fn select_with_a_value_is_an_error_test() {
  assert string.starts_with(
    message_of("<select value={a}></select>"),
    "<select> has no value attribute",
  )
  assert message_of("<select id={a}></select>") == ""
}

pub fn text_only_elements_have_no_markup_test() {
  let bad = fn(markup) {
    assert string.contains(message_of(markup), "can have only text")
  }
  bad("<textarea><b /></textarea>")
  bad("<title>{#if a}b{/if}</title>")
  bad("<title>{@render a}</title>")
  assert message_of("<title>a {b}</title>") == ""
  assert message_of("<svg><title>{#if a}b{/if}</title></svg>") == ""
}

// ATTRIBUTES OF SVELTE AND REACT ----------------------------------------------

pub fn style_property_test() {
  assert string.contains(
    module_of("<p style:width=\"{a}%\" style:--x={b} />"),
    "[gleamfc_attribute.style(\"width\", { a } <> \"%\"), gleamfc_attribute.style(\"--x\", b)]",
  )
  assert string.contains(message_of("<p style:width />"), "needs a value")
}

pub fn attributes_with_no_effect_are_errors_test() {
  let bad = fn(attribute, start) {
    assert string.starts_with(message_of("<p " <> attribute <> " />"), start)
  }
  bad("className=\"a\"", "Use class")
  bad("htmlFor=\"a\"", "Use for")
  bad("bind:value={a}", "gleamfc has no bind:value")
  bad("use:tip", "gleamfc has no use:")
  bad("onclick={A}", "For an event handler, use on:click")
  bad("onClick={A}", "For an event handler, use on:click")
  // Valid HTML, and arguments of a component with each name.
  assert message_of("<p onclick=\"alert(1)\" only={a} />") == ""
  assert message_of("<svg xlink:href={a} />") == ""
  assert message_of("<a.view onclick={A} on_press={B} />") == ""
}

// EVENTS WITH NO HANDLER ------------------------------------------------------

pub fn event_with_only_modifiers_test() {
  let module = module_of("<form on:submit.prevent_default></form>")
  assert string.contains(
    module,
    "gleamfc_event.prevent_default(gleamfc_modifiers.only(\"submit\"))",
  )
  assert string.contains(module, "import gleamfc/event as gleamfc_modifiers")
  let bad = fn(attribute) {
    assert string.starts_with(
      message_of("<p " <> attribute <> " />"),
      "An event handler needs",
    )
  }
  bad("on:click")
  bad("on:input.debounce(300)")
  bad("on:click.prevent_default=\"a\"")
}

// LISTS OF ELEMENTS -----------------------------------------------------------

pub fn render_accepts_a_list_parameter_test() {
  let module = fn(args) {
    module_of("<script args=\"" <> args <> "\"></script><p>{@render rows}</p>")
  }
  assert string.contains(
    module("a: Int, rows: List(Element(msg))"),
    "[gleamfc_element.fragment(rows)]",
  )
  assert string.contains(
    module("in rows: List(Element(msg))"),
    "[gleamfc_element.fragment(rows)]",
  )
  assert string.contains(module("rows: Element(msg)"), "[rows]")
}

// UNUSED SELECTORS ------------------------------------------------------------

/// The selectors with a warning, with their positions.
fn unused(source: String) -> List(#(String, Int, Int)) {
  let assert Ok(output) = compiler.compile(source:, path: "a", module_name: "a")
  use warning <- list.map(output.warnings)
  let assert Ok(#(_, rest)) = string.split_once(warning.message, "selector ")
  let assert Ok(#(selector, _)) = string.split_once(rest, ". For")
  #(selector, warning.line, warning.column)
}

pub fn unused_selectors_have_a_warning_test() {
  assert unused(
      "<p class=\"a\" class:on={x} id=\"i\"><b /></p>\n<style>\n/* .no\n */ .no, .a:hover { x: y; }\n:root { x: y; }\n@media (width > 1px) { .a > i { x: y; } }\n.a { &.on { x: y; } &.off { x: y; } }\n#i, #j, B, *, [x=\".q\"]::before { x: y; }\n</style>",
    )
    == [
      #(".no", 4, 5),
      #(":root", 5, 1),
      #(".a > i", 6, 24),
      #("&.off", 7, 21),
      #("#j", 8, 5),
    ]
}

pub fn a_selector_that_can_match_has_no_warning_test() {
  let none = fn(markup, css) {
    assert unused(markup <> "<style>" <> css <> "</style>") == []
  }
  none("<p class=\"a {b}\" />", ".c { x: y; }")
  none("<p {b} />", ".c, #d { x: y; }")
  none("<p {attribute.class(b)} />", ".c { x: y; }")
  assert unused("<p {attribute.value(b)} /><style>.c { x: y; }</style>")
    == [#(".c", 1, 34)]
  none("<x.element class=\"c\" />", "x-y.c { x: y; }")
  none("{#if a}<i />{:else}<b />{/if}", "i, b { x: y; }")
  none("<x.view>{#slot a}<i />{/slot}<b /></x.view>", "i, b { x: y; }")
  none("<p />", ":global(body), :global(.a) i { x: y; .b { x: y; } }")
  none("<p />", ":host, ::slotted(b), .a\\:b, .out p { x: y; }")
  none(
    "<p />",
    "@keyframes k { from { x: y; } } p { animation: k 1s; --z: { .q {} }; }",
  )
  // A global style is not scoped.
  let assert Ok(output) =
    compiler.compile("<p /><style global>.a { x: y; }</style>", "a", "a")
  assert output.warnings == []
}

pub fn imports_are_at_the_start_of_the_css_file_test() {
  assert css.bundle([
      #("a", ".a {\n  x: y;\n}"),
      #("b", "@import url(\"b.css\");\n.b {\n  x: y;\n}"),
      #("c", ""),
    ])
    == "/* b */\n@import url(\"b.css\");\n/* a */\n.a {\n  x: y;\n}\n/* b */\n.b {\n  x: y;\n}\n"
}

pub fn warning_format_test() {
  assert diagnostic.warning_to_string(Diagnostic("bad", 1, 1), "a", "x")
    == "a:1:1: warning: bad\n1 | x\n    ^"
}

// OPTIONAL ARGUMENTS ----------------------------------------------------------

const optional_button =
  "<script args='label: String, size width: Int = one, kind: String = \"a, =b\", on: fn(a) -> b = fn(x) { x }, children: List(Element(m)) = []'>\nconst one = 1\n</script>\n<b />"

/// Compiles a file that calls `optional_button` as the module `ui/button`.
fn compile_call(source: String) -> compiler.Output {
  let assert Ok(output) =
    compiler.compile_in_project(
      source:,
      path: "a",
      module_name: "a",
      components: fn(module) {
        case module {
          "ui/button" -> Ok(optional_button)
          "ui/broken" -> Ok("<p>")
          _ -> Error(Nil)
        }
      },
    )
  output
}

pub fn a_default_is_a_public_function_test() {
  let module = module_of(optional_button)
  assert string.contains(
    module,
    "pub fn view(label label: String, size width: Int, kind kind: String, on on: fn(a) -> b, children children: List(Element(m))) {",
  )
  assert string.contains(module, "pub fn default_size() -> Int {\none\n}")
  assert string.contains(
    module,
    "pub fn default_kind() -> String {\n\"a, =b\"\n}",
  )
  assert string.contains(
    module,
    "pub fn default_on() -> fn(a) -> b {\nfn(x) { x }\n}",
  )
  assert !string.contains(module, "default_label")
}

pub fn a_call_can_omit_optional_arguments_test() {
  let module = fn(call) {
    compile_call("<script>\nimport ui/button as b\n</script>\n" <> call).module
  }
  assert string.contains(
    module("<b.view label=\"x\" />"),
    "b.view(label: \"x\", size: b.default_size(), kind: b.default_kind(), on: b.default_on(), children: b.default_children())",
  )
  assert string.contains(
    module(
      "<b.view size={2} kind=\"k\">{#slot on as x}{x}{/slot}<i /></b.view>",
    ),
    "children: [gleamfc_element.element(\"i\", [], [])])",
  )
  // Without a component file, Gleam reports the arguments that are missing.
  assert string.contains(
    compile_call(
      "<script>import ui/broken\nimport c</script><broken.view /><c.view />",
    ).module,
    "[broken.view(), c.view()]",
  )
}

pub fn wrong_defaults_are_errors_test() {
  let bad = fn(args, message) {
    assert string.contains(
      module_of("<script args='" <> args <> "'>\nfn default_b() { 1 }</script>"),
      message,
    )
  }
  bad("a: Int =", "no value after =")
  bad("_a: Int = 1", "does not start with _")
  bad("b: Int = 1", "must not define default_b")
  assert string.contains(
    module_of("<script args=\"a: String = \"x\"\"></script>"),
    "use ' around the value",
  )
}

pub fn defaults_have_a_source_position_test() {
  let place = fn(source, output: compiler.Output, before, code) {
    let map =
      sourcemap.new(
        generated: output.module,
        source:,
        script: output.script,
        views: output.views,
      )
    let assert Ok(#(start, _)) =
      string.split_once(output.module, before <> code)
    let lines = string.split(start <> before, "\n")
    let assert Ok(last) = list.last(lines)
    sourcemap.lookup(map, list.length(lines), string.length(last) + 1)
  }
  let assert Ok(output) = compiler.compile(optional_button, "a", "a")
  let in_button = fn(before, code) {
    place(optional_button, output, before, code)
  }
  assert in_button("-> Int {\n", "one") == Ok(#(1, 48))
  assert in_button("-> String {\n", "\"a, =b\"") == Ok(#(1, 68))
  assert in_button("(label ", "label: String") == Ok(#(1, 15))
  // The defaults that gleamfc adds do not move the name of a later argument.
  let source =
    "<script>import ui/button</script>\n<button.view />\n<button.view kind={a} />"
  let output = compile_call(source)
  assert place(source, output, "view(", "kind: a") == Ok(#(3, 14))
}

pub fn arguments_of_a_file_test() {
  let script = "<script args='a: Int = 1' >\nconst b = \"<p>\"\n</script>"
  assert sfc.arguments(script) == Ok("a: Int = 1")
  assert sfc.arguments("<p>\r\n<b></p>" <> script) == Ok("a: Int = 1")
  assert sfc.arguments("<!-- <script args='x'></script> -->\n" <> script)
    == Ok("a: Int = 1")
  assert sfc.arguments("<!-- a --><p><script src=\"x\"></script></p>" <> script)
    == Ok("a: Int = 1")
  assert sfc.arguments("<script>const a = 1</script><p />") == Error(Nil)
  assert sfc.arguments("<p />") == Error(Nil)
}

// KEYFRAMES -------------------------------------------------------------------

pub fn animations_use_the_scoped_keyframes_test() {
  let value = fn(declaration) {
    let css =
      css.scope(
        "p { "
          <> declaration
          <> "; } @media print { @keyframes fade {} } @-webkit-keyframes spin {} @keyframes \"ease\" {}",
        "s",
      )
    let assert Ok(#(_, rest)) = string.split_once(css, "{\n  ")
    let assert Ok(#(value, _)) = string.split_once(rest, ";\n}")
    value
  }
  assert value("animation: spin 1s, .5s fade ease")
    == "animation: s-spin 1s, .5s s-fade ease"
  assert value("ANIMATION-NAME: spin,other, ease !important")
    == "ANIMATION-NAME: s-spin,other, s-ease !important"
  assert value("animation-name: 'fade'") == "animation-name: 's-fade'"
  assert value("animation: var(--a, spin) spinner fade-in")
    == "animation: var(--a, spin) spinner fade-in"
  // Other properties can have the same word.
  assert value("--x: spin") == "--x: spin"
  assert value("transition: fade 1s") == "transition: fade 1s"
}

pub fn keyframes_names_test() {
  let scoped =
    css.scope(
      "@keyframes :global(spin) { to { x: y; } } @-webkit-keyframes \"a\" {} :global(b) { animation: spin 1s, a; i { animation-name: a; } }",
      "s",
    )
  assert string.contains(scoped, "@keyframes spin { to")
  assert string.contains(scoped, "@-webkit-keyframes s-a {")
  assert string.contains(scoped, "animation: spin 1s, s-a;")
  assert string.contains(scoped, "animation-name: s-a;")
  // A global style keeps its names.
  assert css.unscoped("@keyframes a {}") == "@keyframes a {}"
}

pub fn keyframes_with_no_animation_have_a_warning_test() {
  let warnings = fn(style) {
    let source = "<p style=\"animation: a\" /><style>" <> style <> "</style>"
    let assert Ok(output) = compiler.compile(source, "a", "a")
    use warning <- list.map(output.warnings)
    #(string.slice(warning.message, 0, 42), warning.column)
  }
  assert warnings("p { --x: a; } @keyframes a {}")
    == [#("No animation in this style uses the keyfra", 48)]
  assert warnings("@keyframes :global(a) {}") == []
  assert warnings("@keyframes a {} p { &:hover { animation: a; } }") == []
  assert warnings("@keyframes a {} :global(p) { animation: 1s a; }") == []
}

// MESSAGES --------------------------------------------------------------------

/// The output of Gleam for a component, with the positions of the component.
fn rewritten(source: String, output: fn(String) -> String) -> String {
  let #(module, map) = map_for(source)
  sourcemap.rewrite(output(module), [
    sourcemap.Module(
      generated_path: "src/hello.gleam",
      source_path: "src/hello.gleamfc",
      source:,
      map:,
    ),
  ])
}

pub fn a_tag_with_a_wrong_sign_has_a_hint_test() {
  assert module_of("{else}") == "Write {:else} or {:else if condition}."
  assert module_of("{else if a}") == "Write {:else} or {:else if condition}."
  assert module_of("{#else}") == "Write {:else} or {:else if condition}."
  assert module_of("{if a}b{/if}") == "Write {#if condition}."
  assert module_of("{@each a as b}") == "Write {#each items as item}."
  assert module_of("{each a as b}") == "Write {#each items as item}."
  assert module_of("{is Some(a)}") == "Write {:is pattern}."
  assert module_of("{render children}") == "Write {@render element}."
  // The words can also be names.
  list.each(["each", "is <> a", "render(a)", "slot.name", "end"], fn(code) {
    assert string.contains(module_of("<p>{" <> code <> "}</p>"), code)
  })
}

pub fn a_function_for_an_event_with_a_message_is_an_error_test() {
  assert string.starts_with(
    module_of("<b on:click={fn() { Clicked }} />"),
    "on:click takes a message, not a function.",
  )
  assert string.contains(module_of("<b on:click={fnord(1)} />"), "fnord(1)")
  assert string.contains(module_of("<b on:input={fn(a) { A(a) }} />"), "fn(a)")
}

pub fn a_condition_that_is_not_a_bool_has_one_message_test() {
  let source =
    "<script args=\"a: Int, b: Bool\"></script>\n{#if b}{case b { _ -> \"{\" }}{:else if a + 1}<i />{/if}"
  let message = fn(module, part) {
    let #(line, column) = last_position(module, part)
    let number = string.inspect(line)
    "error: Type mismatch\n  ┌─ src/hello.gleam:"
    <> number
    <> ":"
    <> string.inspect(column)
    <> "\n  │\n"
    <> number
    <> " │ x\n  │ ^^^^\n\nExpected type:\n\n    Int\n\nFound type:\n\n    Bool\n"
  }
  let output =
    rewritten(source, fn(module) {
      // The second `case` is in the branch of the first `False`.
      let assert Ok(#(_, inner)) = string.split_once(module, "case a + 1")
      let start =
        string.length(module) - string.length(inner)
        |> string.slice(module, 0, _)
      let blank = string.replace(start, "True ->", "____ __")
      let module = blank <> inner
      message(module, "True ->") <> "\n" <> message(module, "False ->")
    })
  assert output
    == "error: Type mismatch\n  ┌─ src/hello.gleamfc:2:39\n  │\n2 │ {#if b}{case b { _ -> \"{\" }}{:else if a + 1}<i />{/if}\n  │                                       ^^^^^\n\nFound type:\n\n    Int\n\nExpected type:\n\n    Bool\n"
}

pub fn a_message_about_more_than_one_line_points_to_the_first_code_test() {
  let source =
    "<script args=\"a: Option(Int)\"></script>\n<p>{#case a}{:is Some(_)}x{/case}</p>"
  let output = fn(module) {
    let #(line, column) = last_position(module, "case a")
    let first = string.inspect(line)
    "error: Inexhaustive patterns\n   ┌─ src/hello.gleam:"
    <> first
    <> ":"
    <> string.inspect(column)
    <> "\n   │  \n"
    <> first
    <> " │ ╭ case a {\n"
    <> string.inspect(line + 1)
    <> " │ │ Some(_) -> x\n   · │\n"
    <> string.inspect(line + 2)
    <> " │ │ }\n   │ ╰─^ Label\n\nText\n"
  }
  assert rewritten(source, output)
    == "error: Inexhaustive patterns\n   ┌─ src/hello.gleamfc:2:11\n   │\n 2 │ <p>{#case a}{:is Some(_)}x{/case}</p>\n   │           ^ Label\n\nText\n"
}

// HANDLERS --------------------------------------------------------------------

pub fn a_submit_handler_is_a_message_or_takes_the_fields_test() {
  let handler = fn(code) {
    let module = module_of("<form on:submit={" <> code <> "}></form>")
    let assert Ok(#(_, rest)) = string.split_once(module, ".on_submit(")
    let assert Ok(#(handler, _)) = string.split_once(rest, ")], [])")
    handler
  }
  assert handler("Saved") == "fn(_) { Saved }"
  assert handler("Saved(item.id)") == "fn(_) { Saved(item.id) }"
  assert handler("wrap(Sent(_))") == "fn(_) { wrap(Sent(_)) }"
  assert handler("case a { Some(_) -> A _ -> B }")
    == "fn(_) { case a { Some(_) -> A _ -> B } }"
  assert handler("Sent(_)") == "Sent(_)"
  assert handler("state.Sent(1, fields: _)") == "state.Sent(1, fields: _)"
  // A call can return the function.
  assert handler("sent(form)(_)") == "sent(form)(_)"
  assert handler("a.b(\")(\", [1])(x)(1, to: _)")
    == "a.b(\")(\", [1])(x)(1, to: _)"
  assert handler("handlers(x).submit(_)") == "handlers(x).submit(_)"
  assert handler("sent(_)(form)") == "fn(_) { sent(_)(form) }"
  assert handler("sent(form)(wrap(_))") == "fn(_) { sent(form)(wrap(_)) }"
  assert handler("form |> sent(_)") == "fn(_) { form |> sent(_) }"
  assert handler("fn(fields) { Sent(fields) }") == "fn(fields) { Sent(fields) }"
}

pub fn an_event_with_no_function_takes_a_message_test() {
  let module = module_of("<b on:dragend.stop_propagation={Ended} />")
  assert string.contains(
    module,
    "gleamfc_event.stop_propagation(gleamfc_event.on(\"dragend\", gleamfc_decode.success(Ended)))",
  )
  assert string.contains(
    module,
    "import gleam/dynamic/decode as gleamfc_decode",
  )
  let module = module_of("<b on:click.decode.prevent_default={position()} />")
  assert string.contains(
    module,
    "gleamfc_event.prevent_default(gleamfc_event.on(\"click\", position()))",
  )
  assert !string.contains(module, "gleamfc_decode")
}

pub fn handlers_of_the_wrong_kind_are_errors_test() {
  let error = fn(attribute) { module_of("<b " <> attribute <> " />") }
  assert error("on:toggle={decode.success(A)}")
    == "on:toggle takes a message. For a decoder, write on:toggle.decode={decoder}."
  assert string.starts_with(
    error("on:dragend={Ended(_)}"),
    "on:dragend takes a message, not a function.",
  )
  assert string.starts_with(
    error("on:submit={fn() { A }}"),
    "on:submit takes a message, for example",
  )
  assert string.starts_with(error("on:click.decode"), "An event handler needs")
}

pub fn a_function_as_a_message_has_a_hint_test() {
  let output = fn(found) {
    rewritten("<b on:submit={send} />", fn(module) {
      let #(line, column) = last_position(module, "send")
      "error: Type mismatch\n  ┌─ src/hello.gleam:"
      <> string.inspect(line)
      <> ":"
      <> string.inspect(column)
      <> "\n\nFound type:\n\n    "
      <> found
      <> "\n\n"
    })
  }
  assert string.ends_with(
    output("a.Element(fn(Int) -> Msg)"),
    "-> Msg)\n\nHint: An event handler in this markup is a function, not a message. Give it\nits arguments. If it gets the value of the event, write _ there, for\nexample on:submit={Sent(_)}.\n\n",
  )
  assert !string.contains(output("a.Element(Msg)"), "Hint")
}

pub fn a_private_type_in_a_view_has_a_hint_test() {
  // `hole` is a value too, so the code of the view is in a private function.
  let source =
    "<script>\ntype Span\n</script>\n{#each [] as hole}<.hole sp={hole} />{/each}\n{#view hole(sp: Span)}<b />{/view}"
  let #(module, map) = map_for(source)
  let #(line, _) = last_position(module, "pub fn hole(")
  let output =
    "error: Private type used in public interface\n  ┌─ src/hello.gleam:"
    <> string.inspect(line)
    <> ":1\n\nThe following type is private, but is being used by this public export.\n\n    Span\n\nPrivate types can only be used here.\n"
  let modules = [
    sourcemap.Module(
      generated_path: "src/hello.gleam",
      source_path: "src/hello.gleamfc",
      source:,
      map:,
    ),
  ]
  let output = sourcemap.rewrite(output, modules)
  assert string.contains(output, "┌─ src/hello.gleamfc:5:8\n")
  assert string.contains(output, "must be too:\npub type Span\n")
}

// KEYS ------------------------------------------------------------------------

pub fn a_key_block_is_a_keyed_list_of_one_item_test() {
  let module = module_of("<p>{#key a.round}<b />{a.name}{/key}</p>")
  assert string.contains(
    module,
    "[gleamfc_keyed.fragment([#(gleamfc_string.inspect(a.round), gleamfc_element.fragment([gleamfc_element.element(\"b\", [], []), ",
  )
  assert string.contains(module, "import gleam/string as gleamfc_string")
  assert module_of("{#key a}<b />{:else}<i />{/key}")
    == "Expected {/key} to close the {#key} on line 1."
  assert module_of("{#key}<b />{/key}")
    == "Expected a Gleam expression in the braces."
  assert module_of("{key a}") == "Write {#key value}."
  assert mapped(
      "<script args=\"a: Int\"></script>{#key a + 1}<b />{/key}",
      "a + 1",
    )
    == Ok(#(1, 38))
}

// CODE OF OTHER PEOPLE --------------------------------------------------------

pub fn a_script_statement_with_new_line_breaks_has_a_position_test() {
  let source =
    "<script args=\"a: Int\">
import gleam/list
import some/module/with_a_long_name.{type First, type Second, Third, Fourth, Fifth}

pub fn sum(items: List(Int),
  start: Int) -> Int { list.fold(items, start, fn(total, item) { total + item }) }
</script>
<p>{first(a)}</p>"
  // The text of the module after gleam format.
  let generated =
    "import lustre/element as gleamfc_element

import gleam/list
import some/module/with_a_long_name.{
  type First, type Second, Fifth, Fourth, Third,
}

pub fn sum(items: List(Int), start: Int) -> Int {
  list.fold(items, start, fn(total, item) { total + item })
}

pub fn view(a a: Int) {
  gleamfc_element.element(\"p\", [], [gleamfc_element.text(first(a))])
}
"
  let assert Ok(output) =
    compiler.compile(source:, path: "src/hello.gleamfc", module_name: "hello")
  let map =
    sourcemap.new(
      generated:,
      source:,
      script: output.script,
      views: output.views,
    )
  let mapped = fn(part) {
    let #(line, column) = last_position(generated, part)
    sourcemap.lookup(map, line, column)
  }
  assert mapped("type Second") == Ok(#(3, 50))
  assert mapped("total + item") == Ok(#(6, 66))
  // The formatter sorts the names of an import.
  assert mapped("Fourth") == Ok(#(3, 70))
  assert mapped("First") == Ok(#(3, 43))
}

pub fn a_component_can_have_each_svg_element_as_its_root_test() {
  use tag <- list.each(["text", "image", "switch", "set", "view"])
  let module = module_of("<" <> tag <> " x=\"1\"></" <> tag <> ">")
  assert string.contains(
    module,
    "namespaced(\"http://www.w3.org/2000/svg\", \"" <> tag <> "\"",
  )
}

// SMALL VIEWS -----------------------------------------------------------------

pub fn a_view_block_is_a_public_function_test() {
  let module =
    module_of(
      "<p>Status: <.pill text=\"Open\" /></p>

{#view pill(text: String, kind: String = \"plain\")}
  <b class={kind}>{text}</b>
{/view}",
    )
  assert string.contains(
    module,
    "gleamfc_element.text(\"Status: \"), pill(text: \"Open\", kind: pill_default_kind())])\n}",
  )
  assert string.contains(
    module,
    "pub fn pill(text text: String, kind kind: String) {\ngleamfc_element.element(\"b\",",
  )
  assert string.contains(
    module,
    "pub fn pill_default_kind() -> String {\n\"plain\"\n}",
  )
}

pub fn a_file_can_have_only_view_blocks_test() {
  let module =
    module_of("{#view a()}<b />{/view}\n\n{#view b(x: Int)}<i />{/view}")
  assert string.contains(module, "pub fn a() {")
  assert string.contains(module, "pub fn b(x x: Int) {")
  assert !string.contains(module, "pub fn view(")
}

pub fn a_value_does_not_hide_a_view_test() {
  let module =
    module_of(
      "<script args=\"rows: List(Int)\"></script>
{#each rows as row}<.row row={row} />{/each}<.line />
{#view row(row: Int, _x: Int)}<b />{/view}
{#view line()}<hr>{/view}",
    )
  assert string.contains(module, "fn(row) {\ngleamfc_row(row: row)\n}")
  assert string.contains(module, "\n\nfn gleamfc_row(row row: Int, _x: Int) {")
  assert string.contains(
    module,
    "\n\npub fn row(row gleamfc_0: Int, gleamfc_1: Int) {\ngleamfc_row(row: gleamfc_0, gleamfc_1)\n}",
  )
  // No value has this name.
  assert string.contains(module, " line()")
  assert !string.contains(module, "gleamfc_line")
}

pub fn a_view_block_can_have_slots_children_and_bindings_test() {
  let module =
    module_of(
      "<.card><:slot /></.card>
{#view card(title: Element(msg), children: List(Element(msg)))}
  {@let x = 1}
  <b>{@render title}{@render children}</b>
{/view}"
      |> string.replace("<:slot />", "{#slot title}A{/slot}<i />"),
    )
  assert string.contains(module, "card(title: gleamfc_element.fragment([")
  assert string.contains(module, "children: [gleamfc_element.element(\"i\"")
  assert string.contains(module, ") {\nlet x = 1\n")
  assert string.contains(module, "gleamfc_element.fragment(children)")
}

pub fn the_space_around_a_view_block_is_layout_test() {
  let view = "{#view a()}<b />{/view}"
  assert module_of("one\n" <> view <> "\n") == module_of("one" <> view)
  assert module_of(view <> "\n\n{@let x = 1}\n<b>{x}</b>")
    == module_of("{@let x = 1}<b>{x}</b>" <> view)
}

pub fn mistakes_in_a_view_block_are_errors_test() {
  let view = "{#view pill()}<b />{/view}"
  assert module_of("<p>" <> view <> "</p>")
    == "Put {#view} at the top level of the file, not in an element or a block."
  assert module_of("{#view pill}<b />{/view}")
    == "Expected {#view name(argument: Type)}. With no arguments, write {#view name()}."
  assert module_of("{#view}<b />{/view}")
    == "Expected {#view name(argument: Type)}. With no arguments, write {#view name()}."
  assert module_of("{#view view()}<b />{/view}")
    == "A {#view} must not have the name view. gleamfc uses it."
  assert module_of("<pill />" <> view)
    == "To call the {#view} of this file, write a dot before its name: <.pill />."
  assert module_of("{#snippet pill()}<b />{/snippet}")
    == "Write {#view name(argument: Type)}."
  assert module_of("{#view a(b: Int =)}<b />{/view}")
    == "The argument b has no value after =. Write a Gleam expression."
  assert module_of(view <> view)
    == "This file has the name pill two times. Give this {#view} a different name."
  assert module_of("<script>\nfn pill() { 1 }\n</script>" <> view)
    == "The script must not define pill. gleamfc generates it for this file."
  // A view can have the name of an HTML element.
  assert string.contains(
    module_of("<label /><.label />{#view label()}<b />{/view}"),
    "element(\"label\", [], []), label()",
  )
}

pub fn a_component_can_call_a_view_of_a_different_file_test() {
  let components = fn(module) {
    case module {
      "ui/kit" ->
        Ok(
          "<!-- {#view pill(text: Int = 1)}{/view} -->{#view pill(text: String, kind: String = \"a}\")}<p></b>",
        )
      _ -> Error(Nil)
    }
  }
  let assert Ok(output) =
    compiler.compile_in_project(
      source: "<script>\nimport ui/kit\n</script><kit.pill text=\"x\" />",
      path: "src/hello.gleamfc",
      module_name: "hello",
      components:,
    )
  assert string.contains(
    output.module,
    "kit.pill(text: \"x\", kind: kit.pill_default_kind())",
  )
}

pub fn code_in_a_view_block_has_a_position_test() {
  let source =
    "<script args=\"text: String, pill: Int\"></script>
<p>{text}<.pill text={text <> \"1\"} /></p>
{#view pill(text: String, size: Int = 4 + 1)}<b>{text}{ int.to_string(size) }</b>{/view}
<i>{text}</i>"
  assert mapped(source, "text <> \"1\"") == Ok(#(2, 23))
  assert mapped(source, "4 + 1") == Ok(#(3, 39))
  assert mapped(source, "int.to_string") == Ok(#(3, 57))
  assert mapped(source, "size: Int") == Ok(#(3, 27))
  // The argument with the same name hides the view.
  assert mapped(source, "pill(text: text") == Ok(#(2, 12))
}

pub fn the_style_of_a_file_is_for_its_view_blocks_too_test() {
  let source =
    "{#view pill()}<b class=\"pill\" />{/view}<style>.pill { top: 0 } .gone { top: 0 }</style>"
  assert string.contains(module_of(source), "class(\"gleamfc-a\")")
  assert unused(source) == [#(".gone", 1, 64)]
}

// THE TYPE ELEMENT ------------------------------------------------------------

const element_type = "type Element(msg) =\n  "

pub fn arguments_can_use_the_type_element_with_no_import_test() {
  let module =
    module_of(
      "{#view box(children: List(Element(msg)))}<b>{@render children}</b>{/view}",
    )
  assert string.contains(module, "import lustre/element as gleamfc_element\n")
  assert string.contains(
    module,
    element_type <> "gleamfc_element.Element(msg)\n",
  )
}

pub fn the_type_element_uses_the_import_of_the_script_test() {
  let module =
    module_of(
      "<script args=\"title: Element(msg)\">
import lustre/element as el
</script>
<b>{@render title}</b>",
    )
  assert string.contains(module, element_type <> "el.Element(msg)\n")
}

pub fn gleamfc_does_not_define_element_a_second_time_test() {
  use #(argument, script) <- list.each([
    #("title: Element(msg)", "import lustre/element.{type Element, text}"),
    #("title: Element(msg)", "import lustre/element.{\n  type Element,\n}"),
    #("title: Element(msg)", "import app/types.{type Node as Element}"),
    #("title: Element", "pub type Element {\n  Fire\n}"),
    #("title: element.Element(msg)", "import lustre/element"),
    #("title: ElementName", "import app/types.{type ElementName}"),
    #("title: String", ""),
  ])
  let module =
    module_of(
      "<script args=\"" <> argument <> "\">\n" <> script <> "\n</script>\n<b />",
    )
  assert !string.contains(module, element_type)
}

pub fn a_comment_does_not_define_element_test() {
  let module =
    module_of(
      "<script args=\"title: Element(msg)\">\n// See the type Element.\n</script>\n<b />",
    )
  assert string.contains(module, element_type)
}

// THE FORMATTER ---------------------------------------------------------------

/// Formats a file. The Gleam code stays the same.
fn formatted(source: String) -> String {
  let format = fn(code) { Ok(string.trim(code) <> "\n") }
  let assert Ok(text) = formatter.component(source, "a.gleamfc", format)
  // A second run changes nothing.
  assert formatter.component(text, "a.gleamfc", format) == Ok(text)
  text
}

const long_args =
  "label: String, kind: String = \"a, b\", row: fn(item, Int) -> Element(msg)"

const long_lines =
  "
  label: String,
  kind: String = \"a, b\",
  row: fn(item, Int) -> Element(msg),
"

pub fn the_formatter_breaks_long_arguments_test() {
  assert formatted("<script args='" <> long_args <> "'></script>\n<b />")
    == "<script args='" <> long_lines <> "'></script>\n<b />"
  assert formatted("{#view a_name(" <> long_args <> ")}<b />{/view}")
    == "{#view a_name(" <> long_lines <> ")}<b />{/view}"
}

pub fn the_formatter_joins_short_arguments_test() {
  assert formatted(
      "<script args=\"\n  a: Int,\n  b: Int,\n\">\n\n</script>\n<b />",
    )
    == "<script args=\"a: Int, b: Int\">\n\n</script>\n<b />"
  assert formatted("{#view b(\n  a: Int,\n  b: Int,\n)}<b />{/view}")
    == "{#view b(a: Int, b: Int)}<b />{/view}"
}

pub fn the_formatter_uses_eighty_columns_test() {
  // The line has 80 columns with `<script args="` and `">`.
  let fits = "a: Int, " <> string.repeat("b", 51) <> ": Int"
  let source = fn(args) { "<script args=\"" <> args <> "\"></script>\n<b />" }
  assert formatted(source(fits)) == source(fits)
  assert formatted(source("a" <> fits)) != source("a" <> fits)
}

pub fn the_formatter_keeps_the_rest_of_the_tag_test() {
  let source = fn(args) {
    "<!-- <script args='x'> --><b />\n<script\n  lang=\"gleam\"\n  args='"
    <> args
    <> "'\n>\nimport a\n</script>"
  }
  assert formatted(source(long_args))
    == source(string.replace(long_lines, "\n", "\n  "))
  assert formatted(source("a:  Int ,b: Int")) == source("a:  Int, b: Int")
}

pub fn the_formatter_changes_each_part_of_a_file_test() {
  let file = fn(args, code) {
    "{#view a("
    <> args
    <> ")}<b>é</b>{/view}<script args='"
    <> args
    <> "'>"
    <> code
    <> "</script>\n{#view b()}<i />{/view}\n{#view c("
    <> args
    <> ")}<i />{/view}\n"
  }
  assert formatted(file("x: Int,y: Int", "import a"))
    == file("x: Int, y: Int", "\nimport a\n")
}

pub fn the_formatter_keeps_arguments_with_a_comment_test() {
  let source = "{#view a(\n  x: Int, // The width.\n  y: Int,\n)}<b />{/view}"
  assert formatted(source) == source
}

// MISSPELLED CLASSES ----------------------------------------------------------

/// The warnings about classes with no rule, with their positions.
fn misspelled_classes(source: String) -> List(#(String, Int, Int)) {
  let assert Ok(output) = compiler.compile(source:, path: "a", module_name: "a")
  use warning <- list.filter_map(output.warnings)
  use #(_, rest) <- result.map(string.split_once(warning.message, "the class "))
  #(rest, warning.line, warning.column)
}

pub fn a_misspelled_class_has_a_warning_test() {
  let style =
    "<style>.card { &.active { x: y; } } i.box-title { x: y; }</style>"
  let message = "crad, but it has a rule for card."
  assert misspelled_classes(
      "<!-- class=\"crad\" -->\n<p class=\"card a\n  crad\" class:actve={x}><i class='crad {b}' />{crad}</p>\n"
      <> style,
    )
    == [
      #(message, 3, 3),
      #(message, 3, 35),
      #("actve, but it has a rule for active.", 3, 15),
    ]
  assert misspelled_classes("<i class=\"box-tilte\" />" <> style)
    == [#("box-tilte, but it has a rule for box-title.", 1, 11)]
}

pub fn a_different_class_has_no_warning_test() {
  let none = fn(markup) {
    let style =
      "<style>.card { x: y; } :global(.block) { x: y; } @media print { .text-sm { x: y; } }</style>"
    assert misspelled_classes(markup <> style) == []
  }
  none("<p class=\"flex p-4 cards block text-md clock\" />")
  none("<p class=\"car{a} {b}ard {a}crad{b}\" />")
  none("<p class={crad} title=\"crad\" />")
  none("<x.view class=\"crad\" />")
  assert misspelled_classes("<p class=\"crad\" />") == []
}

pub fn similar_names_test() {
  let similar = fn(a, b) {
    let result = misspelled.is_similar(a, b)
    assert result == misspelled.is_similar(b, a)
    result
  }
  assert similar("crad", "card")
  assert similar("buton", "button")
  assert similar("buttom", "button")
  assert similar("card-title", "cardtitle")
  assert similar("Card", "card")
  assert !similar("card", "card")
  assert !similar("item", "items")
  assert !similar("block", "clock")
  assert !similar("gap-x-2", "gap-y-2")
  assert !similar("level-1", "level-2")
  assert !similar("row", "raw")
  assert !similar("primary", "secondary")
}

pub fn a_file_with_only_styles_has_a_definition_test() {
  let module = fn(source) {
    let assert Ok(output) =
      compiler.compile(source:, path: "a", module_name: "a")
    output.module
  }
  let constant = "@internal\npub const has_only_styles = True"
  assert string.contains(module("<style global>p { x: y; }</style>"), constant)
  assert !string.contains(module("<p /><style>p { x: y; }</style>"), constant)
  assert !string.contains(
    module("<script>\npub const a = 1\n</script>"),
    constant,
  )
}

// OTHER ALPHABETS -------------------------------------------------------------

pub fn drop_start_counts_characters_test() {
  assert text.drop_start("a—⚠bé", 3) == "bé"
  assert text.drop_start("abc", 0) == "abc"
  assert text.drop_start("abc", 4) == ""
}

pub fn the_formatter_keeps_text_that_is_not_ascii_test() {
  let format = fn(code) { Ok(string.trim(code) <> "\n") }
  let source =
    "<p>— ⚠ — 👍🏽</p>\n<script args='a: String = \"—⚠\",  b: Int'>\n// ── é ──\n\nconst c = \"—\"\n\n</script>\n<p>——</p>\n{#view d(e:   Int)}—{/view}\n<style>\n.f::after { content: \"—\" }\n</style>\n"
  assert formatter.component(source, "a.gleamfc", format)
    == Ok(
      "<p>— ⚠ — 👍🏽</p>\n<script args='a: String = \"—⚠\", b: Int'>\n// ── é ──\n\nconst c = \"—\"\n</script>\n<p>——</p>\n{#view d(e:   Int)}—{/view}\n<style>\n.f::after { content: \"—\" }\n</style>\n",
    )
}

pub fn a_fault_of_the_formatter_does_not_change_the_file_test() {
  let format = fn(_) { Ok("</script><p>") }
  let assert Error(message) =
    formatter.component("<script>\nconst a = 1\n</script>", "a.gleamfc", format)
  assert string.contains(message, "the file did not change")
}
