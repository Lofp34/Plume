// Une seule instance, réutilisée par l’aperçu en direct et la passe finale.
let engine, cancelRequest, busy=false, pingID=0
// Garder l’accès au cache côté page, y compris si le worker est arrêté en pleine prise.
const modelStore=globalThis.caches?.open('plume-fr-c2e03f2').catch(()=>null)
async function storedOnDevice() {
  const storage=await modelStore
  if(!storage)return false
  const files=new Set((await storage.keys()).map(k=>new URL(k.url).pathname))
  const has=name=>files.has(new URL(name,import.meta.url).pathname)
  return ['tinyasr.wasm','silero_vad.onnx.gz','tinypar.tpar.gz'].every(has) &&
    (has('fr-de.tzf.gz')||Array.from({length:16},(_,i)=>'parts/fr-'+String(i).padStart(2,'0')+'.bin').every(has))
}
function dispose(worker) {
  worker.terminate()
  if(engine===worker) engine=undefined
}
function request(samples, progress, onStage=()=>{}) {
  if(busy) throw new Error('Une opération TinyASR est déjà en cours.')
  engine ??= new Worker(new URL('./worker.js',import.meta.url),{type:'module',name:'TinyASR'})
  const worker=engine
  busy=true
  return new Promise((resolve,reject)=>{
    let ended=false,timer
    function finish(error,data) {
      if(ended) return
      ended=true
      clearTimeout(timer)
      worker.onmessage=worker.onerror=worker.onmessageerror=null
      cancelRequest=undefined
      busy=false
      if(error) {dispose(worker);reject(error)}
      else resolve(data)
    }
    function arm() {
      clearTimeout(timer)
      // Le seuil porte sur l’absence de progrès, sans limiter une connexion lente mais active.
      timer=setTimeout(()=>finish(new Error('Le moteur ne répond plus. Reprends le chargement.')),samples?60000:30000)
    }
    cancelRequest=()=>finish(new DOMException('Préparation interrompue.','AbortError'))
    worker.onerror=worker.onmessageerror=()=>finish(new Error('Le moteur s’est arrêté. Touche le bouton pour le relancer.'))
    worker.onmessage=({data})=>{
      if ('preview' in data || data.liveError || data.pong) return
      if(data.error) return finish(new Error(data.error))
      arm()
      try {
        if(data.stage) onStage(data.stage)
        else if(data.progress!==undefined) progress(data.progress)
        else finish(null,data)
      } catch(error) {finish(error)}
    }
    arm()
    try {worker.postMessage({samples},samples?[samples.buffer]:[])}
    catch(error) {finish(error)}
  })
}
export async function prepare(progress=()=>{},onStage=()=>{}) {
  const {stored}=await request(undefined,progress,onStage)
  return stored && Promise.race([storedOnDevice().catch(()=>false),new Promise(resolve=>setTimeout(()=>resolve(false),1800))])
}
export function resetEngine() {
  if (cancelRequest) cancelRequest()
  else if(engine) dispose(engine)
}
// Un retour au premier plan ne réinitialise pas un moteur encore chaud.
export function isWarm() {
  if(!engine) return Promise.resolve(false)
  const worker=engine, ping=++pingID
  return new Promise(resolve=>{
    function end(ok) {
      worker.removeEventListener('message',onMessage)
      clearTimeout(timer)
      resolve(ok)
    }
    function onMessage({data}) {if(data.pong===ping)end(data.warm)}
    const timer=setTimeout(()=>end(false),3500)
    worker.addEventListener('message',onMessage)
    try {worker.postMessage({ping})} catch {end(false)}
  })
}

// Entrée mono, 16 kHz, Float32. Le transfert détache le tampon source s’il est entier.
export async function transcribe(samples, progress = () => {}) {
  if (!(samples instanceof Float32Array) || samples.length === 0) {
    throw new Error("Aucun échantillon audio à transcrire.");
  }
  if (!(samples.buffer instanceof ArrayBuffer) || samples.byteLength !== samples.buffer.byteLength) {
    samples = samples.slice();
  }
  return (await request(samples, progress)).text;
}

// Même worker et même modèle que la relecture. Le tampon original reste au micro.
let streamID = 0
export function livePreview(show, unavailable) {
  const id = ++streamID
  if (!engine || busy) { unavailable(); return null }
  const worker = engine
  let active = true
  function fail() {
    if (!active) return
    active = false
    worker.terminate()
    if (engine===worker) engine = undefined
    unavailable()
  }
  worker.onerror = worker.onmessageerror = fail
  worker.onmessage = ({data}) => {
    if (data.id !== id) return
    if (data.liveError) fail()
    else if (active && typeof data.preview === 'string') show(data.preview)
  }
  worker.postMessage({live:'begin',id})
  return {
    push(block) {
      if (active && block.length) worker.postMessage({live:'push',block,id})
    },
    close() {
      if (!active) return
      active = false
      worker.onmessage = worker.onerror = worker.onmessageerror = null
      worker.postMessage({live:'close'})
    }
  }
}
