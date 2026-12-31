import {resource,isStored} from './storage.js'
// ABI 10 du module portable TinyASR. Une seule instance, aucun thread WASM partagé.
const decoder = new TextDecoder();
const sampleRate = 16_000;
const chunkFrames = 5 * sampleRate;
const errorBytes = 512;
let api, model;
let lastProgress;

function report(fraction) {
  const value = Math.min(1, Math.max(0, fraction));
  if (value === 1 || value - lastProgress >= 0.005) {
    lastProgress = value;
    postMessage({ progress: value });
  }
}

// Selon le serveur et le cache, le navigateur peut avoir déjà appliqué Content-Encoding.
// Examiner la signature gzip, puis faire circuler les octets sans dupliquer tout le modèle.
async function decodedStream(body) {
  const reader = body.getReader();
  const head = [];
  let size = 0;
  while (size < 2) {
    const { value, done } = await reader.read();
    if (done) throw new Error("Le modèle téléchargé est incomplet.");
    if (!value.length) continue;
    head.push(value);
    size += value.length;
  }
  const gzip = head[0][0] === 0x1f && (head[0][1] ?? head[1]?.[0]) === 0x8b;
  const stream = new ReadableStream({
    start(controller) { for (const part of head) controller.enqueue(part); },
    async pull(controller) {
      const { value, done } = await reader.read();
      if (done) controller.close();
      else controller.enqueue(value);
    },
    cancel(reason) { return reader.cancel(reason); }
  });
  if (!gzip) return stream;
  if (typeof DecompressionStream !== "function") {
    throw new Error("Cette version du navigateur ne peut pas décompresser le modèle. Mets Safari à jour.");
  }
  return stream.pipeThrough(new DecompressionStream("gzip"));
}

function alloc(bytes) {
  const pointer = api.tinyasr_alloc(bytes);
  if (!pointer) throw new Error("Mémoire insuffisante pour TinyASR.");
  return pointer;
}

async function readModel(name, bytes, begin, end) {
  const stream = await decodedStream((await resource(name)).body);
  const reader = stream.getReader();
  const pointer = alloc(bytes);
  const destination = new Uint8Array(api.memory.buffer, pointer, bytes);
  let offset = 0;
  while (true) {
    const { value, done } = await reader.read();
    if (done) break;
    if (offset + value.length > bytes) throw new Error("Version de modèle incorrecte — " + name);
    destination.set(value, offset);
    offset += value.length;
    report(begin + (end - begin) * offset / bytes);
  }
  if (offset !== bytes) throw new Error("Modèle incomplet — " + name);
  return [pointer, bytes];
}

async function load(scale) {
  if (model) return;
  const binary = await (await resource("tinyasr.wasm")).arrayBuffer();
  const { instance } = await WebAssembly.instantiate(binary, { env: { now: () => performance.now() / 1000 } });
  api = instance.exports;
  if (api.tinyasr_version() !== 10) throw new Error("Cette version de TinyASR est incompatible.");
  report(0.03 * scale);
  // Les tailles décompressées correspondent aux fichiers vérifiés par tools/engine-assets.mjs.
  const asr = await readModel("fr-de.tzf.gz", 37_013_290, 0.03 * scale, 0.78 * scale);
  const vad = await readModel("silero_vad.onnx.gz", 2_204_103, 0.78 * scale, 0.84 * scale);
  const error = alloc(errorBytes);
  postMessage({stage:{phase:'initialize'}})
  model = api.tinyasr_load(...asr, ...vad, error, errorBytes);
  api.tinyasr_dealloc(...asr);
  api.tinyasr_dealloc(...vad);
  if (!model) throw new Error("Impossible de charger le modèle français. Recharge les fichiers TinyASR.");
  report(0.94 * scale);
  const para = await readModel("tinypar.tpar.gz", 809_036, 0.94 * scale, 0.99 * scale);
  const ready = api.tinyasr_set_para(model, ...para, error, errorBytes);
  api.tinyasr_dealloc(...para);
  api.tinyasr_dealloc(error, errorBytes);
  if (!ready) throw new Error("Impossible de charger le modèle de mise en paragraphes.");
}

