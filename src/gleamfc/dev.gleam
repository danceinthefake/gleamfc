//// The parts of `gleamfc dev` that are only text. gleamfc starts the server of
//// Lustre Dev Tools, and that server runs `gleam build` after each change.
//// gleamfc puts its own program with the name `gleam` before the real one, so
//// each of these builds compiles the components first. Thus, the browser
//// loads the page only after all files are current.

import gleam/bool
import gleam/option.{type Option, None, Some}
import gleam/string

/// The shell script that starts the server in the current directory. Its
/// standard input stays open while gleamfc runs. When gleamfc stops for any
/// reason, the script stops the server.
pub const server_script =
  "#!/bin/sh
# gleamfc wrote this file. It starts the server for gleamfc dev.
here=$(cd \"$(dirname \"$0\")\" && pwd)
PATH=\"$here/bin:$PATH\"
export PATH
(
  gleam run -m lustre/dev start >> \"$here/server.log\" 2>&1 < /dev/null
  echo stopped > \"$here/server.stopped\"
) &
cat > /dev/null
kill 0
"

/// The program that the server finds with the name `gleam`. For a build, it
/// runs gleamfc. It sends all other commands to the real `gleam`.
///
/// The server shows the output of a build only if the build has an error.
/// Thus, the program adds the output of a correct build to the log. The files
/// that gleamfc writes start one more build, and the program does not show the
/// same warnings again for it.
pub fn build_program(css_path: String) -> String {
  "#!/bin/sh
# gleamfc wrote this file. The server of gleamfc dev uses it as gleam.
here=$(cd \"$(dirname \"$0\")\" && pwd)
path=$(printf %s \":$PATH:\" | sed \"s#:$here:#:#g\")
path=${path#:}
PATH=${path%:}
real=$(command -v gleam)
if [ \"$1\" != build ]; then
  PATH=\"$here:$PATH\"
  export PATH
  exec \"$real\" \"$@\"
fi
export PATH
unset FORCE_COLOR
output=$(\"$real\" run --no-print-progress -m gleamfc -- compile --target=javascript " <> quote(
    "--css=" <> css_path,
  ) <> " 2>&1)
status=$?
last=\"$here/../server.last\"
if [ $status -ne 0 ]; then
  echo error > \"$last\"
  printf '%s\\n' \"$output\"
  exit $status
fi
written=$(printf '%s\\n' \"$output\" | grep '^  Compiled ')
# The server uses only the last change that it sees. If it sees the styles last,
# the browser does not load the new code. Thus, put a module in its place again.
# The server does not see a change of only the time of a file.
module=$(printf '%s\\n' \"$written\" | sed -n 's/^  Compiled .*\\.gleamfc -> //p' | tail -n 1)
if [ -n \"$module\" ] && printf '%s\\n' \"$written\" | grep -q '^  Compiled styles'; then
  cp \"$module\" \"$here/../module.tmp\" && mv \"$here/../module.tmp\" \"$module\"
fi
warnings=$(printf '%s\\n' \"$output\" | grep -v '^ *Compil')
if [ -n \"$written\" ] || [ \"$warnings\" != \"$(cat \"$last\" 2> /dev/null)\" ]; then
  printf '%s\\n' \"$output\" >> \"$here/../server.log\"
fi
printf '%s\\n' \"$warnings\" > \"$last\"
"
}

/// Writes a text as one word of a shell script.
fn quote(text: String) -> String {
  "'" <> string.replace(text, "'", "'\\''") <> "'"
}

/// The last line that Gleam prints before the server runs.
const server_runs = "Running lustre/dev.main"

/// The part of a log to show while the server starts. Before that, Gleam
/// compiles the packages and prints their warnings, which are not about the
/// project. The result is `None` if the server does not run yet.
pub fn after_start(log: String) -> Option(String) {
  case string.split_once(log, server_runs) {
    Ok(#(_, after)) -> Some(string.trim_start(after))
    Error(Nil) -> None
  }
}

/// Is it clear from the log why the server stopped? Then the message is
/// enough, and the long report of Erlang is not necessary.
pub fn is_known_stop(log: String) -> Bool {
  string.contains(string.lowercase(log), "eaddrinuse")
}

/// The error for a server that stopped, from its log.
pub fn stop_message(log: String) -> String {
  use <- bool.guard(
    is_known_stop(log),
    "The port of the server is in use. Stop the other program, or set a different port in gleam.toml:

  [tools.lustre.dev]
  port = 1235",
  )
  "The server of Lustre Dev Tools stopped."
}
