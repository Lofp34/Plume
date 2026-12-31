import {assets,parts} from './assets.js'

const bucket = 'plume-fr-c2e03f2'
const main = 'fr-de.tzf.gz'
const total = ['tinyasr.wasm',main,'silero_vad.onnx.gz','tinypar.tpar.gz'].reduce((t,k)=>t+assets[k][0][0],0)
let cache, saved = true, completed = 0, transferred = false
export const isStored = () => saved && completed === total
function deadline(job, delay, expired) {
  let timer
  return Promise.race([job, new Promise((_,reject)=>{
    timer=setTimeout(()=>{ expired?.(); reject(new Error('Délai dépassé.')) }, delay)
  })]).finally(()=>clearTimeout(timer))
}
function url(name) {return new URL(name,import.meta.url).href}
function signal(phase,offset=0) {
  postMessage({stage:{phase, bytes:Math.min(total,completed+offset),total,transferred}})
}
async function verified(buf, name) {
  const expected=assets[name].find(([len])=>len===buf.byteLength)
  if (!expected) return false
  const hash=await crypto.subtle.digest('SHA-256',buf)
  const hex=Array.from(new Uint8Array(hash),n=>n.toString(16).padStart(2,'0')).join('')
  return hex===expected[1]
}
async function existing(name) {
  if (cache===undefined) {
    try {cache=await deadline(caches.open(bucket),3500)}
    catch {cache=null;saved=false}
  }
  if (!cache) return null
  let response
  try {
    response=await deadline(cache.match(url(name)),4000)
    if(!response) return null
    const buf=await deadline(response.arrayBuffer(),name===main ? 9000 : 4500)
    if(await verified(buf,name)) return new Uint8Array(buf)
    // Seule la ressource dont le contenu est effectivement corrompu est écartée.
    await deadline(cache.delete(url(name)),1500)
  } catch {
    // Une lecture suspendue ne doit jamais provoquer la suppression d’une copie valide.
  }
  return null
}
async function network(name) {
  const aborter=new AbortController()
  let timer
  const tick=()=>{
    clearTimeout(timer)
    timer=setTimeout(()=>aborter.abort(),12000)
  }
  tick()
  const capacity=assets[name].reduce((n,[v])=>Math.max(v,n),0)
  try {
    signal('download')
    const response=await fetch(url(name),{mode:'same-origin',redirect:'error',cache:'no-store',signal:aborter.signal})
    if (!response.ok || !response.body) throw new Error('Fichier indisponible.')
    const reader=response.body.getReader()
    const block=new Uint8Array(capacity)
    let offset=0,last=0
    while(true) {
      const {value,done}=await reader.read()
      if(done)break
      if(!value?.length)continue
      tick()
      if(offset+value.length>capacity) {aborter.abort();throw new Error('Fichier inattendu.')}
      block.set(value,offset)
      offset+=value.length
      if(offset-last>=65536) {
        signal('download',Math.min(offset,assets[name][0][0]))
        last=offset
      }
    }
    const result=block.subarray(0,offset)
    if(!await verified(result,name))throw new Error('Fichier incomplet.')
    return result
  } finally {clearTimeout(timer)}
}
async function get(name, local) {
  let bytes=local===undefined ? await existing(name) : local
  if (!bytes) {
    transferred=true
    for (let attempt=0;attempt<2;attempt++) {
      try {
        bytes=await network(name)
        break
      } catch {
        if (attempt || self.navigator.onLine===false) throw new Error('Téléchargement interrompu. Les parties déjà reçues sont conservées si le stockage est disponible.')
        signal('retry')
      }
    }
    if (cache) {
      try {
        // Une seule petite écriture à la fois, sans dupliquer de flux réseau.
        await deadline(cache.put(url(name),new Response(bytes)),4500)
      } catch { saved=false }
    }
  }
  completed+=assets[name][0][0]
  signal(transferred?'download':'local')
  return bytes
}

// Accepter une copie complète v3 vérifiée sans la recopier ni la retélécharger.
// À défaut, alimenter le décompresseur morceau par morceau, en mémoire bornée.
export async function resource(name) {
  if (name==='tinyasr.wasm') signal('checking')
  const complete=await existing(name)
  if (complete || name!==main) return new Response(await get(name,complete))
  let index=0
  return new Response(new ReadableStream({
    async pull(controller) {
      if(index===parts.length) {controller.close();return}
      controller.enqueue(await get(parts[index++]))
    }
  }))
}
