//// Makes a component file complete that a person still types.
////
//// `gleam lsp` needs a module for its list of names. While a person types, an
//// end tag, a `}`, or a `)` is often missing, so there is no module. The
//// functions here keep the text before the cursor and close all that is open.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string
import gleamfc/language_server/place.{OpenCode}
import gleamfc/language_server/positions.{type Position}
import gleamfc/sfc
import gleamfc/text
import gleamfc/unfinished

/// The complete text. All positions before the cursor stay correct. The result
/// is an error if the cursor is not in Gleam code of the markup.
pub fn at(source: String, at: Position) -> Result(String, Nil) {
  let #(before, after) = positions.split_at(source, at)
  use #(code, block, closing) <- result.try(case place.at_exact_end(before) {
    OpenCode(code:, block:, closing:, ..) -> Ok(#(code, block, closing))
    _ -> Error(Nil)
  })
  let name = place.rest_of_code_name(after)
  let code = code <> name
  use ending <- result.map(unfinished.ending(code))
  let end = case block {
    "each" ->
      case text.split_top_level(code <> ending, " as ") {
        [_] -> " as _}{/each}"
        _ -> "}{/each}"
      }
    "case" -> "}{:is _}{/case}"
    "@let" -> "} "
    "if" | "key" | "slot" | "view" -> "}{/" <> block <> "}"
    _ -> "}"
  }
  before <> name <> ending <> end <> closing <> other_blocks(after)
}

/// A component with the script of a file and no markup. If the file has no
/// complete script, the component is empty.
pub fn only_script(source: String) -> String {
  let script = {
    use block <- result.try(sfc.only_block(source, "script"))
    let #(line, column) = block.tag
    let lines = string.split(source, "\n") |> list.drop(line - 1)
    let text = string.join(lines, "\n") |> text.drop_start(column - 1)
    use #(script, _) <- result.map(string.split_once(text, "</script>"))
    script <> "</script>"
  }
  result.unwrap(script, "")
}

/// The script and the views after the cursor, because the code before it can
/// use them. The script keeps its line, because an import can go there.
fn other_blocks(after: String) -> String {
  let script = {
    use #(between, rest) <- result.try(string.split_once(after, "\n<script"))
    use #(script, _) <- result.map(string.split_once(rest, "</script>"))
    let lines = list.length(string.split(between, "\n"))
    string.repeat("\n", lines) <> "<script" <> script <> "</script>"
  }
  let views = {
    use part <- list.filter_map(
      string.split(after, "\n{#view ") |> list.drop(1),
    )
    use #(view, _) <- result.map(string.split_once(part, "{/view}"))
    "\n{#view " <> view <> "{/view}"
  }
  use <- bool.guard(views == [], result.unwrap(script, ""))
  result.unwrap(script, "") <> string.concat(views)
}
