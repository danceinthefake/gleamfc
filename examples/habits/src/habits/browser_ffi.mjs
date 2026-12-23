import { Result$Error, Result$Ok } from "../gleam.mjs";

const dayLength = 24 * 60 * 60 * 1000;

// Use the local date, but count in UTC. There, each day has the same length.
export function today() {
  const now = new Date();
  return Date.UTC(now.getFullYear(), now.getMonth(), now.getDate()) / dayLength;
}

const format = (options) => {
  const formatter = new Intl.DateTimeFormat("en-GB", { timeZone: "UTC", ...options });
  return (day) => formatter.format(new Date(day * dayLength)).replace(",", "");
};
export const long_name = format({ weekday: "long", day: "numeric", month: "long" });
export const weekday = format({ weekday: "short" });
export const day_of_month = (day) => new Date(day * dayLength).getUTCDate();

// A browser can refuse the storage, for example in a private window.
export function load(key) {
  try {
    const text = localStorage.getItem(key);
    return text === null ? Result$Error(undefined) : Result$Ok(text);
  } catch {
    return Result$Error(undefined);
  }
}

export function save(key, text) {
  try {
    localStorage.setItem(key, text);
    return true;
  } catch {
    return false;
  }
}

export function on_new_day(send) {
  let last = today();
  const check = () => {
    if (today() === last) return;
    last = today();
    send(last);
  };
  // A computer that sleeps stops the timer, so check when the page shows too.
  setInterval(check, 30_000);
  document.addEventListener("visibilitychange", check);
}

export function on_key(keys, send) {
  const known = keys.toArray();
  document.addEventListener("keydown", (event) => {
    const isText = event.target.closest?.("input, textarea, select, [contenteditable]");
    if (isText || event.ctrlKey || event.metaKey || event.altKey || !known.includes(event.key)) return;
    event.preventDefault();
    send(event.key);
  });
}

export function on_save(key, send) {
  addEventListener("storage", (event) => {
    if (event.key === key && event.newValue !== null) send(event.newValue);
  });
}

export function focus(id) {
  document.getElementById(id)?.focus();
}
