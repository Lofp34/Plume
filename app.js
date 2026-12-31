import {Take} from './diction.js'
import {setupLexicon} from './lexicon.js'
import {prepare,transcribe,livePreview,resetEngine,isWarm} from './engine/client.js'
import {startCapture} from './microphone.js'
import {formatText,spokenCommands} from './format.js'

const el = id => document.getElementById(id)
const app = el('plume'), editor = el('editor'), mic = el('recordBtn')
const labels = {reply:'Réponse', comment:'Commentaire', post:'Post'}
const hints = {reply:'Écris ou dicte ta réponse…',comment:'Écris ou dicte ton commentaire…',post:'Écris ou dicte ton post…'}
const modes = [...document.querySelectorAll('[data-mode]')]
const draftKey = 'plume.draft.'
const stateKey = 'plume.current'
let draft, pending = false, auto = true, status = 'loading', capture = null, interrupted = '', offline = false
let noticeTimer, copyTimer, keyboardTimer, storageError = false, unloadID = 0
const remembered = new Map()
const reduced = matchMedia('(prefers-reduced-motion: reduce)')

function notice(message, delay=3000) {
  clearTimeout(noticeTimer)
  el('notice').textContent = message
  el('notice').hidden = false
  noticeTimer = setTimeout(()=> {el('notice').hidden = true},delay)
}
function warnStorage() {
  if (storageError) return
  storageError = true
  notice('Stockage local indisponible. Copie ton texte avant de fermer Plume.',6500)
}
function blank(mode='reply') {
  return {id:crypto.randomUUID(),mode,raw:'',base:'',text:'',stamp:Date.now(),hasVoice:false}
}
function valid(value) {
  return value && Object.hasOwn(labels,value.mode) && ['id','raw','base','text'].every(k => typeof value[k] === 'string') && Number.isFinite(value.stamp)
}
function restore() {
  let prefs
  try {
    prefs = JSON.parse(localStorage.getItem(stateKey))
    for (let i=0;i<localStorage.length;i++) {
      const key = localStorage.key(i)
      if (!key?.startsWith(draftKey)) continue
      try {
        const d = JSON.parse(localStorage.getItem(key))
        if (valid(d) && key === draftKey+d.id) remembered.set(d.id,d)
      } catch {}
    }
  } catch { warnStorage() }
  auto = prefs?.auto !== false
  draft = remembered.get(prefs?.id) || blank(Object.hasOwn(labels,prefs?.mode) ? prefs.mode : 'reply')
  if (draft.text && draft.auto !== auto) apply()
  display()
}
function save(change=true) {
  draft.auto=auto
  if (change) draft.stamp = Date.now()
  const keep = !!(draft.text.trim() || draft.raw.trim())
  if (keep) remembered.set(draft.id,draft)
  try {
    if (keep && change) localStorage.setItem(draftKey+draft.id,JSON.stringify(draft))
    localStorage.setItem(stateKey,JSON.stringify({id:draft.id,mode:draft.mode,auto}))
  } catch { warnStorage() }
}
function locked() { return ['asking','recording','working'].includes(status) }
function controls() {
  const block = locked()
  editor.readOnly = block
  for (const button of [...modes,el('autoBtn'),el('newBtn'),el('infoBtn'),el('lexBtn'),el('historyBtn')]) button.disabled = block
  el('copyBtn').disabled = block || !draft.text.trim()
  el('rawBtn').disabled = block || !(draft.raw.trim() || draft.text.trim())
  if(status==='ready') el('recordLabel').textContent=draft.text.trim()?'Continuer à dicter':'Dicter'
  mic.disabled = !['ready','recording','failed','loading'].includes(status)
  const n = [...draft.text].length
  el('counter').textContent = n.toLocaleString('fr-FR') + (n>1?' caractères':' caractère')
}
function display() {
  for (const b of modes) b.setAttribute('aria-pressed',String(b.dataset.mode === draft.mode))
  el('autoBtn').setAttribute('aria-checked', String(auto))
  editor.placeholder = hints[draft.mode]
  if (editor.value !== draft.text) editor.value=draft.text
  controls()
  resetCopy()
}
function apply() {
  if (pending && !draft.raw) draft.raw=draft.base
  pending=false
  draft.text = auto ? formatText(draft.base,draft.mode) : draft.base
}
function finalize() {
  if (!pending) return
  const y=editor.scrollTop
  apply(); display(); save()
  editor.scrollTop=y
}
function addSpeech(text, raw=text) {
  finalize()
  // L’original contient toujours les mots reconnus, même en cas de commande vocale.
  draft.raw = [draft.raw || draft.base,raw].filter(Boolean).join('\n\n')
  draft.hasVoice=true
  const addition = auto ? (spokenCommands(text) || text) : text
  draft.base=[draft.base.trimEnd(),addition].filter(Boolean).join('\n\n')
  apply();display();save()
  editor.scrollTop=editor.scrollHeight
}
function newText() {
  finalize()
  if (storageError && draft.text.trim() && !confirm('Le brouillon n’a pas pu être sauvegardé. Continuer ?')) return
  draft=blank(draft.mode);display();save(false)
  editor.scrollTop=0
}
el('newBtn').onclick=newText
for (const b of modes) b.onclick=()=>{
  if (draft.mode===b.dataset.mode) return
  draft.mode=b.dataset.mode
  apply();display();save()
}
el('autoBtn').onclick=()=>{
  auto=!auto
  apply();display();save()
}

