// Random numbers with a seed. The same seed always gives the same components.

let state = 0;
let names = 0;

export function start(seed) {
  state = seed | 0;
  names = 0;
}

/** The state now. Give it to `restore` to make the same choices again. */
export const save = () => [state, names];

export function restore([savedState, savedNames]) {
  state = savedState;
  names = savedNames;
}

/** A number from 0 to 1 (the mulberry32 algorithm). */
export function random() {
  state = (state + 0x6d2b79f5) | 0;
  let mixed = Math.imul(state ^ (state >>> 15), 1 | state);
  mixed = (mixed + Math.imul(mixed ^ (mixed >>> 7), 61 | mixed)) ^ mixed;
  return ((mixed ^ (mixed >>> 14)) >>> 0) / 4294967296;
}

/** A whole number that is less than `limit`. */
export const below = (limit) => Math.floor(random() * limit);
export const pick = (items) => items[below(items.length)];
export const chance = (probability) => random() < probability;
export const times = (count, make) => Array.from({ length: count }, (_, index) => make(index));
/** A name that no other part of the component has. */
export const unique = (prefix) => `${prefix}_${names++}`;
