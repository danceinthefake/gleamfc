//// Makes a component file complete that a person still types.
////
//// `gleam lsp` needs a module for its list of names. While a person types, an
//// end tag, a `}`, or a `)` is often missing, so there is no module. The
//// functions here close all that is open at the cursor. They also leave out the
//// finished parts that give no names to the code at the cursor, because an
//// error in them stops the list.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string
import gleamfc/cursor.{type Cursor}
import gleamfc/language_server/place.{type Part, OpenCode}
import gleamfc/language_server/positions.{type Position}
import gleamfc/sfc
import gleamfc/text
import gleamfc/unfinished

/// The complete text. All positions to the cursor stay correct. The result
/// is an error if the cursor is not in Gleam code of the markup.
pub fn at(source: String, at: Position) -> Result(String, Nil) {
  let #(before, after) = positions.split_at(source, at)
  use #(code, block, closing, needed) <- result.try(
    case place.at_exact_end(before) {
      OpenCode(code:, block:, closing:, needed:, ..) ->
        Ok(#(code, block, closing, needed))
      _ -> Error(Nil)
    },
  )
  let before = only(cursor.new(before, 1, 1), needed, [])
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

/// The text with only the needed parts. All other parts become white space.
fn only(cur: Cursor, needed: List(Part), found: List(String)) -> String {
  case cursor.peek(cur), needed {
    Ok(_), [part, ..needed]
      if part.line == cur.line && part.column == cur.column
    -> {
      let rest = cursor.drop(cur, list.length(part.chars))
      only(rest, needed, list.fold(part.chars, found, list.prepend))
    }
    Ok(char), _ ->
      only(cursor.advance(cur), needed, [place.blank(char), ..found])
    Error(Nil), _ -> list.reverse(found) |> string.concat
  }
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

/// The script and the start of each view after the cursor, because the code
/// before it can use them. The script keeps its line, because an import can go there.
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
    use #(view, _) <- result.map(cursor.take_expression(cursor.new(part, 1, 1)))
    "\n{#view " <> view <> "}{/view}"
  }
  use <- bool.guard(views == [], result.unwrap(script, ""))
  result.unwrap(script, "") <> string.concat(views)
}
