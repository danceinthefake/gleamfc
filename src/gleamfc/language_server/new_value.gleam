//// Writes the branch of `update` for a message that only gives a new value to
//// a field of the model, for example `DraftChanged(String)` for the field
//// `draft: String`. Another message can need any code, so it has no branch
//// here.

import gleam/bool
import gleam/list
import gleam/result
import gleam/string
import gleamfc/codegen
import gleamfc/cursor
import gleamfc/language_server/outline
import gleamfc/language_server/positions.{Position}
import gleamfc/other_syntax
import gleamfc/text

/// The last word of a message that tells about a new value. `Removed` or
/// `Saved` can have a value too, but the field then needs other code.
const verbs = [
  "Changed", "Typed", "Toggled", "Picked", "Selected", "Chosen", "Switched",
  "Updated", "Edited", "Entered",
]

/// The name of the field for the pattern, and the code after the arrow.
pub type Branch {
  Branch(field: String, code: String)
}

/// `source` is the Gleam code with `update` and the type of the model.
/// `signature` is the text from the first argument of `update` to its `{`.
/// `type_` is the type of the only value in the message.
pub fn branch(
  source: String,
  signature: String,
  message: String,
  type_: String,
) -> Result(Branch, Nil) {
  use #(model, model_type) <- result.try(
    text.split_top_level(signature, ",")
    |> list.first
    |> result.try(string.split_once(_, ":")),
  )
  // The argument can also have a label.
  use model <- result.try(list.last(string.split(string.trim(model), " ")))
  let model_type = string.trim(model_type)
  use #(constructor, fields) <- result.try(record(source, model_type))
  use base <- result.try(
    list.find_map(verbs, fn(verb) {
      case string.ends_with(message, verb) && message != verb {
        True -> Ok(string.drop_end(message, string.length(verb)))
        False -> Error(Nil)
      }
    }),
  )
  let base = other_syntax.gleam_name(base)
  let names = case type_ {
    "Bool" -> [base, "is_" <> base, "has_" <> base]
    _ -> [base]
  }
  use field <- result.try(
    list.find(names, fn(name) {
      list.key_find(fields, name) == Ok(without_space(type_))
    }),
  )
  // The pattern hides the model if both have the same name.
  use <- bool.guard(field == model, Error(Nil))
  let new = constructor <> "(.." <> model <> ", " <> field <> ":)"
  use code <- result.map(returned(source, signature, model_type, new))
  Branch(field:, code:)
}

/// The constructor and the fields of a type with only one constructor. The
/// types of the fields have no white space.
fn record(
  source: String,
  name: String,
) -> Result(#(String, List(#(String, String))), Nil) {
  let head = "type " <> name <> " {"
  use #(_, rest) <- result.try(string.split_once(source, head))
  use #(body, _) <- result.try(cursor.take_expression(cursor.new(rest, 1, 1)))
  let body = without_comments(body)
  let constructors = case
    outline.definitions(head <> body <> "}", Position(0, 0))
  {
    [symbol, ..] -> symbol.children
    [] -> []
  }
  use #(constructor, fields) <- result.try(string.split_once(body, "("))
  case constructors {
    [_] -> {
      let fields =
        string.trim(fields)
        |> string.drop_end(1)
        |> text.split_top_level(",")
        |> list.filter_map(fn(field) {
          use #(name, type_) <- result.map(string.split_once(field, ":"))
          #(string.trim(name), without_space(type_))
        })
      Ok(#(string.trim(constructor), fields))
    }
    _ -> Error(Nil)
  }
}

fn without_comments(code: String) -> String {
  string.split(code, "\n")
  |> list.map(fn(line) {
    string.split_once(line, "//")
    |> result.map(fn(parts) { parts.0 })
    |> result.unwrap(line)
  })
  |> string.join("\n")
}

fn without_space(code: String) -> String {
  string.replace(code, " ", "")
  |> string.replace("\n", "")
  |> string.replace(",)", ")")
}

/// The code for the result of `update`: the model, or the model with no effect.
fn returned(
  source: String,
  signature: String,
  model_type: String,
  model: String,
) -> Result(String, Nil) {
  use #(_, type_) <- result.try(string.split_once(signature, ") -> "))
  let type_ = without_space(type_)
  use <- bool.guard(type_ == model_type, Ok(model))
  use #(_, effect) <- result.try(
    list.find(codegen.imports(source), fn(import_) {
      import_.0 == "lustre/effect"
    }),
  )
  let with_effect = fn(effect_type) {
    "#(" <> model_type <> "," <> effect_type <> "(Msg))"
  }
  case
    type_ == with_effect("Effect") || type_ == with_effect(effect <> ".Effect")
  {
    True -> Ok("#(" <> model <> ", " <> effect <> ".none())")
    False -> Error(Nil)
  }
}
