export const now = () => Date.now();
export const after = (delay, then) => void setTimeout(then, delay);
export const title = (text) => void (document.title = text);

let audio;

export function prepare_sound() {
  audio ??= new AudioContext();
  audio.resume();
}

export function play(volume) {
  prepare_sound();
  [660, 880].forEach((frequency, index) => {
    const start = audio.currentTime + index * 0.25;
    const note = audio.createOscillator();
    const gain = audio.createGain();
    note.frequency.value = frequency;
    // A short fade at the end prevents a click.
    gain.gain.setValueAtTime(volume / 200, start);
    gain.gain.exponentialRampToValueAtTime(0.0001, start + 0.6);
    note.connect(gain).connect(audio.destination);
    note.start(start);
    note.stop(start + 0.6);
  });
}
