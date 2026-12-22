//// A JSON value of any shape. The language server passes most messages on, so
//// it must read and write JSON that it does not know.

import gleam/dict
import gleam/dynamic/decode.{type Decoder}
import gleam/json.{type Json}
import gleam/list
import gleam/result

pub type JsonValue {
  Null
  Bool(Bool)
  Int(Int)
  Float(Float)
  String(String)
  Array(List(JsonValue))
  Object(List(#(String, JsonValue)))
}

pub fn parse(text: String) -> Result(JsonValue, Nil) {
  json.parse(text, decoder()) |> result.replace_error(Nil)
}

pub fn to_string(value: JsonValue) -> String {
  value |> to_json |> json.to_string
}

fn decoder() -> Decoder(JsonValue) {
  use <- decode.recursive
  decode.one_of(decode.map(decode.string, String), or: [
    decode.map(decode.bool, Bool),
    decode.map(decode.int, Int),
    decode.map(decode.float, Float),
    decode.map(decode.list(decoder()), Array),
    decode.map(decode.dict(decode.string, decoder()), fn(fields) {
      Object(dict.to_list(fields))
    }),
    decode.success(Null),
  ])
}

fn to_json(value: JsonValue) -> Json {
  case value {
    Null -> json.null()
    Bool(value) -> json.bool(value)
    Int(value) -> json.int(value)
    Float(value) -> json.float(value)
    String(value) -> json.string(value)
    Array(items) -> json.array(items, to_json)
    Object(fields) ->
      json.object(list.map(fields, fn(field) { #(field.0, to_json(field.1)) }))
  }
}

/// The value at a path of field names.
pub fn get(value: JsonValue, path: List(String)) -> Result(JsonValue, Nil) {
  case path, value {
    [], _ -> Ok(value)
    [name, ..rest], Object(fields) -> {
      use field <- result.try(list.key_find(fields, name))
      get(field, rest)
    }
    _, _ -> Error(Nil)
  }
}

pub fn get_string(value: JsonValue, path: List(String)) -> Result(String, Nil) {
  case get(value, path) {
    Ok(String(text)) -> Ok(text)
    _ -> Error(Nil)
  }
}

pub fn get_int(value: JsonValue, path: List(String)) -> Result(Int, Nil) {
  case get(value, path) {
    Ok(Int(number)) -> Ok(number)
    _ -> Error(Nil)
  }
}

/// Sets one field of an object. Another value stays as it is.
pub fn set(value: JsonValue, name: String, field: JsonValue) -> JsonValue {
  case value {
    Object(fields) -> Object(list.key_set(fields, name, field))
    _ -> value
  }
}

/// Removes one field of an object.
pub fn delete(value: JsonValue, name: String) -> JsonValue {
  case value {
    Object(fields) -> Object(list.filter(fields, fn(field) { field.0 != name }))
    _ -> value
  }
}