function updateKeyboard() {
  const vv = window.visualViewport
  const keyboard = vv && vv.height < window.innerHeight * .80
  const typing = document.activeElement===editor && (matchMedia('(pointer:coarse)').matches || keyboard)
  app.classList.toggle('typing',Boolean(typing))
  if (vv && vv.scale===1) app.style.setProperty('--height',Math.round(vv.height)+'px')
  if (typing && vv?.scale === 1 && window.scrollY > 0) window.scrollTo(0,0)
}
window.visualViewport?.addEventListener('resize',updateKeyboard)
window.addEventListener('resize',updateKeyboard)
editor.addEventListener('focus',()=>{ clearTimeout(keyboardTimer); updateKeyboard() })
editor.addEventListener('blur',()=>{
  finalize()
  keyboardTimer=setTimeout(updateKeyboard,180)
})
el('hideKeys').onclick=()=>{editor.blur();updateKeyboard()}
editor.addEventListener('input',event=>{
  draft.text=draft.base=editor.value
  pending=true
  resetCopy();controls();save()
  if (event.inputType==='insertFromPaste' && auto) {
    const caret = editor.selectionStart
    const end = caret===editor.value.length
    finalize()
    const pos = end ? editor.value.length : Math.min(caret,editor.value.length)
    editor.setSelectionRange(pos,pos)
  }
})
// Éviter qu’un changement de taille du clavier fasse disparaître le bouton touché.
for (const b of [...modes,el('autoBtn'),el('copyBtn'),el('rawBtn'),el('hideKeys')]) {
  b.addEventListener('mousedown',e=>{ if(document.activeElement===editor) e.preventDefault() })
}
function resetCopy() {
  clearTimeout(copyTimer)
  el('copyBtn').classList.remove('copied')
  el('copyBtn').querySelector('span').textContent='Copier le texte'
  el('copyBtn').querySelector('use').setAttribute('href','#copy')
}
async function copyContent(box,button,plain=false) {
  const value=box.value
  if (!value.trim()) return
  try {
    // L’écriture commence directement dans le geste, comme l’exige Safari.
    await navigator.clipboard.writeText(value)
  } catch {
    box.focus()
    box.select()
    box.setSelectionRange(0,value.length)
    let ok=false
    try { ok=document.execCommand('copy') } catch {}
    if (!ok) {
      if (plain) button.textContent='Texte sélectionné · Copier manuellement'
      else notice('Texte sélectionné. Choisis « Copier » dans le menu de sélection.',4500)
      return
    }
  }
  if (plain) {
    button.textContent='Original copié'
    setTimeout(()=>{button.textContent='Copier l’original'},1800)
  } else {
    resetCopy()
    button.classList.add('copied')
    button.querySelector('span').textContent='Copié'
    button.querySelector('use').setAttribute('href','#check')
    copyTimer=setTimeout(resetCopy,2000)
  }
}
el('copyBtn').onclick = ()=>{finalize();copyContent(editor,el('copyBtn'))}
el('copyRaw').onclick = ()=>copyContent(el('rawText'),el('copyRaw'),true)
el('rawBtn').onclick = ()=>{
  finalize()
  el('rawText').value=draft.raw
  el('copyRaw').textContent='Copier l’original'
  el('rawDialog').showModal()
}
el('infoBtn').onclick=()=>el('helpDialog').showModal()
for (const dlg of document.querySelectorAll('dialog')) {
  dlg.querySelector('.close').onclick=()=>dlg.close()
  dlg.addEventListener('click',event=>{
    if(event.target!==dlg) return
    const r=dlg.getBoundingClientRect()
    if(event.clientX<r.left || event.clientX>r.right || event.clientY<r.top || event.clientY>r.bottom) dlg.close()
  })
}
function listHistory() {
  const list=el('historyList')
  list.replaceChildren()
  if (!remembered.size) {
    const empty=document.createElement('p')
    empty.textContent='Tes textes apparaîtront ici dès que tu commenceras à écrire ou à dicter.'
    list.append(empty)
  }
  for(const item of [...remembered.values()].sort((a,b)=>b.stamp-a.stamp)) {
    const row=document.createElement('div')
    row.className='entry'
    const open=document.createElement('button')
    open.className='open'
    const preview=document.createElement('span')
    preview.textContent=(item.text || item.raw).slice(0,110)
    const details=document.createElement('small')
    details.textContent=labels[item.mode]+' · '+new Date(item.stamp).toLocaleString('fr-FR',{dateStyle:'short',timeStyle:'short'})
    open.append(preview,details)
    open.onclick=()=>{
      draft=item
      if (draft.auto!==auto) {apply();save()}
      el('historyDialog').close();display();save(false);editor.scrollTop=0
    }
    const del=document.createElement('button')
    del.className='remove'
    del.setAttribute('aria-label','Supprimer le brouillon '+preview.textContent.slice(0,25))
    del.innerHTML='<svg><use href="#trash"/></svg>'
    del.onclick=()=>{
      if (!confirm('Supprimer ce brouillon et son original de cet appareil ?')) return
      try {localStorage.removeItem(draftKey+item.id)} catch {warnStorage();return}
      remembered.delete(item.id)
      if(draft.id===item.id) {draft=blank(draft.mode);display();save(false)}
      listHistory()
    }
    row.append(open,del);list.append(row)
  }
}
el('historyBtn').onclick=()=>{finalize();listHistory();el('historyDialog').showModal()}

