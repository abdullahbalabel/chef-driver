// The sound of a live conversation: the user's voice out, the answer in. Chef decides here, on this PC, when the microphone
// may be heard outside (`mic`) and when the answer may be heard in the room (`gate`); both start closed.
const tell = (what, more = {}) => chrome.webview.postMessage({ what, turn, ...more });
const rate = 48000, held = 0.25;
const pace = 0.92; // how fast the answer is read: as it comes, it is a little hurried
let context, peer, events, outgoing, micGate, speakerGate, fed, stream, isLoud = false, quietSince = 0, slow, waits = false;
let turn = 0; // which opening it is: one that was shut while it began ends without a sound

const bytes = floats => { const n = new Int16Array(floats.length); for (let i = 0; i < n.length; i++) n[i] = Math.max(-1, Math.min(1, floats[i])) * 32767; return new Uint8Array(n.buffer); };
const text = b => { let s = ''; for (let i = 0; i < b.length; i += 4096) s += String.fromCharCode(...b.subarray(i, i + 4096)); return btoa(s); };

async function open({ microphone, turn: mine }) {
  shut();
  turn = mine;
  const own = context = new AudioContext({ sampleRate: rate });
  await own.audioWorklet.addModule('live-worklet.js');
  if (turn !== mine) return;
  await own.resume();
  if (turn !== mine) return;
  const to = context.createMediaStreamDestination();
  micGate = context.createGain();
  micGate.gain.value = 0;
  micGate.connect(to);
  let from;
  if (microphone) {
    const heard = await navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true }, video: false });
    if (turn !== mine) { for (const t of heard.getTracks()) t.stop(); return; }
    stream = heard;
    from = context.createMediaStreamSource(stream);
    // What the ears on this PC hear, without Chef's own voice in it: every third number is 16,000 a second.
    const low = context.createBiquadFilter();
    low.type = 'lowpass';
    low.frequency.value = 7000;
    const tap = new AudioWorkletNode(context, 'chef-tap', { numberOfOutputs: 0 });
    tap.port.onmessage = e => { if (turn !== mine) return; const less = new Float32Array(e.data.length / 3); for (let i = 0; i < less.length; i++) less[i] = e.data[i * 3]; tell('heard', { sound: text(bytes(less)) }); };
    from.connect(low).connect(tap);
  } else from = fed = new AudioWorkletNode(context, 'chef-fed', { numberOfInputs: 0, outputChannelCount: [1] });
  from.connect(micGate);

  peer = new RTCPeerConnection();
  outgoing = to.stream.getAudioTracks()[0];
  outgoing.enabled = false;
  peer.addTrack(outgoing, to.stream);
  peer.ontrack = e => {
    const answer = e.streams[0] ?? new MediaStream([e.track]);
    document.getElementById('kept').srcObject = answer; // without it Chromium plays nothing
    // The words arrive a moment before their sound. Held back a little longer, a wrong one is never heard.
    const later = context.createDelay(1);
    later.delayTime.value = held;
    speakerGate = context.createGain();
    speakerGate.gain.value = 0;
    const tap = new AudioWorkletNode(context, 'chef-tap', { numberOfOutputs: 0 });
    tap.port.onmessage = m => loud(m.data);
    const mine = slow = new AudioWorkletNode(context, 'chef-slow', { outputChannelCount: [1], channelCount: 1, channelCountMode: 'explicit', processorOptions: { pace } });
    slow.port.onmessage = m => { if (slow === mine) waits = m.data; };
    context.createMediaStreamSource(answer).connect(slow).connect(later).connect(speakerGate).connect(context.destination);
    later.connect(tap); // before the gate: also what nobody may hear has to be over before the next thing is said
  };
  peer.onconnectionstatechange = () => { if (['failed', 'closed'].includes(peer?.connectionState)) tell('lost', { why: peer.connectionState }); };
  events = peer.createDataChannel('oai-events');
  events.onopen = () => tell('connected');
  events.onclose = () => tell('lost', { why: 'closed' });
  const line = peer;
  const offer = await line.createOffer();
  if (turn !== mine) return;
  await line.setLocalDescription(offer);
  if (turn !== mine) return;
  tell('offer', { sdp: peer.localDescription.sdp });
}

function loud(piece) {
  let sum = 0;
  for (const s of piece) sum += s * s;
  const now = performance.now();
  // A pause in what is read isn't the end of it: the rest still waits here.
  if (waits || Math.sqrt(sum / piece.length) > 0.006) { quietSince = 0; if (!isLoud) { isLoud = true; tell('speaks', { on: true }); } }
  else if (isLoud) { quietSince ||= now; if (now - quietSince > 400) { isLoud = false; tell('speaks', { on: false }); } }
}

function shut() {
  if (peer) { peer.onconnectionstatechange = null; if (events) events.onclose = events.onopen = null; events?.close(); peer.close(); }
  for (const t of stream?.getTracks() ?? []) t.stop();
  context?.close().catch(() => { });
  document.getElementById('kept').srcObject = null;
  context = peer = events = outgoing = micGate = speakerGate = fed = stream = slow = undefined;
  isLoud = waits = false;
}

const set = (gate, on) => { if (!gate) return; gate.gain.cancelScheduledValues(0); gate.gain.value = on ? 1 : 0; };

chrome.webview.addEventListener('message', async ({ data }) => {
  if (data.what === 'shut') { turn = data.turn; shut(); return; }
  if (data.what !== 'open' && data.turn !== turn) return;
  try {
    switch (data.what) {
      case 'open': await open(data); break;
      case 'answer': await peer?.setRemoteDescription({ type: 'answer', sdp: data.sdp }); break;
      // What still waits to be said was said before: it is for nobody.
      case 'mic': fed?.port.postMessage('forget'); set(micGate, data.on); if (outgoing) outgoing.enabled = data.on; break;
      case 'gate': set(speakerGate, data.on); slow?.port.postMessage(data.on); break; // shut: the rest is for nobody
      case 'feed': {
        if (!outgoing?.enabled) break;
        const b = Uint8Array.from(atob(data.sound), c => c.charCodeAt(0)), n = new Int16Array(b.buffer), more = new Float32Array(n.length * 3);
        for (let i = 0; i < n.length; i++) { const a = n[i] / 32768, z = (n[i + 1] ?? n[i]) / 32768; for (let k = 0; k < 3; k++) more[i * 3 + k] = a + (z - a) * k / 3; }
        fed?.port.postMessage(more);
        break;
      }
    }
  } catch (e) { if (data.turn === turn) tell('failed', { step: data.what, why: `${e.name}: ${e.message}` }); }
});
tell('here');
