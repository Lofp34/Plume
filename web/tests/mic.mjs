// node tests/mic.mjs — Web Audio simulé, aucun appel au matériel.
import assert from 'node:assert/strict';
import { startCapture } from '../public/microphone.js';

let Processor, processor, context, node, track, inputRate, fallback, denied, moduleURL;
globalThis.AudioWorkletProcessor = class {
  constructor() {
    this.port = {
      postMessage(data, transfer) {
        const copy = structuredClone(data, { transfer });
        queueMicrotask(() => node.port.onmessage?.({ data: copy }));
      }
    };
  }
};
globalThis.registerProcessor = (name, type) => {
  assert.equal(name, 'tiny-capture');
  Processor = type;
};
await import('../public/capture-worklet.js');

class FakeNode {
  connect() {}
  disconnect() { this.disconnected = true; }
}
globalThis.AudioWorkletNode = class extends FakeNode {
  constructor(ctx, name, options) {
    super();
    assert.equal(options.channelCount, 1);
    assert.equal(options.channelCountMode, 'explicit');
    processor = new Processor();
    node = this;
    this.port = {
      postMessage: data => processor.port.onmessage({ data }),
      close() { this.closed = true; }
    };
  }
};
globalThis.AudioContext = class {
  constructor() {
    context = this;
    this.sampleRate = inputRate;
    this.state = 'suspended';
    this.audioWorklet = {
      async addModule(url) {
        moduleURL = url;
        if (fallback) throw new Error('module indisponible');
      }
    };
  }
  async resume() { this.state = 'running'; }
  createMediaStreamSource() { return this.source = new FakeNode(); }
  createScriptProcessor() { return node = new FakeNode(); }
  async close() { this.state = 'closed'; }
};
Object.defineProperty(globalThis, 'navigator', { value: {
  mediaDevices: {
    async getUserMedia(constraints) {
      assert.equal(constraints.video, false);
      if (denied) throw new DOMException('refus', 'NotAllowedError');
      track = { readyState: 'live', stop() { this.readyState = 'ended'; } };
      return { getAudioTracks: () => [track], getTracks: () => [track] };
    }
  }
}, configurable: true });

function feed(data) {
  if (!fallback) processor.process([[data]]);
  else {
    const output = new Float32Array(data.length).fill(1);
    node.onaudioprocess({
      inputBuffer: { getChannelData: () => data },
      outputBuffer: { getChannelData: () => output }
    });
    assert.ok(output.every(x => x === 0));
  }
}

function cleaned() {
  assert.equal(context.state, 'closed');
  assert.equal(track.readyState, 'ended');
  assert.ok(context.source.disconnected);
  assert.ok(node.disconnected);
  assert.equal(context.onstatechange, null);
  if (!fallback) assert.ok(node.port.closed);
}

async function trial(rate, useFallback, f = 440) {
  inputRate = rate;
  fallback = useFallback;
  const levels = [];
  const session = await startCapture({
    onLevel: (level, time) => levels.push([level, time]),
    onInterruption: assert.fail
  });
  assert.equal(moduleURL.href, new URL('../public/capture-worklet.js', import.meta.url).href);
  const frames = rate + 131;
  for (let i = 0; i < frames;) {
    const count = Math.min(frames - i, fallback ? 2048 : [128, 64, 256, 511][Math.floor(i / 128) % 4]);
    feed(Float32Array.from({ length: count }, (_, j) => 0.3 * Math.sin(2 * Math.PI * f * (i + j) / rate)));
    i += count;
  }
  await Promise.resolve();
  const pcm = await session.stop();
  assert.equal(await session.stop(), pcm);
  cleaned();
  assert.equal(pcm.length, Math.round(frames * 16000 / rate));
  assert.ok(pcm.every(x => Number.isFinite(x) && Math.abs(x) <= 1));
  assert.ok(levels.length && levels.every(([v, s], i) => v >= 0 && v <= 1 && s > (levels[i - 1]?.[1] || 0)));
  const peak = pcm.subarray(100, 15800).reduce((a, x) => Math.max(a, Math.abs(x)), 0);
  if (f === 440) {
    assert.ok(Math.abs(peak - 0.3) < 0.002, String(peak));
    const cycles = pcm.subarray(0, 16000).reduce((n, x, i) => n + (x >= 0 && pcm[i - 1] < 0), 0);
    assert.ok(Math.abs(cycles - 440) <= 1);
  } else assert.ok(peak < 0.001, String(peak));
  return pcm;
}

for (const rate of [8000, 16000, 22050, 32000, 44100, 48000, 96000]) {
  const pcm = await trial(rate, false);
  assert.deepEqual(pcm, await trial(rate, true));
}
await trial(48000, false, 12000);

fallback = false;
inputRate = 48000;
const issues = [];
const callbacks = { onLevel() {}, onInterruption: message => issues.push(message) };
const recording = await startCapture(callbacks);
feed(new Float32Array(2123).fill(0.1));
context.state = 'interrupted';
context.onstatechange();
track.onended();
assert.equal(issues.length, 1);
assert.ok((await recording.stop()).length === Math.round(2123 / 3));
cleaned();

const cancelled = await startCapture(callbacks);
feed(new Float32Array(4096));
cancelled.cancel();
cancelled.cancel();
assert.equal((await cancelled.stop()).length, 0);
cleaned();

const interrupted = await startCapture(callbacks);
feed(new Float32Array(4500));
await Promise.resolve();
processor.port.onmessage = () => {}; // Processus suspendu, aucun accusé de réception.
track.onmute();
assert.equal((await interrupted.stop()).length, Math.round(4096 / 3));
cleaned();

denied = true;
await assert.rejects(startCapture(callbacks), { name: 'NotAllowedError' });
assert.equal(context.state, 'closed');
console.log('Micro simulé — 7 fréquences × 2 parcours, filtre, interruption, délai, annulation et refus validés.');
