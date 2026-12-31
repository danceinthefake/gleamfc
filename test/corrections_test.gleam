//// Tests for the actions that correct the syntax of other frameworks. Each
//// test opens a file in the language server and applies the edits.

import gleam/list
import gleam/result
import gleam/string
import gleamfc/compiler
import gleamfc/language_server.{ToEditor, ToGleam}
import gleamfc/language_server/actions
import gleamfc/language_server/corrections
import gleamfc/language_server/json_value.{Array}
import gleamfc/language_server/positions.{Position, Range}
import simplifile

const file = "file:///p/src/a.gleamfc"

/// The title and the new text of each action for the place of `|`.
fn corrections(marked: String) -> List(#(String, String)) {
  let assert Ok(#(before, after)) = string.split_once(marked, "|")
  let source = before <> after
  let at = positions.after(Position(0, 0), before)
  let range = json_value.to_string(positions.range_to_json(Range(at, at)))
  let document = "\"textDocument\":{\"uri\":\"" <> file <> "\""
  let send = fn(state, text) {
    let assert Ok(message) = json_value.parse(text)
    language_server.from_editor(state, message)
  }
  let state =
    language_server.new(
      read: fn(_) { Error(Nil) },
      files: fn(_) { [] },
      format: fn(_) { Error("") },
    )
  let #(state, _) =
    send(
      state,
      "{\"method\":\"textDocument/didOpen\",\"params\":{"
        <> document
        <> ",\"text\":"
        <> json_value.to_string(json_value.String(source))
        <> "}}}",
    )
  let #(state, answer) =
    send(
      state,
      "{\"id\":8,\"method\":\"textDocument/codeAction\",\"params\":{"
        <> document
        <> "},\"range\":"
        <> range
        <> ",\"context\":{\"diagnostics\":[]}}}",
    )
  let answer = case answer {
    [ToGleam(_)] -> {
      let assert Ok(message) = json_value.parse("{\"id\":8,\"result\":null}")
      language_server.from_gleam(state, message).1
    }
    _ -> answer
  }
  let assert [ToEditor(message)] = answer
  let found = json_value.get(message, ["result"]) |> result.unwrap(Array([]))
  let found = case found {
    Array(found) -> found
    _ -> []
  }
  use action <- list.map(found)
  let assert Ok(title) = json_value.get_string(action, ["title"])
  let assert Ok(Array(edits)) =
    json_value.get(action, ["edit", "changes", file])
  #(title, actions.applied(source, edits))
}

fn corrects(marked: String, title: String, text: String) -> Nil {
  // The second action is for all mistakes of the file.
  assert list.first(corrections(marked)) == Ok(#(title, text))
}

pub fn an_attribute_test() {
  corrects(
    "<p class|Name=\"a\">b</p>",
    "Change `className` to `class`",
    "<p class=\"a\">b</p>",
  )
  corrects(
    "<label html|For=\"a\">b</label>",
    "Change `htmlFor` to `for`",
    "<label for=\"a\">b</label>",
  )
  corrects(
    "<p on|Click={a}>b</p>",
    "Change `onClick` to `on:click`",
    "<p on:click={a}>b</p>",
  )
  corrects(
    "<p on:|keyDown={a}>b</p>",
    "Change `on:keyDown` to `on:keydown`",
    "<p on:keydown={a}>b</p>",
  )
  corrects(
    "<p title=\"é😀\" on|Click={a}>b</p>",
    "Change `onClick` to `on:click`",
    "<p title=\"é😀\" on:click={a}>b</p>",
  )
}

pub fn a_directive_of_vue_test() {
  corrects(
    "<p @cl|ick=\"save\">b</p>",
    "Change `@click` to `on:click`",
    "<p on:click={save}>b</p>",
  )
  corrects(
    "<p |v-on:click.stop.prevent=\"save\">b</p>",
    "Change `v-on:click.stop.prevent` to `on:click.stop_propagation.prevent_default`",
    "<p on:click.stop_propagation.prevent_default={save}>b</p>",
  )
  corrects(
    "<p :cl|ass=\"a.b\">b</p>",
    "Change `:class` to `class`",
    "<p class={a.b}>b</p>",
  )
  // There is no clear correction.
  assert corrections("<p @cl|ick.once=\"a\">b</p>") == []
  assert corrections("<p :cl|ass=\"{ a: b }\">b</p>") == []
  assert corrections("<p v-|model=\"a\">b</p>") == []
}

pub fn a_binding_test() {
  let binds = fn(marked, name, attribute, event, text) {
    let title =
      "Change `" <> name <> "` to `" <> attribute <> "` and `" <> event <> "`"
    corrects(marked, title, text)
  }
  binds(
    "<input id=\"a\" bind:|value={draft} />",
    "bind:value",
    "value",
    "on:input",
    "<input id=\"a\" value={model.draft} on:input={DraftChanged} />",
  )
  binds(
    "<input type=\"email\" bind:|value />",
    "bind:value",
    "value",
    "on:input",
    "<input type=\"email\" value={model.value} on:input={ValueChanged} />",
  )
  binds(
    "<textarea v-|model.lazy=\"form.zipCode\"></textarea>",
    "v-model.lazy",
    "value",
    "on:change",
    "<textarea value={model.form.zip_code} on:change={FormZipCodeChanged}></textarea>",
  )
  binds(
    "<input v-|model=\"openOnly\" type=\"checkbox\">",
    "v-model",
    "checked",
    "on:check",
    "<input checked={model.open_only} on:check={OpenOnlyChanged} type=\"checkbox\">",
  )
  binds(
    "{#if user}<input bind:|value=\"{user.name}\">{/if}",
    "bind:value",
    "value",
    "on:input",
    "{#if user}<input value={model.user.name} on:input={UserNameChanged}>{/if}",
  )
  binds(
    "<textarea v-|model=\"text\">\n</textarea>",
    "v-model",
    "value",
    "on:input",
    "<textarea value={model.text} on:input={TextChanged}></textarea>",
  )
  binds(
    "<input bind:|value={model.name}>",
    "bind:value",
    "value",
    "on:input",
    "<input value={model.name} on:input={NameChanged}>",
  )
}

pub fn a_binding_that_needs_a_decision_test() {
  use marked <- list.each([
    "<input type=\"number\" bind:|value={count}>",
    "<input type=\"radio\" v-|model=\"size\" value=\"s\">",
    "<input type=\"checkbox\" v-|model=\"sizes\" value=\"s\">",
    "<input :type=\"kind\" v-|model=\"name\">",
    "<input v-|model.trim=\"name\">",
    "<input v-|model=\"names[0]\">",
    "<input v-|model=\"type\">",
    "<input v-|model=\"model\">",
    "<input v-|model=\"props.name\">",
    "<input bind:|value={$name}>",
    "<input bind:|value={name} on:input={Typed}>",
    "<input bind:|group={name}>",
    "<select bind:|value={name}><option>a</option></select>",
    "{#each items as item}<input bind:|value={item.name}>{/each}",
    "<p v-for=\"(item, i) in items\"><input v-|model=\"item.name\"></p>",
    "<script args=\"name: String\">\n</script>\n<input bind:|value={name}>",
    "<script>\nlet { name = $bindable() } = $props();\n</script>\n<input bind:|value={name}>",
    "<script>\nexport let name = '';\n</script>\n<input bind:|value={name}>",
    "<textarea v-|model=\"text\">a</textarea>",
    "<input v-|model=\"size.name\">\n<script>\nexport default { props: { size: Object } }\n</script>",
    "<input v-|model=\"size.name\">\n<script setup>\ndefineProps(['size'])\n</script>",
    "{#if user is Some(name)}<input bind:|value={name}>{/if}",
    "<script>\nconst name = defineModel()\n</script>\n<input v-|model=\"name\">",
  ])
  let is_binding = fn(action: #(String, String)) {
    string.contains(action.0, "` and `on:")
  }
  assert !list.any(corrections(marked), is_binding)
}

pub fn an_attribute_with_no_effect_test() {
  corrects(
    "<button id=\"a\" dis|abled=\"false\">b</button>",
    "Remove `disabled=\"false\"`",
    "<button id=\"a\">b</button>",
  )
  assert corrections("<p id=\"a\" i|d=\"b\">c</p>") == []
}

pub fn a_key_test() {
  let title = "Move the key to the {#each}"
  corrects(
    "{#each a as b}\n  <li class=\"c\" k|ey={b.id}>d</li>\n{/each}",
    title,
    "{#each a as b (b.id)}\n  <li class=\"c\">d</li>\n{/each}",
  )
  corrects(
    "{#each a as b, i}<li :k|ey=\"b\">d</li>{/each}",
    title,
    "{#each a as b, i (b)}<li>d</li>{/each}",
  )
  corrects(
    "<li k|ey={a}>b</li>",
    "Change the key to a {#key} block",
    "{#key a}<li>b</li>{/key}",
  )
  assert corrections("{#each a as b (b)}<li k|ey={b}>c</li>{/each}") == []
  assert corrections("{#each a as b}<ul><li k|ey={b}>c</li></ul>{/each}") == []
}

pub fn punctuation_test() {
  corrects(
    "<p id=\"a\"|, lang=\"b\">c</p>",
    "Remove the comma",
    "<p id=\"a\" lang=\"b\">c</p>",
  )
  corrects(
    "<p i|d = \"a\">b</p>",
    "Remove the spaces around `=`",
    "<p id=\"a\">b</p>",
  )
  corrects("<p {|...a}>b</p>", "Change `...` to `..`", "<p {..a}>b</p>")
  corrects(
    "<p>{/* a| } */}b</p>",
    "Change to an HTML comment",
    "<p><!-- a } -->b</p>",
  )
}

pub fn a_block_test() {
  corrects(
    "{#f|or a as b}{#for c as d}e{/for}{/for}",
    "Change `{#for` to `{#each`",
    "{#each a as b}{#for c as d}e{/for}{/each}",
  )
  corrects(
    "{#f|or b in a}\n  c\n{/for}",
    "Change `{#for` to `{#each`",
    "{#each a as b}\n  c\n{/each}",
  )
  corrects(
    "{#ma|tch a}{:is b}c{/match}",
    "Change `{#match` to `{#case`",
    "{#case a}{:is b}c{/case}",
  )
  corrects("{|if a}b{/if}", "Change `{if` to `{#if`", "{#if a}b{/if}")
  corrects(
    "{#if a}b{#el|se}c{/if}",
    "Change `{#else` to `{:else`",
    "{#if a}b{:else}c{/if}",
  )
  corrects(
    "{@con|st a = 1}{b}",
    "Change `{@const` to `{@let`",
    "{@let a = 1}{b}",
  )
}

pub fn a_condition_test() {
  corrects(
    "{#if a a|nd b}c{/if}" |> string.replace("a a|nd", "|a and"),
    "Change `a and b` to `a && b`",
    "{#if a && b}c{/if}",
  )
  corrects(
    "{#if a}b{:else if  no|t c or d == \" or \"}e{/if}",
    "Change `not c or d == \" or \"` to `!c || d == \" or \"`",
    "{#if a}b{:else if  !c || d == \" or \"}e{/if}",
  )
}

pub fn a_component_call_test() {
  let script = "<script>\nimport ui/card\n</script>\n"
  corrects(
    script <> "<ca|rd title=\"a\" />",
    "Change `<card>` to `<card.view>`",
    script <> "<card.view title=\"a\" />",
  )
  corrects(
    script <> "<ca|rd><p>a</p></card>",
    "Change `<card>` to `<card.view>`",
    script <> "<card.view><p>a</p></card.view>",
  )
  corrects(
    script <> "<card.view a=\"b\" {na|me} />",
    "Change `{name}` to `name={name}`",
    script <> "<card.view a=\"b\" name={name} />",
  )
  corrects(
    "<r|ow />{#view row()}a{/view}",
    "Change `<row>` to `<.row>`",
    "<.row />{#view row()}a{/view}",
  )
}

pub fn there_is_an_action_only_at_the_mistake_test() {
  assert corrections("<p className=\"a\">|b</p>") == []
  corrects(
    "<p className=\"a\"><b html|For=\"c\">d</b></p>",
    "Change `htmlFor` to `for`",
    "<p className=\"a\"><b for=\"c\">d</b></p>",
  )
}

pub fn an_argument_of_a_call_test() {
  corrects(
    "<x.vi|ew\n  className=\"a\"\n  b=\"c\" />",
    "Change `className` to `class`",
    "<x.view\n  class=\"a\"\n  b=\"c\" />",
  )
  corrects(
    "<x.view a=\"b\" |:title=\"c.d\" />",
    "Change `:title` to `title`",
    "<x.view a=\"b\" title={c.d} />",
  )
  // A component call has no events.
  assert corrections("<x.view |@click=\"a\" />") == []
}

pub fn an_event_of_a_custom_element_test() {
  corrects(
    "<my-clock |@timeUp=\"a\" />",
    "Change `@timeUp` to `on:timeUp`",
    "<my-clock on:timeUp={a} />",
  )
}

pub fn a_loop_over_a_list_with_no_sign_test() {
  corrects(
    "{ea|ch [a, b] as c}d{/each}",
    "Change `{each` to `{#each`",
    "{#each [a, b] as c}d{/each}",
  )
}

const title_of_all = " mistakes from other frameworks in this file"

pub fn all_mistakes_of_a_file_test() {
  let source =
    "<ul className=\"list\" @click.stop=\"open\">
  {#for item in items}
    <li :key=\"item.id\" :title=\"item.name\" on|Click={select}>
      {#if item.a and item.b}{item.name}{#else}{/* nothing */}{/if}
      <button disabled=\"false\" v-if=\"a\">b</button>
    </li>
  {/for}
</ul>"
  let assert [_, #(title, text)] = corrections(source)
  assert title == "Correct all 11" <> title_of_all
  assert text == "<ul class=\"list\" on:click.stop_propagation={open}>
  {#each items as item (item.id)}
    <li title={item.name} on:click={select}>
      {#if item.a && item.b}{item.name}{:else}<!-- nothing -->{/if}
      {#if a}<button>b</button>{/if}
    </li>
  {/each}
</ul>"
}

pub fn all_mistakes_next_to_an_error_with_no_correction_test() {
  let assert [_, #(title, text)] =
    corrections(
      "<p class|Name=\"a\" @click=\"b\">c</p>\n<p>&foo;</p>\n<b :id=\"d\">e</b>",
    )
  assert title == "Correct all 3" <> title_of_all
  assert text
    == "<p class=\"a\" on:click={b}>c</p>\n<p>&foo;</p>\n<b id={d}>e</b>"
}

pub fn one_mistake_has_one_action_test() {
  assert list.length(corrections("<p class|Name=\"a\" v-if=\"b?.c\">c</p>"))
    == 1
}

pub fn a_mistake_that_hides_another_one_test() {
  let source = "<p {i|f a}id=\"b\"{/if} className=\"c\" {...d}>e</p>"
  let assert [first, #(title, text)] = corrections(source)
  assert first
    == #(
      "Change `{if` to `{#if`",
      "<p {#if a}id=\"b\"{/if} className=\"c\" {...d}>e</p>",
    )
  assert title == "Correct all 3" <> title_of_all
  assert text == "<p {#if a}id=\"b\"{/if} class=\"c\" {..d}>e</p>"
  // The mistake after it has no correction.
  corrects(
    "<p {.|..a} id=b>c</p>",
    "Change `...` to `..`",
    "<p {..a} id=b>c</p>",
  )
}

// BLOCKS OF VUE ---------------------------------------------------------------

pub fn a_condition_of_vue_test() {
  corrects(
    "<p>a</p>\n<p class=\"b\" v|-if=\"a.b === 'c'\">d</p>",
    "Change `v-if` to `{#if}`",
    "<p>a</p>\n{#if a.b == \"c\"}<p class=\"b\">d</p>{/if}",
  )
  corrects(
    "<p v|-if=\"a\">1</p>
<!-- b -->
<p v-else-if=\"!b\">2</p>
<br v-else>
<p>4</p>",
    "Change `v-if` to `{#if}`",
    "{#if a}<p>1</p>
<!-- b -->
{:else if !b}<p>2</p>
{:else}<br>{/if}
<p>4</p>",
  )
  // The element has an element with the same name.
  corrects(
    "<div v|-if=\"a\"><div>b</div><div /></div><div>c</div>",
    "Change `v-if` to `{#if}`",
    "{#if a}<div><div>b</div><div /></div>{/if}<div>c</div>",
  )
  corrects(
    "<template v|-if=\"a\"><b>c</b></template><template v-else>d</template>",
    "Change `v-if` to `{#if}`",
    "{#if a}<b>c</b>{:else}d{/if}",
  )
}

pub fn a_condition_that_is_not_gleam_test() {
  let has_none = fn(source) {
    assert corrections(source) == []
  }
  has_none("<p v|-if=\"a?.b\">c</p>")
  has_none("<p v|-if=\"a[0]\">c</p>")
  has_none("<p v|-if=\"a = 1\">c</p>")
  // A part of the chain is not Gleam.
  has_none("<p v|-if=\"a\">b</p><p v-else-if=\"c ? d : e\">f</p>")
  // Vue 2 and Vue 3 give two different results.
  has_none("<p v|-if=\"a\" v-for=\"b in c\">d</p>")
  has_none("<p v|-for=\"b in 10\">d</p>")
  has_none("<p v|-for=\"{ a } in b\">d</p>")
}

pub fn a_loop_of_vue_test() {
  corrects(
    "<li v|-for=\"(a, i) in b.c\" class=\"d\">{a}</li>",
    "Change `v-for` to `{#each}`",
    "{#each b.c as a, i}<li class=\"d\">{a}</li>{/each}",
  )
  corrects(
    "<template v|-for=\"a of b\" :key=\"a.id\"><i>{a.c}</i></template>",
    "Change `v-for` to `{#each}`",
    "{#each b as a (a.id)}<i>{a.c}</i>{/each}",
  )
  let assert [_, #(_, text)] =
    corrections("<li v|-for=\"a in b\" :key=\"a.id\">{a.c}</li>")
  assert text == "{#each b as a (a.id)}<li>{a.c}</li>{/each}"
}

pub fn other_directives_of_vue_test() {
  corrects(
    "<p v|-show=\"!a.b\">c</p>",
    "Change `v-show` to `hidden`",
    "<p hidden={a.b}>c</p>",
  )
  corrects(
    "<p v|-show=\"a && b\">c</p>",
    "Change `v-show` to `hidden`",
    "<p hidden={!{ a && b }}>c</p>",
  )
  corrects(
    "<p :k|ey=\"a\">c</p>",
    "Change the key to a {#key} block",
    "{#key a}<p>c</p>{/key}",
  )
  corrects(
    "|<template>\n  <p>a</p>\n</template>\n",
    "Remove the <template>",
    "  <p>a</p>\n\n",
  )
}

pub fn a_component_name_test() {
  corrects(
    "<|DropdownMenu><DropdownMenu a={1} /></DropdownMenu>",
    "Change `<DropdownMenu>` to `<dropdown_menu.view>`",
    "<dropdown_menu.view><DropdownMenu a={1} /></dropdown_menu.view>",
  )
  corrects(
    "<|Card.Title a={1} />",
    "Change `<Card.Title>` to `<card.title>`",
    "<card.title a={1} />",
  )
  corrects(
    "<|icon.view iconName={a} />",
    "Change `iconName` to `icon_name`",
    "<icon.view icon_name={a} />",
  )
  corrects(
    "<card.view>{#slot a}b{/slot}<template |#title>c</template></card.view>",
    "Change `#title` to `{#slot title}`",
    "<card.view>{#slot a}b{/slot}{#slot title}c{/slot}</card.view>",
  )
}

pub fn a_shorthand_of_svelte_test() {
  corrects(
    "<p class|:tip>a</p>",
    "Change `class:tip` to `class:tip={tip}`",
    "<p class:tip={tip}>a</p>",
  )
  corrects(
    "<p>a</p>\n|<style scoped>\np { color: red }\n</style>",
    "Remove `scoped`",
    "<p>a</p>\n<style>\np { color: red }\n</style>",
  )
  // A correction must change the text.
  assert corrections("<input on:cha|nge />") == []
}

pub fn a_rule_of_a_style_is_correct_test() {
  assert corrections("<p>a</p>\n<style>\n.|a,\n.b { color: red }\n</style>")
    == []
  assert corrections("<p>a</p>\n<style>\nb, |:hover i { color: red }\n</style>")
    == []
}

// THE GUIDE FOR SVELTE AND VUE -------------------------------------------------

/// The code blocks of the guide in one language, after the action.
fn corrected_blocks(language: String) -> List(#(String, List(String))) {
  let assert Ok(guide) = simplifile.read("docs/from-svelte-or-vue.md")
  let start = "```" <> language <> "\n"
  let blocks = string.split(guide, start) |> list.drop(1)
  use block <- list.map(blocks)
  let assert Ok(#(source, _)) = string.split_once(block, "\n```")
  let #(text, _) =
    corrections.all(corrections.Checked(source, messages(source)), messages)
  let corrections.Messages(errors:, warnings:) = messages(text)
  #(text, list.map(list.append(errors, warnings), fn(item) { item.message }))
}

fn messages(source: String) -> corrections.Messages {
  case compiler.compile(source, "src/a.gleamfc", "a") {
    Ok(output) -> corrections.Messages([], output.warnings)
    Error(first) -> {
      let #(errors, warnings) = compiler.messages(source:, first:)
      corrections.Messages(errors:, warnings:)
    }
  }
}

/// The result has all parts of the text, and one message for each start.
fn has_result(
  result: #(String, List(String)),
  parts: List(String),
  starts: List(String),
) -> Nil {
  list.each(parts, fn(part) {
    assert string.contains(result.0, part)
  })
  assert list.length(result.1) == list.length(starts)
  use start <- list.each(starts)
  assert list.any(result.1, string.starts_with(_, start))
}

pub fn the_svelte_app_of_the_guide_test() {
  let assert [app, row] = corrected_blocks("svelte")
  has_result(
    app,
    [
      "<form on:submit={add}>", "<task_row.view task={task} ",
      "<input value={model.draft} on:input={DraftChanged} />",
      "checked={model.open_only} on:check={OpenOnlyChanged} />",
    ],
    ["This is not Gleam code."],
  )
  has_result(row, ["<li class:done={task.done}>", "on:change={ontoggle}"], [
    "This is not Gleam code.",
  ])
}

pub fn the_vue_app_of_the_guide_test() {
  let assert [app, row] = corrected_blocks("vue")
  has_result(
    app,
    [
      "<form on:submit.prevent_default={add}>", "disabled={draft == \"\"}",
      "{#if shown.length > 0}<ul>",
      "{#each shown as task (task.id)}<task_row.view",
      "{:else}<p class=\"empty\">",
      "<input value={model.draft} on:input={DraftChanged} />",
      "checked={model.open_only} on:check={OpenOnlyChanged} />",
    ],
    [
      "A gleamfc script has Gleam code.",
      "@toggle is not a Gleam argument name.",
    ],
  )
  has_result(row, ["checked={task.done}"], [
    "A gleamfc script has Gleam code.", "gleamfc has no :class.",
  ])
}
