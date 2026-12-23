// The part of the test that runs in the browser.

const parse = (html) => Document.parseHTMLUnsafe(`<!doctype html><body>${html}`).body;
const nextFrames = () => new Promise((resolve) => setTimeout(resolve, 150));

/** The content of a component: in its shadow root if it has local state. */
const contentOf = (container, isLocal) =>
  isLocal ? container.firstElementChild.shadowRoot : container;

// NODES -----------------------------------------------------------------------

/** Attributes that Lustre or gleamfc adds. */
const addedAttributes = ["xmlns", "data-lustre-key"];

function attributeText(element, { name, value }) {
  if (addedAttributes.includes(name)) return "";
  // Lustre writes the default value of a checked checkbox during hydration.
  if (name === "value" && value === "on" && element.type === "checkbox") return "";
  if (name === "class") {
    const names = value.split(/\s+/).filter((one) => one !== "" && !one.startsWith("gleamfc-"));
    return names.length > 0 ? `class=${[...new Set(names)].sort().join(" ")}` : "";
  }
  if (name === "style") {
    return `style=${element.style.cssText.split(/; ?/).filter(Boolean).sort().join("; ")}`;
  }
  return `${name}=${JSON.stringify(value)}`;
}

/** Writes a tree as text. Comments are ignored, and adjacent text is joined. */
function describe(node, isPreserved = false) {
  let result = "";
  let text = "";
  const endText = () => {
    if (text !== "") result += `${JSON.stringify(isPreserved ? text : text.replace(/[ \n\t]+/g, " "))} `;
    text = "";
  };
  for (const child of node.childNodes) {
    if (child.nodeType === Node.TEXT_NODE) text += child.data;
    if (child.nodeType !== Node.ELEMENT_NODE) continue;
    endText();
    const kind = child.namespaceURI.endsWith("svg") ? "svg:" : "";
    const attributes = [...child.attributes].map((one) => attributeText(child, one)).filter(Boolean);
    const inner = describe(child, isPreserved || ["pre", "textarea"].includes(child.localName));
    result += `<${[kind + child.localName, ...attributes.sort()].join(" ")}>[ ${inner}] `;
  }
  endText();
  return result;
}

/** Shows the first place where two texts differ. */
function difference(want, got) {
  let index = 0;
  while (index < want.length && want[index] === got[index]) index++;
  const part = (text) => text.slice(Math.max(0, index - 70), index + 90);
  return `\n    want: ${part(want)}\n    got:  ${part(got)}`;
}

// CLICKS ----------------------------------------------------------------------

/** What a click must do, from the `data-` attributes of the elements. */
function expectedClick(target, root) {
  const messages = [];
  let isPrevented = false;
  for (let node = target; node && node !== root; node = node.parentElement) {
    if ("message" in node.dataset) messages.push(node.dataset.message);
    if ("prevent" in node.dataset) isPrevented = true;
    if ("stop" in node.dataset) break;
  }
  return { messages, isPrevented };
}

/** Clicks each element that has an event, and also its first child. */
function clickAll(root) {
  const marked = [...root.querySelectorAll("[data-message], [data-stop], [data-prevent]")];
  const targets = new Set(marked.flatMap((one) => [one, one.firstElementChild ?? one]));
  const expected = [];
  const problems = [];
  for (const target of targets) {
    // A browser ignores a click on a disabled button.
    if (target.closest(":disabled")) continue;
    const click = new MouseEvent("click", { bubbles: true, cancelable: true });
    // Stop the browser from its own action, for example from opening a link,
    // and record if the app does the same.
    click.preventDefault();
    let isPrevented = false;
    Object.defineProperty(click, "preventDefault", { value: () => (isPrevented = true) });
    const want = expectedClick(target, root);
    target.dispatchEvent(click);
    expected.push(...want.messages);
    if (isPrevented !== want.isPrevented) {
      problems.push(`the default action of <${target.localName}> is ${isPrevented ? "" : "not "}stopped`);
    }
  }
  return { expected, problems };
}

// MARKUP ----------------------------------------------------------------------

/** A change that hydration must not make. An empty text is not a problem. */
function isBadChange({ type, addedNodes, removedNodes }) {
  const isContent = (node) =>
    node.nodeType === Node.ELEMENT_NODE || (node.nodeType === Node.TEXT_NODE && node.data !== "");
  return type === "characterData" || [...addedNodes, ...removedNodes].some(isContent);
}

