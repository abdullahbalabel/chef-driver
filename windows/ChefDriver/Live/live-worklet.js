// Sound that Chef hands in, piece by piece, as if it came from a microphone.
class Fed extends AudioWorkletProcessor {
  constructor() {
    super();
    this.waiting = [];
    this.at = 0;
    this.port.onmessage = e => {
      if (e.data === 'forget') { this.waiting = []; this.at = 0; return; }
      this.waiting.push(e.data);
      if (this.waiting.length > 10) { this.waiting.splice(0, this.waiting.length - 4); this.at = 0; } // after a hitch: never later and later
    };
  }
  process(_, outputs) {
    const out = outputs[0][0];
    for (let i = 0; i < out.length; i++) {
      if (this.waiting.length === 0) { out[i] = 0; continue; }
      out[i] = this.waiting[0][this.at++];
      if (this.at >= this.waiting[0].length) { this.waiting.shift(); this.at = 0; }
    }
    return true;
  }
}
// Hands out what passes, in pieces of 50 ms.
class Tap extends AudioWorkletProcessor {
  constructor() { super(); this.piece = new Float32Array(sampleRate / 20); this.at = 0; }
  process(inputs) {
    const sound = inputs[0][0];
    if (!sound) return true;
    for (const s of sound) {
      this.piece[this.at++] = s;
      if (this.at === this.piece.length) { this.port.postMessage(this.piece); this.piece = new Float32Array(this.piece.length); this.at = 0; }
    }
    return true;
  }
}
// The same voice, a little slower: pieces of 50 ms laid over each other where they fit best, so that it doesn't get deeper.
// What it is behind is made good in the pauses.
class Slow extends AudioWorkletProcessor {
  constructor({ processorOptions: { pace } }) {
    super();
    [this.slow, this.pace] = [pace, 1]; // slower only while somebody hears it: what is only waited for goes by as it comes
    [this.whole, this.over, this.seek] = [0.05, 0.01, 0.015].map(s => Math.round(s * sampleRate));
    this.need = this.whole + this.seek;
    this.sound = new Float32Array(sampleRate * 10);
    this.ready = new Float32Array(this.whole - this.over);
    this.tail = new Float32Array(this.over);
    this.port.onmessage = ({ data }) => { this.pace = data ? this.slow : 1; if (!data) this.forget(); };
    this.forget();
  }
  // Nobody may hear the rest.
  forget() { this.from = this.to = this.part = this.quiet = 0; this.loudTo = -1; this.at = this.ready.length; this.tail.fill(0); this.tells(); }
  // Something is still to come that can be heard.
  tells() { const waits = this.loudTo >= this.from; if (waits !== this.waits) { this.waits = waits; this.port.postMessage(waits); } }

  take(more) {
    if (this.to + more.length > this.sound.length) {
      if (this.to - this.from + more.length > this.sound.length) this.forget(); // never happens: it is a few seconds long at most
      this.sound.copyWithin(0, this.from, this.to);
      this.to -= this.from; this.loudTo = Math.max(-1, this.loudTo - this.from); this.from = 0;
    }
    this.sound.set(more, this.to);
    for (let i = 0; i < more.length; i++) if (Math.abs(more[i]) > 0.01) this.loudTo = this.to + i;
    this.to += more.length;
  }

  // Where the next piece goes on best from the end of the last one.
  fits() {
    const { sound, tail, from, over } = this;
    let best = 0, most = -Infinity;
    for (let k = 0; k <= this.seek; k += 2) {
      let same = 0, size = 1e-6;
      for (let i = 0; i < over; i += 2) { const s = sound[from + k + i]; same += s * tail[i]; size += s * s; }
      const share = same / Math.sqrt(size);
      if (share > most) { most = share; best = k; }
    }
    return best;
  }

  piece() {
    const { sound, tail, ready, over } = this, behind = this.to - this.from - this.need;
    const at = this.from + this.fits();
    for (let i = 0; i < over; i++) ready[i] = tail[i] + (sound[at + i] - tail[i]) * i / over;
    ready.set(sound.subarray(at + over, at + ready.length), over);
    tail.set(sound.subarray(at + ready.length, at + this.whole));
    this.at = 0;
    const isQuiet = this.isQuiet(this.need);
    this.quiet = isQuiet ? this.quiet + ready.length : 0;
    // Too far behind, it goes as fast as it comes: what is stopped in the middle must not lose much. A pause keeps a third of a second.
    const step = ready.length * (behind > 0.5 * sampleRate ? 1 : this.pace) + this.part;
    let on = Math.floor(step);
    this.part = step - on;
    if (this.quiet > 0.33 * sampleRate) on = Math.max(on, Math.min(this.need - this.seek, on + Math.max(0, behind - 128))); // never past what is known to be quiet
    this.from += Math.min(on, this.to - this.from);
    this.tells();
  }
  isQuiet(length) { for (let i = this.from; i < this.from + length; i += 4) if (Math.abs(this.sound[i]) > 0.01) return false; return true; }

  process(inputs, outputs) {
    const out = outputs[0][0];
    this.take(inputs[0][0] ?? new Float32Array(out.length));
    for (let i = 0; i < out.length; i++) {
      if (this.at >= this.ready.length) { if (this.to - this.from < this.need) { out[i] = 0; continue; } this.piece(); }
      out[i] = this.ready[this.at++];
    }
    return true;
  }
}
registerProcessor('chef-slow', Slow);
registerProcessor('chef-fed', Fed);
registerProcessor('chef-tap', Tap);
