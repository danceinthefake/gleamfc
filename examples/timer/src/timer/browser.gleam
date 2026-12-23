//// The parts of the browser that the app needs.

import lustre/effect.{type Effect}

/// Sends the time in milliseconds, now.
pub fn now(message: fn(Int) -> msg) -> Effect(msg) {
  use dispatch <- effect.from
  dispatch(message(do_now()))
}

@external(javascript, "./browser_ffi.mjs", "now")
fn do_now() -> Int

/// Waits, and then sends the time in milliseconds.
pub fn after(delay: Int, message: fn(Int) -> msg) -> Effect(msg) {
  use dispatch <- effect.from
  use <- do_after(delay)
  dispatch(message(do_now()))
}

@external(javascript, "./browser_ffi.mjs", "after")
fn do_after(delay: Int, then: fn() -> Nil) -> Nil

/// Sets the text of the browser tab.
pub fn title(text: String) -> Effect(msg) {
  use _ <- effect.from
  do_title(text)
}

@external(javascript, "./browser_ffi.mjs", "title")
fn do_title(text: String) -> Nil

/// Permits sound later. A browser starts a sound only after the person used
/// the page.
pub fn prepare_sound() -> Effect(msg) {
  use _ <- effect.from
  do_prepare_sound()
}

@external(javascript, "./browser_ffi.mjs", "prepare_sound")
fn do_prepare_sound() -> Nil

/// Plays two notes. The volume is from 0 to 100.
pub fn play(volume: Int) -> Effect(msg) {
  use _ <- effect.from
  do_play(volume)
}

@external(javascript, "./browser_ffi.mjs", "play")
fn do_play(volume: Int) -> Nil
