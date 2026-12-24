// A small language server client. It starts the gleamfc language server in a
// project, as an editor does.
import { spawn } from "node:child_process";
import { pathToFileURL } from "node:url";

export class Client {
  constructor(root, args = []) {
    this.root = root;
    this.next = 1;
    this.waiting = new Map();
    this.diagnostics = new Map();
    this.listeners = new Set();
    this.server = spawn(
      "gleam",
      ["run", "--no-print-progress", ...args, "-m", "gleamfc", "--", "lsp"],
      { cwd: root, stdio: ["pipe", "pipe", "ignore"] },
    );
    // If the server stops, each open request fails at once.
    this.server.on("exit", (code) => {
      for (const answer of this.waiting.values()) answer({ stopped: code });
    });
    let data = Buffer.alloc(0);
    this.server.stdout.on("data", (chunk) => {
      data = Buffer.concat([data, chunk]);
      for (;;) {
        const end = data.indexOf("\r\n\r\n");
        if (end < 0) return;
        const length = Number(/Content-Length: (\d+)/.exec(data.toString("utf8", 0, end))[1]);
        if (data.length < end + 4 + length) return;
        this.receive(JSON.parse(data.toString("utf8", end + 4, end + 4 + length)));
        data = data.subarray(end + 4 + length);
      }
    });
  }

  receive(message) {
    if (message.method && message.id !== undefined) {
      // A request of the server, for example to show the progress.
      this.send({ id: message.id, result: null });
    } else if (message.method === "textDocument/publishDiagnostics") {
      this.diagnostics.set(message.params.uri, message.params.diagnostics);
      for (const listener of this.listeners) listener();
    } else if (message.id !== undefined) {
      this.waiting.get(message.id)?.(message);
      this.waiting.delete(message.id);
    }
  }

  send(message) {
    const text = JSON.stringify({ jsonrpc: "2.0", ...message });
    this.server.stdin.write(`Content-Length: ${Buffer.byteLength(text)}\r\n\r\n${text}`);
  }

  request(method, params) {
    const id = this.next++;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error(`no answer to ${method}`)), 30000);
      this.waiting.set(id, (message) => {
        clearTimeout(timer);
        if ("stopped" in message) reject(new Error(`the server stopped with ${message.stopped}`));
        else resolve(message);
      });
      this.send({ id, method, params });
    });
  }

  async start() {
    const rootUri = pathToFileURL(this.root).href;
    const capabilities = {
      textDocument: { hover: {}, completion: {}, definition: {}, publishDiagnostics: {} },
    };
    const answer = await this.request("initialize", { processId: null, rootUri, capabilities });
    this.send({ method: "initialized", params: {} });
    return answer.result;
  }

  uri(path) {
    return pathToFileURL(`${this.root}/${path}`).href;
  }

  open(path, text) {
    const textDocument = { uri: this.uri(path), languageId: "gleamfc", version: 1, text };
    this.send({ method: "textDocument/didOpen", params: { textDocument } });
  }

  change(path, text) {
    const params = { textDocument: { uri: this.uri(path), version: 2 }, contentChanges: [{ text }] };
    this.send({ method: "textDocument/didChange", params });
  }

  // Asks for something at the place of `|` in `marked`, a part of `text`.
  // `more` has the other parameters of the request.
  async at(method, path, text, marked, more = {}) {
    return (await this.answerAt(method, path, text, marked, more)).result;
  }

  // The same, with the complete answer. It can have an error.
  async answerAt(method, path, text, marked, more = {}) {
    const position = this.position(text, marked);
    const params = { textDocument: { uri: this.uri(path) }, position, ...more };
    return this.request(`textDocument/${method}`, params);
  }

  // The code action with a title at a place.
  async action(path, text, marked, title) {
    const at = this.position(text, marked);
    const more = { range: { start: at, end: at }, context: { diagnostics: [] } };
    const actions = await this.at("codeAction", path, text, marked, more);
    return actions.find((action) => action.title === title);
  }

  position(text, marked) {
    const found = text.indexOf(marked.replace("|", ""));
    if (found < 0) throw new Error(`not in the text: ${marked}`);
    const before = text.slice(0, found + marked.indexOf("|"));
    const line = before.split("\n").length - 1;
    const character = before.length - before.lastIndexOf("\n") - 1;
    return { line, character };
  }

  async format(path) {
    const params = { textDocument: { uri: this.uri(path) }, options: { tabSize: 2, insertSpaces: true } };
    return (await this.request("textDocument/formatting", params)).result;
  }

  // Waits until the diagnostics of a file satisfy `test`.
  waitFor(path, test) {
    const uri = this.uri(path);
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.listeners.delete(look);
        reject(new Error(`diagnostics: ${JSON.stringify(this.diagnostics.get(uri))}`));
      }, 30000);
      const look = () => {
        const items = this.diagnostics.get(uri);
        if (!items || !test(items)) return;
        clearTimeout(timer);
        this.listeners.delete(look);
        resolve(items);
      };
      this.listeners.add(look);
      look();
    });
  }

  async stop() {
    const exited = new Promise((resolve) => this.server.on("exit", resolve));
    await this.request("shutdown");
    this.send({ method: "exit" });
    return exited;
  }
}

// The text that a range covers.
export function textOf(text, { start, end }) {
  const lines = text.split("\n");
  if (start.line === end.line) return lines[start.line].slice(start.character, end.character);
  return [
    lines[start.line].slice(start.character),
    ...lines.slice(start.line + 1, end.line),
    lines[end.line].slice(0, end.character),
  ].join("\n");
}

// The text after the edits of a rename.
export function applyEdits(text, edits) {
  const lines = text.split("\n");
  const offset = ({ line, character }) =>
    lines.slice(0, line).reduce((sum, line) => sum + line.length + 1, 0) + character;
  return edits
    .map(({ range, newText }) => [offset(range.start), offset(range.end), newText])
    // Edits at the same place keep their order, so the last one is first here.
    .reverse()
    .sort((a, b) => b[0] - a[0])
    .reduce((text, [start, end, added]) => text.slice(0, start) + added + text.slice(end), text);
}
