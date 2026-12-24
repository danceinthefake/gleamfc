//// The definition of a name that Gleam does not know: a class in the markup.

import gleam/list
import gleam/result
import gleamfc/language_server/json_value.{type JsonValue, Array, Object, String}
import gleamfc/language_server/place.{Attribute, Class}
import gleamfc/language_server/positions.{type Position}
import gleamfc/language_server/style

/// The rules of the class at the cursor, as places in the file. The result is
/// an error if the cursor is not on a class, because Gleam can then answer.
pub fn definition(
  source: String,
  at: Position,
  uri: String,
) -> Result(JsonValue, Nil) {
  let #(before, after) = positions.split_at(source, at)
  use class <- result.map(
    case place.at_end(before <> place.rest_of_name(after)) {
      Class(prefix: "") -> Error(Nil)
      Class(prefix:) -> Ok(prefix)
      Attribute(prefix: "class:" <> class, ..) -> Ok(class)
      _ -> Error(Nil)
    },
  )
  Array(
    list.map(style.places_of(source, class), fn(range) {
      Object([
        #("uri", String(uri)),
        #("range", positions.range_to_json(range)),
      ])
    }),
  )
}
