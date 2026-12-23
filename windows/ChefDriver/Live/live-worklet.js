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
registerProcessor('chef-fed', Fed);
registerProcessor('chef-tap', Tap);