function recognize(samples, start) {
  const lang = alloc(3);
  new Uint8Array(api.memory.buffer, lang, 3).set([102, 114, 0]); // fr + NUL
  const error = alloc(errorBytes);
  const file = api.tinyasr_file_new(model, lang, 0, error, errorBytes);
  api.tinyasr_dealloc(lang, 3);
  api.tinyasr_dealloc(error, errorBytes);
  if (!file) throw new Error("Impossible de démarrer la transcription en français.");
  const buffer = alloc(chunkFrames * 4);
  let text = "";
  function drain() {
    for (let ptr; (ptr = api.tinyasr_file_next(file));) {
      const bytes = new Uint8Array(api.memory.buffer);
      const end = bytes.indexOf(0, ptr);
      if (end < 0) throw new Error("Résultat TinyASR incomplet.");
      const words = JSON.parse(decoder.decode(bytes.subarray(ptr, end)));
      for (const word of words) {
        if (text && !word.join && !text.endsWith("\n")) text += " ";
        text += word.text;
      }
    }
    const ratio = api.tinyasr_file_position(file) * sampleRate / samples.length;
    report(start + (1 - start) * Math.min(0.99, ratio));
  }
  try {
    for (let at = 0; at < samples.length; at += chunkFrames) {
      const chunk = samples.subarray(at, at + chunkFrames);
      // Toute opération WASM peut agrandir la mémoire et détacher les vues précédentes.
      new Float32Array(api.memory.buffer, buffer, chunk.length).set(chunk);
      api.tinyasr_file_push(file, buffer, chunk.length);
      drain();
    }
    api.tinyasr_file_finish(file);
    drain();
    return text.trim();
  } finally {
    api.tinyasr_dealloc(buffer, chunkFrames * 4);
    api.tinyasr_file_free(file);
  }
}

let session = 0, committed = '', partial = ''
function appendWords(text, words = []) {
  for (const word of words) {
    if (text && !word.join && !text.endsWith('\n')) text += ' '
    text += word.text
  }
  return text
}
function processLive(action, block, id) {
  if (action !== 'push') {
    if (session) api.tinyasr_session_free(session)
    session = 0
    committed = partial = ''
    if (action === 'close') return
    const lang = alloc(3), err = alloc(errorBytes)
    new Uint8Array(api.memory.buffer, lang, 3).set([102,114,0])
    session = api.tinyasr_session_new(model,lang,api.tinyasr_clock(),0,0,err,errorBytes)
    api.tinyasr_dealloc(lang,3)
    api.tinyasr_dealloc(err,errorBytes)
    if (!session) throw new Error('Session indisponible')
    return
  }
  if (!session) return
  const buffer = alloc(block.byteLength)
  try {
    new Float32Array(api.memory.buffer,buffer,block.length).set(block)
    const ptr = api.tinyasr_session_push(session,buffer,block.length)
    const bytes = new Uint8Array(api.memory.buffer)
    const end = bytes.indexOf(0,ptr)
    if (!ptr || end < 0) throw new Error('Flux incomplet')
    const events = JSON.parse(decoder.decode(bytes.subarray(ptr,end)))
    if (!events.length) return
    for (const event of events) {
      if (event.type === 'commit' || event.type === 'replace') {
        committed = appendWords(event.type === 'replace' ? '' : committed,event.words)
        partial = ''
      } else if (event.type === 'partial') {
        partial = appendWords(appendWords(committed,event.open),event.tail)
      }
    }
    postMessage({id,preview:(partial || committed).trim()})
  } finally { api.tinyasr_dealloc(buffer,block.byteLength) }
}

self.onmessage = async ({ data: { samples, live, block, id, ping } }) => {
  if (ping) {postMessage({pong:ping, warm:Boolean(model)});return}
  if (live) {
    try { processLive(live,block,id) } catch { postMessage({id,liveError:true}) }
    return
  }

  lastProgress = -1;
  report(0);
  try {
    const start = model ? 0 : samples ? 0.35 : 1;
    await load(start);
    const text = samples ? recognize(samples, start) : undefined;
    report(1);
    postMessage({ text, stored:isStored() });
  } catch (error) {
    const reason = error instanceof Error && error.constructor === Error
      ? error.message
      : "Impossible d’exécuter TinyASR. Vérifie le chargement du modèle et la mémoire disponible.";
    postMessage({ error: reason });
  }
};