const bars=[]
const rest=[4,5,8,6,12,17,9,16,24,13,16,31,42,21,11,23,17,40,55,33,23,36,21,13,8]
for (const [side,id] of ['waveL','waveR'].entries()) {
  const wave=el(id)
  for(let i=0;i<rest.length;i++) {
    const bar=document.createElementNS('http://www.w3.org/2000/svg','rect')
    const j=side?rest.length-1-i:i
    bar.setAttribute('x',String(i*6+1));bar.setAttribute('width','3.5');bar.setAttribute('rx','1.75')
    const size = rest[j] * (side ? .82+.21*Math.sin(i+3) : 1)
    wave.append(bar);bars.push({bar,size,j})
  }
}
let levels=new Array(25).fill(0)
function draw(active=false) {
  for (const {bar,size,j} of bars) {
    const h=active ? 4+60*levels[j] : size
    bar.setAttribute('height',String(h))
    bar.setAttribute('y',String((70-h)/2))
    bar.setAttribute('opacity',String(.18+.68*j/24))
  }
}
function state(next,title,detail) {
  status=next
  app.dataset.status=status
  const icon={recording:'stop',loading:'pause',failed:'resume'}[status]||'mic'
  const label={recording:'Arrêter la dictée',loading:'Suspendre le chargement',failed:'Reprendre le chargement'}[status]||'Dicter'
  mic.querySelector('use').setAttribute('href','#'+icon)
  mic.setAttribute('aria-label',label)
  el('recordLabel').textContent=title
  el('detail').textContent=detail
  controls()
}
function ready() {
  draw()
  state('ready',draft.text.trim()?'Continuer à dicter':'Dicter',offline?'TinyASR · Prêt hors ligne':'TinyASR · Prêt pour cette session')
}
let run=0, lastSignal=0, paused=false, lostNetwork=false
let registration=null, localModel=false
const wait=ms=>new Promise(resolve=>setTimeout(resolve,ms))
async function requestPersistence() {
  const hint=el('persistState')
  try {
    const store=navigator.storage
    if(!store?.persisted) throw new Error()
    let persistent=await store.persisted()
    if(!persistent && store.persist) persistent=await store.persist()
    hint.textContent=persistent?'Stockage persistant accordé sur cet appareil.':'Le stockage local est géré par le navigateur. iOS peut libérer ces fichiers si nécessaire.'
  } catch {hint.textContent='Ce navigateur ne confirme pas la conservation permanente des fichiers.'}
}
async function checkOffline(id) {
  if(id!==run || !localModel)return
  try {
    const shell=await caches.open('plume-app:'+new URL('./',import.meta.url).pathname+':v1')
    const keys=await shell.keys()
    if(id!==run || !navigator.serviceWorker?.controller || keys.length<19)return
    offline=true
    el('cacheState').textContent='Modèle enregistré sur cet appareil. Plume est prête hors ligne.'
    if(status==='ready')el('detail').textContent='TinyASR · Prêt hors ligne'
  } catch {}
}
async function registerShell() {
  if (!('serviceWorker' in navigator))return
  try {
    registration=await navigator.serviceWorker.register('./sw.js',{updateViaCache:'none'})
    await navigator.serviceWorker.ready
    await checkOffline(run)
  } catch {}
}
function pauseLoading() {
  if(status!=='loading')return
  run++
  resetEngine()
  paused=true
  el('cacheState').textContent='Chargement suspendu. Touche la flèche pour reprendre.'
  state('failed','Reprendre le chargement','Chargement en pause')
}
function setup(restart=false) {
  if(locked())return
  const id=++run
  paused=false
  lostNetwork=false
  localModel=false
  offline=false
  lastSignal=Date.now()
  if(restart)resetEngine()
  el('cacheState').textContent='Vérification des fichiers sur cet appareil…'
  state('loading','Ouverture du modèle…','Vérification des fichiers locaux')
  let phase='',highest=0
  function reportStage(s) {
    if(id!==run)return
    lastSignal=Date.now()
    phase=s.phase
    if(phase==='retry') {
      el('recordLabel').textContent='Nouvel essai…'
      el('detail').textContent='La connexion a été interrompue.'
    } else if(phase==='download') {
      highest=Math.max(highest,s.bytes)
      el('recordLabel').textContent='Téléchargement · '+Math.floor(100*highest/s.total)+' %'
      el('detail').textContent=(highest/1000000).toFixed(1).replace('.',',')+' Mo sur '+Math.ceil(s.total/1000000)+' Mo · Toucher pour suspendre'
    } else if(phase==='initialize') {
      el('recordLabel').textContent='Initialisation du moteur…'
      el('detail').textContent='Traitement local'
    } else {
      el('recordLabel').textContent='Ouverture du modèle…'
      el('detail').textContent='Lecture sur cet appareil'
    }
    el('cacheState').textContent=el('recordLabel').textContent+' · '+el('detail').textContent
  }
  prepare(()=>{if(id===run)lastSignal=Date.now()},reportStage).then(async stored=>{
    if(id!==run)return
    localModel=stored
    el('cacheState').textContent=stored?'Modèle enregistré. Vérification du mode hors ligne…':'Stockage local indisponible. Le modèle est utilisable pour cette session.'
    if(stored)await Promise.race([checkOffline(id),wait(600)])
    if(id!==run)return
    if(stored&&!offline)el('cacheState').textContent='Modèle enregistré. La disponibilité hors ligne de l’interface n’est pas confirmée.'
    ready()
  }).catch(error=>{
    if(id!==run)return
    lostNetwork=!navigator.onLine || ['retry','download'].includes(phase)
    el('cacheState').textContent=error.message
    state('failed','Reprendre le chargement',lostNetwork?'Vérifie ta connexion puis touche la flèche.':'Touche la flèche pour relancer le moteur.')
  })
}
async function resumeIfNeeded() {
  if(document.hidden)return
  if(status==='loading'&&Date.now()-lastSignal>12500)setup(true)
  else if(status==='failed'&&!paused&&lostNetwork&&navigator.onLine)setup(true)
  else if(status==='ready') {
    const id=run
    const warm=await isWarm()
    if(!warm&&status==='ready'&&id===run&&!document.hidden)setup(true)
  }
}
el('restartEngine').onclick=()=>{
  el('helpDialog').close()
  setup(true)
}
navigator.serviceWorker?.addEventListener('controllerchange',()=>checkOffline(run))
window.addEventListener('online',()=>{ if(status==='failed'&&!paused)setup(true) })
window.addEventListener('pageshow',e=>{if(e.persisted)resumeIfNeeded()})
let preview = null, take = null
const rulesForTake = setupLexicon(warnStorage)
const erase = el('eraseBtn')
function renderLive() {
  if (!take) return
  editor.value=[draft.text.trimEnd(),take.text].filter(Boolean).join('\n\n')
  editor.scrollTop=editor.scrollHeight
  el('counter').textContent='En direct'
  erase.setAttribute('aria-disabled',String(!take.text))
}
function newStream() {
  const active=take, epoch=take.generation
  preview?.close()
  preview=livePreview(text=>{
    if(status!=='recording' || active!==take || epoch!==take.generation) return
    take.update(text,epoch)
    renderLive()
  },()=>notice('Aperçu indisponible. Le texte sera transcrit à l’arrêt.',4400))
}
let previousTapText=''
function removeLast(sentence=false) {
  if (sentence && take && previousTapText) {
    take.prefix=previousTapText
    take.tail=''
  }
  if (status!=='recording' || !take?.erase(sentence)) return
  renderLive()
  newStream()
}
let holdTimer, repeatTimer, held=false, lastPress=-Infinity, pointer=null
function releaseHold() {
  clearTimeout(holdTimer)
  clearInterval(repeatTimer)
  pointer=null
}
erase.oncontextmenu=e=>e.preventDefault()
erase.onpointerdown=e=>{
  if (!e.isPrimary || e.button!==0 || status!=='recording') return
  pointer=e.pointerId
  erase.setPointerCapture(pointer)
  held=false
  holdTimer=setTimeout(()=>{
    held=true
    lastPress=-Infinity
    removeLast()
    repeatTimer=setInterval(()=>removeLast(),245)
  },460)
}
erase.onpointerup=e=>{
  if (pointer!==e.pointerId) return
  releaseHold()
  if (held) return
  const now=performance.now()
  const double=now-lastPress<320
  if (!double) previousTapText=take?.text||''
  lastPress=double?-Infinity:now
  removeLast(double)
}
erase.onlostpointercapture=erase.onpointercancel=releaseHold
erase.onclick=e=>{if(e.detail===0 && !e.pointerType) removeLast()}
async function start() {
  finalize()
  interrupted=''
  levels.fill(0)
  const id=++unloadID
  state('asking','Accès au micro…','Autorise le micro si Safari le demande.')
  try {
    const recording=await startCapture({
      onSamples(block) { if(take) {take.frames+=block.length;preview?.push(block)} },
      onLevel(level,seconds) {
        if(status!=='recording') return
        if(!reduced.matches) {levels.shift();levels.push(Math.min(1,Math.sqrt(Math.max(0,level))*1.45));draw(true)}
        const sec=Math.floor(seconds)
        el('detail').textContent=String(Math.floor(sec/60)).padStart(2,'0')+':'+String(sec%60).padStart(2,'0')+' / 05:00'
        if(seconds>=300) stop('Prise terminée. Tu peux reprendre la dictée pour continuer.')
      },
      onInterruption(reason) {stop(reason)}
    })
    if (document.hidden || id!==unloadID) {recording.cancel();ready();return}
    capture=recording
    state('recording','Arrêter la dictée','00:00 / 05:00')
    take=new Take(rulesForTake())
    lastPress=-Infinity
    renderLive()
    newStream()
  } catch(err) {
    ready()
    notice(err.message || 'Impossible d’activer le micro. Vérifie son autorisation dans Safari.',5600)
  }
}
async function stop(reason='') {
  if (!capture || status!=='recording') return
  preview?.close()
  preview=null
  releaseHold()
  const active=take
  take=null
  const session=capture
  capture=null
  interrupted=reason
  state('working','Transcription…','Traitement sur cet appareil')
  draw()
  try {
    const audio=await session.stop()
    if(!audio.length) throw new Error('Aucun son enregistré. Réessaie en parlant près du micro.')
    const {raw,text:speech}=await active.finish(audio,transcribe,p=>{el('recordLabel').textContent='Transcription · '+Math.round(p*100)+' %'})
    if(speech.trim() || raw.trim()) {addSpeech(speech,raw);if(interrupted)notice(interrupted,4500)}
    else notice('Aucune parole détectée. Vérifie le micro et réessaie.',4400)
  } catch(e) {notice(e.message||'La transcription a échoué. Ton texte précédent est conservé.',5600)}
  finally {display();ready()}
}
mic.onclick=()=> {
  if (status==='ready') start()
  else if (status==='recording') stop()
  else if (status==='loading') pauseLoading()
  else if (status==='failed') setup(true)
}
document.addEventListener('visibilitychange',()=>{
  if(document.hidden) {
    if(status==='asking') unloadID++
    if(status==='recording') stop('La prise s’est arrêtée en quittant Plume.')
    finalize()
  } else resumeIfNeeded()
})
window.addEventListener('pagehide',()=>{
  if (capture) {capture.cancel();capture=null;releaseHold();preview?.close();preview=null;take=null;display();ready()}
  finalize()
})
restore()
updateKeyboard()
draw()
requestPersistence()
registerShell()
setup()