/** `cases` has the expected HTML, and `server` has the HTML of the server. */
export async function compareMarkup(cases, server) {
  const app = await import("/build/dev/javascript/fuzz/main.mjs");
  const views = app.views().toArray();
  const problems = [];
  const report = (index, message) => problems.push({ index, message });

  const mounted = ["client", "hydrated"].flatMap((kind) =>
    cases.map(({ html, isLocal }, index) => {
      const container = document.createElement("div");
      container.id = `${kind}-${index}`;
      document.body.append(container);
      const log = [];
      container.addEventListener("fuzz", (event) => log.push(event.detail));
      const want = describe(parse(html));
      if (kind === "client") return { kind, index, isLocal, container, log, want };

      const served = describe(contentOf(parse(server[index]), isLocal));
      if (served !== want) report(index, `the server HTML differs${difference(want, served)}`);
      container.setHTMLUnsafe(server[index]);
      const observer = new MutationObserver(() => {});
      const changes = { subtree: true, childList: true, characterData: true };
      observer.observe(container, changes);
      if (isLocal) observer.observe(contentOf(container, isLocal), changes);
      // The observer calls its function before the check, so keep the records.
      const records = [];
      observer.takeRecords();
      const keep = new MutationObserver((list) => records.push(...list));
      keep.observe(container, changes);
      if (isLocal) keep.observe(contentOf(container, isLocal), changes);
      observer.disconnect();
      return { kind, index, isLocal, container, log, want, records };
    }),
  );

  app.register();
  for (const { index, container, log } of mounted) {
    app.start(views[index], `#${container.id}`, (message) => log.push(message));
  }
  await nextFrames();

  for (const one of mounted) {
    const { kind, index, isLocal, container, want, records } = one;
    const content = contentOf(container, isLocal);
    const got = describe(content);
    if (got !== want) report(index, `the ${kind} page differs${difference(want, got)}`);
    const change = records?.find(isBadChange);
    if (change) {
      const place = change.target.outerHTML ?? change.target.data ?? "the shadow root";
      report(index, `hydration changes the page in ${place.slice(0, 200)}`);
    }
    Object.assign(one, clickAll(content));
  }
  await nextFrames();

  let clicks = 0;
  for (const { kind, index, log, expected, problems } of mounted) {
    clicks += expected.length;
    for (const problem of problems) report(index, `${kind}: ${problem}`);
    if (log.join() !== expected.join()) {
      report(index, `${kind}: the messages of the clicks are ${log.join()}, not ${expected.join()}`);
    }
  }
  return { problems, clicks };
}

// STYLES ----------------------------------------------------------------------

const properties = [
  "color", "maxWidth", "marginLeft", "borderTopWidth", "content", "backgroundImage", "letterSpacing", "paddingTop",
];

/** The computed style of each element, in a page that has only this component. */
function computedStyles(html, css) {
  const frame = document.createElement("iframe");
  document.body.append(frame);
  const page = frame.contentDocument;
  page.open();
  page.write(`<!doctype html><style></style><body>${html}`);
  page.close();
  page.querySelector("style").textContent = css;
  const result = [];
  for (const element of page.body.querySelectorAll("*")) {
    for (const pseudo of [null, "::before", "::after"]) {
      const style = frame.contentWindow.getComputedStyle(element, pseudo);
      for (const property of properties) {
        const place = element.outerHTML.slice(0, 80).replace(/\s+/g, " ");
        const name = `${property} of ${place}${pseudo ?? ""}`;
        result.push({ name, value: style[property] });
      }
    }
  }
  frame.remove();
  return result;
}

/**
 * `scoped` has the generated CSS of each component. `unused` has the selectors
 * in the warnings. No element can match them.
 */
export function compareStyles(cases, server, scoped, unused) {
  const problems = [];
  cases.forEach(({ html, css }, index) => {
    const [want, got] = [computedStyles(html, css), computedStyles(server[index], scoped[index])];
    const place = want.findIndex((one, position) => one.value !== got[position]?.value);
    if (place >= 0) {
      const { name, value } = want[place];
      problems.push({ index, message: `the style differs: ${name}: want ${value}, got ${got[place]?.value}` });
    }
    const page = parse(html);
    for (const selector of unused[index]) {
      if (page.querySelector(selector.replace(/::?(before|after)$/, ""))) {
        problems.push({ index, message: `the warning is wrong, an element matches ${selector}` });
      }
    }
  });
  return { problems };
}
