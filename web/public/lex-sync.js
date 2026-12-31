import {keyFor,validRule} from './diction.js'

const encoder=new TextEncoder()
const decoder=new TextDecoder('utf-8',{fatal:true})
const storageKey='plume.lexique.sync.v1'
const max=1_500_000
const digest=s=>crypto.subtle.digest('SHA-256',encoder.encode(s))
const hex=b=>Array.from(new Uint8Array(b),n=>n.toString(16).padStart(2,'0')).join('')
export function normalizeCode(s) {return s.replace(/[\s-]/gu,'').toLowerCase()}
export async function keys(code) {
  if(!/^[0-9a-f]{32}$/.test(code))throw new Error('code')
  const key=await crypto.subtle.importKey('raw',await digest('plume-v1:encryption:'+code),'AES-GCM',false,['encrypt','decrypt'])
  return {key,proof:hex(await digest('plume-v1:access:'+code))}
}
export async function seal(key,entries) {
  const iv=crypto.getRandomValues(new Uint8Array(12))
  const data=encoder.encode(JSON.stringify({version:1,entries}))
  const encrypted=await crypto.subtle.encrypt({name:'AES-GCM',iv},key,data)
  const block=new Uint8Array(iv.byteLength+encrypted.byteLength)
  block.set(iv);block.set(new Uint8Array(encrypted),iv.byteLength)
  let str=''
  for(let i=0;i<block.length;i+=16384)str+=String.fromCharCode(...block.subarray(i,i+16384))
  const box=btoa(str)
  if(box.length>max)throw new Error('size')
  return box
}
const asRule=r=>({from:r.from,to:r.to,enabled:r.enabled!==false,agent:!!r.agent})
const record=r=>({...asRule(r),deleted:r.deleted,rev:r.rev,device:r.device})
function validRecord(r) {
  return validRule(r)&&['enabled','agent','deleted'].every(k=>typeof r[k]==='boolean')&&
    Number.isSafeInteger(r.rev)&&r.rev>=0&&r.rev<9007199254740990&&typeof r.device==='string'&&/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/.test(r.device)
}
export async function openBox(key,box) {
  if(box===null)return []
  try {
    if (typeof box!=='string'||!box||box.length>max)throw new Error()
    const data=Uint8Array.from(atob(box),c=>c.charCodeAt(0))
    const clear=await crypto.subtle.decrypt({name:'AES-GCM',iv:data.subarray(0,12)},key,data.subarray(12))
    const parsed=JSON.parse(decoder.decode(clear))
    if(parsed.version!==1||!Array.isArray(parsed.entries)||!parsed.entries.every(validRecord)||index(parsed.entries).size!==parsed.entries.length)throw new Error()
    return parsed.entries.map(record)
  } catch {throw new Error('damaged')}
}
const same=(a,b)=>Boolean(a&&b&&a.from===b.from&&a.to===b.to&&a.enabled===b.enabled&&a.agent===b.agent)
const index=rows=>new Map(rows.map(x=>[keyFor(x.from),x]))
const visible=rows=>rows.filter(x=>!x.deleted).map(asRule)
export function seed(rules,device) {
  return rules.map(asRule).map(r=>({...r,deleted:false,rev:1,device}))
}
// Les suppressions voyagent avec leur révision pour éviter une réapparition hors connexion.
export function reconcile(previous,rules,device) {
  const prior=index(previous), next=index(rules.map(asRule))
  const rows=[]
  for(const [id,r] of next){
    const old=prior.get(id)
    rows.push(old&&!old.deleted&&same(old,r) ? old : {...r,deleted:false,rev:(old?.rev??0)+1,device})
  }
  for(const [id,r] of prior)if(!next.has(id))rows.push(r.deleted?r:{...r,deleted:true,rev:r.rev+1,device})
  return rows
}
function wins(a,b) {
  if(a.rev!==b.rev)return a.rev>b.rev
  if(a.deleted!==b.deleted)return a.deleted
  return a.device>b.device
}
export function merge(local,remote,first=false) {
  const all=index(local)
  for(const r of remote) {
    const id=keyFor(r.from),l=all.get(id)
    if(!l || (first ? !(r.rev===0&&l.rev>0) : wins(r,l))) all.set(id,r)
  }
  return [...all.values()]
}
const fingerprint=rows=>JSON.stringify(rows.map(record).sort((a,b)=>keyFor(a.from)<keyFor(b.from)?-1:keyFor(a.from)>keyFor(b.from)?1:0))
async function call(auth,payload,scope) {
  const ctl=new AbortController(),timer=setTimeout(()=>ctl.abort(),16000)
  scope.controller=ctl
  try {
    const headers={Authorization:'Bearer '+auth.proof}
    if(payload)headers['Content-Type']='application/json'
    const res=await fetch('/api/lexicon',{method:payload?'PUT':'GET',headers,body:payload?JSON.stringify(payload):undefined,cache:'no-store',credentials:'omit',redirect:'error',signal:ctl.signal})
    if(!res.ok)throw new Error(res.status===401?'code':res.status===409?'conflict':'network')
    const data=await res.json()
    if(data.version!==1 || !(typeof data.etag==='string'||(!payload&&data.etag===null&&data.box===null)))throw new Error('network')
    if(!payload && (data.box===null)!==(data.etag===null))throw new Error('damaged')
    return data
  } finally {clearTimeout(timer);scope.controller=null}
}
export function setupSync({read,replace,warn}) {
  const $=id=>document.getElementById(id)
  const status=$('syncStatus'), input=$('syncCode')
  let current=null, busy=false, again=false, timer
  // Deux onglets peuvent écrire la même révision hors connexion.
  const device=crypto.randomUUID()
  function show(state,message) {
    $('syncNotice').textContent=''
    status.dataset.state=state
    status.textContent=message
    $('syncShort').textContent=({off:'Associer',busy:'En cours…',ok:'À jour',error:'À vérifier',offline:'Hors ligne',pending:'En attente'})[state]
    $('syncJoin').hidden=!!current
    $('syncPaired').hidden=!current
    $('syncConnect').disabled=busy
    $('syncNow').disabled=busy
    input.disabled=busy
  }
  function persist() {
    if(!current)return
    try {
      const value=JSON.stringify({version:1,code:current.code,entries:current.entries})
      if(localStorage.getItem(storageKey)!==value)localStorage.setItem(storageKey,value)
    }
    catch {warn();throw new Error('storage')}
  }
  function schedule(ms=180) {
    if(!current)return
    clearTimeout(timer)
    timer=setTimeout(()=>sync(),ms)
  }
  function changed() {
    if(!current)return
    current.entries=reconcile(current.entries,read(),device)
    try {persist()}catch {show('error','Stockage plein. Conserve une copie de tes règles.');return}
    show('pending','Modifications locales à synchroniser.')
    schedule()
  }
  function active(scope) {return current===scope && !scope.cancelled}
  async function sync(newCode) {
    const join=typeof newCode==='string'
    if(!join&&!current)return
    if(busy){again=true;return}
    if(navigator.onLine===false){show('offline','Hors connexion. Les corrections restent sur cet appareil.');return}
    busy=true
    const scope=join?{code:newCode}:current
    show('busy',join?'Vérification du code…':'Synchronisation…')
    try {
      scope.auth??=await keys(scope.code)
      for(let i=0;i<4;i++) {
        if(scope.cancelled)return
        const remote=await call(scope.auth,null,scope)
        const rows=await openBox(scope.auth.key,remote.box)
        if(scope.cancelled)return
        if(!scope.entries) {
          // La première association inclut les corrections déjà présentes sur cet appareil.
          const original=read().map(asRule)
          try {localStorage.setItem('plume.lexique.avant-association',JSON.stringify(original))}
          catch {throw new Error('storage')}
          const local=seed(original,device)
          scope.entries=merge(local,rows,true)
          current=scope
          input.value=''
        } else scope.entries=merge(scope.entries,rows)
        if(!active(scope))return
        const merged=scope.entries
        persist()
        if(!replace(visible(merged)))throw new Error('storage')
        if(fingerprint(merged)!==fingerprint(rows)) {
          const box=await seal(scope.auth.key,merged)
          if(!active(scope))return
          if(scope.entries!==merged)continue
          try {await call(scope.auth,{version:1,etag:remote.etag,box},scope)}
          catch(error) {if(error.message==='conflict')continue;throw error}
        }
        if(!active(scope))return
        if(scope.entries!==merged)continue
        const stamp=new Date().toLocaleTimeString('fr-FR',{hour:'2-digit',minute:'2-digit'})
        show('ok','Lexique synchronisé à '+stamp+'.')
        return
      }
      throw new Error('conflict')
    } catch(error) {
      if(scope.cancelled)return
      const message=({code:'Code non reconnu. Vérifie le code privé de Plume.',size:'Lexique trop volumineux. Les règles restent ici.',damaged:'Lecture impossible. Le lexique distant n’a pas été remplacé.',storage:'Stockage local insuffisant. Synchronisation en attente.',conflict:'Mises à jour simultanées. Nouvel essai à venir.'})[error.message]
      show(navigator.onLine?'error':'offline',message||(current?'Connexion interrompue. Nouvel essai dès le retour du réseau.':'Impossible de joindre Plume. Vérifie la connexion et réessaie.'))
    } finally {
      busy=false
      $('syncConnect').disabled=$('syncNow').disabled=input.disabled=false
      if(again){again=false;schedule(50)}
    }
  }
  $('syncJoin').onsubmit=event=>{event.preventDefault();sync(normalizeCode(input.value))}
  $('syncNow').onclick=()=>sync()
  $('syncCopy').onclick=async()=>{
    if(!current)return
    try {await navigator.clipboard.writeText(current.code);$('syncNotice').textContent='Code privé copié. Colle-le sur ton autre appareil.'}
    catch {$('syncNotice').textContent='Copie indisponible. Utilise ton code d’association.'}
  }
  function disconnect() {
    if(current){current.cancelled=true;current.controller?.abort()}
    current=null
    clearTimeout(timer)
    input.value=''
    show('off','Les corrections de cet appareil sont conservées.')
  }
  $('syncDisconnect').onclick=()=>{
    if(!confirm('Dissocier cet appareil ? Ses règles restent ici. Les autres appareils continuent à se synchroniser.'))return
    try{localStorage.removeItem(storageKey)}catch{warn();return}
    disconnect()
  }
  const onResume=()=>{if(!document.hidden)schedule(100)}
  window.addEventListener('online',onResume)
  window.addEventListener('pageshow',onResume)
  document.addEventListener('visibilitychange',onResume)
  window.addEventListener('offline',()=>{if(current)show('offline','Hors connexion. Reprise automatique au retour du réseau.')})
  window.addEventListener('storage',e=>{
    if(e.key===null){disconnect();return}
    if(e.key!==storageKey)return
    if(!e.newValue){disconnect();return}
    try {
      const other=JSON.parse(e.newValue)
      if(other.version!==1||!/^[a-f0-9]{32}$/.test(other.code)||!other.entries.every(validRecord))return
      if(!current) current={code:other.code,entries:other.entries}
      else {
        if(fingerprint(current.entries)===fingerprint(other.entries))return
        current.entries=merge(other.entries,current.entries)
      }
      replace(visible(current.entries))
      show('pending','Vérification des corrections…')
      schedule()
    } catch {}
  })
  show('off','Seul le lexique chiffré est synchronisé. L’audio et les brouillons restent ici.')
  try {
    const saved=JSON.parse(localStorage.getItem(storageKey))
    if(saved?.version===1&&saved.entries.every(validRecord)&&/^[a-f0-9]{32}$/.test(saved.code)) {
      current={code:saved.code,entries:saved.entries}
      replace(visible(current.entries))
      show('pending','Lexique de cet appareil disponible.')
      schedule()
    }
  } catch {warn()}
  setInterval(()=>{if(current&&!document.hidden&&navigator.onLine&&!busy)sync()},45000)
  return {changed,refresh:()=>schedule(0)}
}
