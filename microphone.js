const rate = 16000;

// Rééchantillonnage continu à partir de la fréquence native du contexte Web Audio.
// Le filtre passe-bas évite de replier les hautes fréquences dans la bande vocale.
// Seul le son mono à 16 kHz est conservé pendant la prise.
function recorder(inputRate,onSamples) {
  const ratio = inputRate / rate;
  const radius = Math.max(12, Math.ceil(12 * ratio));
  const phases = 160;
  const cutoff = 0.9 / Math.max(1, ratio);
  const filters = Array.from({ length: phases + 1 }, (_, phase) => {
    const taps = new Float32Array(radius * 2);
    let sum = 0;
    for (let k = 0; k < taps.length; k++) {
      const t = Math.PI * (k - radius + 1 - phase / phases);
      const window = 0.5 + 0.5 * Math.cos(t / radius);
      taps[k] = (t === 0 ? cutoff : Math.sin(t * cutoff) / t) * window;
      sum += taps[k];
    }
    return taps.map(x => x / sum);
  });
  const blocks = [];
  let overlap = new Float32Array(radius * 2);
  let frames = 0;
  let written = 0;

  function append(input, final = false) {
    const buffer = new Float32Array(overlap.length + input.length);
    buffer.set(overlap);
    buffer.set(input, overlap.length);
    const start = frames - overlap.length;
    frames += final ? 0 : input.length;
    const limit = final ? Math.round(frames / ratio) : Math.max(0, Math.ceil((frames - radius) / ratio));
    const output = new Float32Array(limit - written);
    for (let i = 0; i < output.length; i++) {
      const position = (written + i) * ratio;
      const center = Math.floor(position);
      const taps = filters[Math.round((position - center) * phases)];
      const offset = center - start - radius + 1;
      let value = 0;
      for (let k = 0; k < taps.length; k++) value += taps[k] * buffer[offset + k];
      output[i] = Math.max(-1, Math.min(1, value));
    }
    overlap.set(buffer.subarray(input.length));
    blocks.push(output);
    if (!final) onSamples?.(output);
    written = limit;
    return frames / inputRate;
  }

  return {
    append,
    finish() {
      append(new Float32Array(radius), true);
      const pcm = new Float32Array(written);
      let offset = 0;
      for (const block of blocks) {
        pcm.set(block, offset);
        offset += block.length;
      }
      blocks.length = 0;
      return pcm;
    }
  };
}

async function makeNode(context) {
  if (context.audioWorklet && globalThis.AudioWorkletNode) {
    try {
      await context.audioWorklet.addModule(new URL('./capture-worklet.js', import.meta.url));
      return new AudioWorkletNode(context, 'tiny-capture', {
        channelCount: 1, channelCountMode: 'explicit', outputChannelCount: [1]
      });
    } catch {
      // Si le module manque au cache local, Safari peut encore enregistrer.
    }
  }
  return context.createScriptProcessor(2048, 1, 1);
}

export async function startCapture({ onLevel, onInterruption, onSamples }) {
  const Context = globalThis.AudioContext || globalThis.webkitAudioContext;
  if (!Context || !navigator.mediaDevices?.getUserMedia) {
    throw new Error('Ouvre l’application dans Safari avec une connexion HTTPS pour utiliser le micro.');
  }

  // Lancer la reprise sur le geste de l’utilisateur, avant la demande d’accès.
  const context = new Context();
  const resumed = context.resume().catch(() => {});
  let stream, track, node, source, recording, watchdog, resolveFlush, result;
  let stopped = false;
  let interrupted = false;
  let lastData = performance.now();

  function interrupt(message) {
    if (stopped || interrupted) return;
    interrupted = true;
    onInterruption(message);
  }

  function receive(input) {
    if (!recording || !input.length) return;
    lastData = performance.now();
    const seconds = recording.append(input);
    if (stopped) return;
    let power = 0;
    for (const sample of input) power += sample * sample;
    const level = Math.min(1, Math.sqrt(power / input.length) * 6);
    onLevel(level, seconds);
  }

  function releaseInput() {
    stopped = true;
    clearInterval(watchdog);
    context.onstatechange = null;
    if (track) track.onended = track.onmute = null;
    stream?.getTracks().forEach(t => t.stop());
    source?.disconnect();
  }

  function close() {
    recording = null;
    if (node?.port) {
      node.port.onmessage = node.onprocessorerror = null;
      node.port.close();
    } else if (node) {
      node.onaudioprocess = null;
    }
    node?.disconnect();
    if (context.state !== 'closed') context.close().catch(() => {});
  }

  async function finish() {
    releaseInput();
    try {
      if (node.port) {
        // Si iOS a suspendu le contexte, garder les blocs déjà reçus sans
        // attendre indéfiniment la réponse du processeur audio.
        await new Promise(resolve => {
          const timer = setTimeout(resolve, 200);
          resolveFlush = () => { clearTimeout(timer); resolve(); };
          node.port.postMessage('stop');
        });
      }
      return recording.finish();
    } finally {
      close();
    }
  }

  try {
    stream = await navigator.mediaDevices.getUserMedia({
      audio: { channelCount: { ideal: 1 } }, video: false
    });
    track = stream.getAudioTracks()[0];
    if (!track) throw new Error('Aucun micro détecté.');
    node = await makeNode(context);
    if (context.state !== 'running') {
      await Promise.race([resumed, new Promise(resolve => setTimeout(resolve, 1800))]);
    }
    if (context.state !== 'running' || track.readyState !== 'live') {
      throw new Error('Le micro est indisponible. Reviens dans Safari et réessaie.');
    }
    recording = recorder(context.sampleRate,onSamples);
    source = context.createMediaStreamSource(stream);
    if (node.port) {
      node.port.onmessage = ({ data }) => data === 'done' ? resolveFlush?.() : receive(data);
      node.onprocessorerror = () => interrupt('La capture audio a été interrompue.');
    } else {
      node.onaudioprocess = event => {
        event.outputBuffer.getChannelData(0).fill(0);
        receive(event.inputBuffer.getChannelData(0));
      };
    }
    source.connect(node);
    node.connect(context.destination);
    context.onstatechange = () => {
      if (context.state !== 'running') interrupt('L’enregistrement a été interrompu par iOS.');
    };
    track.onended = track.onmute = () => interrupt('Le micro n’est plus disponible.');
    lastData = performance.now();
    watchdog = setInterval(() => {
      if (track.muted || performance.now() - lastData > 3500) {
        interrupt('Le micro ne transmet plus de son.');
      }
    }, 1000);

    return {
      stop() {
        if (!stopped) result = finish();
        return result ?? Promise.resolve(new Float32Array());
      },
      cancel() {
        if (stopped) return;
        releaseInput();
        close();
      }
    };
  } catch (error) {
    releaseInput();
    close();
    if (error.name === 'NotAllowedError') {
      throw new DOMException('Autorise l’accès au micro dans les réglages de Safari.', error.name);
    }
    if (error.name === 'NotFoundError' || error.name === 'NotReadableError') {
      throw new DOMException('Aucun micro disponible. Vérifie l’entrée audio et réessaie.', error.name);
    }
    throw error;
  }
}
