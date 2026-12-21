//// The SSG build. Run it with `gleam run -m ssg`. It writes static pages
//// and their assets to `dist/`. Any static file server can serve `dist/`.

import filepath
import gleam/io
import gleam/list
import page
import server
import shared/state
import simplifile

const out = "dist"

/// Each route and the count that its page starts with.
const routes = [#("index.html", 0), #("ten/index.html", 10)]

pub fn main() -> Nil {
  let _ = simplifile.delete(out)
  list.each(routes, fn(route) {
    let #(path, count) = route
    write(path, page.render(state.init(count), page.Ssg))
  })
  let assert Ok(_) =
    simplifile.copy_file(server.css_file, filepath.join(out, "gleamfc.css"))
  let assert Ok(_) =
    simplifile.copy_directory(server.client_js, filepath.join(out, "js"))
  io.println("Wrote " <> out <> "/")
}

fn write(path: String, html: String) -> Nil {
  let target = filepath.join(out, path)
  let assert Ok(_) =
    simplifile.create_directory_all(filepath.directory_name(target))
  let assert Ok(_) = simplifile.write(target, html)
  io.println("  " <> target)
}
