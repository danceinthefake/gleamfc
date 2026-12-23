//// The parts of the browser that the app needs.

import lustre/effect.{type Effect}

/// The day now, in the time zone of the person.
@external(javascript, "./browser_ffi.mjs", "today")
pub fn today() -> Int

/// The name of a day, for example "Wednesday 23 December".
@external(javascript, "./browser_ffi.mjs", "long_name")
pub fn long_name(day: Int) -> String

/// The short name of the day of the week, for example "Wed".
@external(javascript, "./browser_ffi.mjs", "weekday")
pub fn weekday(day: Int) -> String

@external(javascript, "./browser_ffi.mjs", "day_of_month")
pub fn day_of_month(day: Int) -> Int

@external(javascript, "./browser_ffi.mjs", "load")
pub fn load(key: String) -> Result(String, Nil)

/// Saves a text. The result is False if the browser does not permit it.
@external(javascript, "./browser_ffi.mjs", "save")
fn do_save(key: String, text: String) -> Bool

pub fn save(key: String, text: String, then: fn(Bool) -> msg) -> Effect(msg) {
  use dispatch <- effect.from
  dispatch(then(do_save(key, text)))
}

/// Sends the day when it changes, for example at midnight.
pub fn on_new_day(message: fn(Int) -> msg) -> Effect(msg) {
  use dispatch <- effect.from
  do_on_new_day(fn(day) { dispatch(message(day)) })
}

@external(javascript, "./browser_ffi.mjs", "on_new_day")
fn do_on_new_day(send: fn(Int) -> Nil) -> Nil

/// Sends each key in `keys` that the person presses outside a text field.
pub fn on_key(keys: List(String), message: fn(String) -> msg) -> Effect(msg) {
  use dispatch <- effect.from
  do_on_key(keys, fn(key) { dispatch(message(key)) })
}

@external(javascript, "./browser_ffi.mjs", "on_key")
fn do_on_key(keys: List(String), send: fn(String) -> Nil) -> Nil

/// Sends the text when a different tab saves it.
pub fn on_save(key: String, message: fn(String) -> msg) -> Effect(msg) {
  use dispatch <- effect.from
  do_on_save(key, fn(text) { dispatch(message(text)) })
}

@external(javascript, "./browser_ffi.mjs", "on_save")
fn do_on_save(key: String, send: fn(String) -> Nil) -> Nil

/// Puts the focus on the element with this ID, after the next render.
pub fn focus(id: String) -> Effect(msg) {
  use _, _ <- effect.after_paint
  do_focus(id)
}

@external(javascript, "./browser_ffi.mjs", "focus")
fn do_focus(id: String) -> Nil
