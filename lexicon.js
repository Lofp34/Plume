import {syncEnabled} from './config.js'
import {validRule, keyFor, clean, dictionary} from './diction.js'
import {setupSync} from './lex-sync.js'

export function setupLexicon(warn) {
  const $=id=>document.getElementById(id)
  const key='plume.lexique.v1'
  let entries=[], edit=-1, link
  try {
    const saved=JSON.parse(localStorage.getItem(key))
    if (Array.isArray(saved)) entries=saved.filter(validRule)
  } catch { warn() }
  const form=$('lexForm'), dialog=$('lexDialog'), info=$('lexMessage')
  const from=$('heard'),to=$('written')
  function persist(notify=true) {
    try {
      localStorage.setItem(key,JSON.stringify(entries))
      if(notify)link?.changed()
      return true
    }
    catch {warn();return false}
  }
  function select(index) {
    edit=index
    from.value=entries[index]?.from||''
    to.value=entries[index]?.to||''
    $('lexSubmit').textContent=index<0?'Ajouter':'Enregistrer'
    $('lexCancel').hidden=index<0
    info.textContent=''
    if (index>=0) from.focus()
  }
  function render() {
    const list=$('lexList')
    list.replaceChildren()
    for(const [index,entry] of entries.entries()) {
      const row=document.createElement('div')
      row.className='lexRow'
      const enabled=document.createElement('input')
      enabled.type='checkbox'
      enabled.checked=entry.enabled!==false
      enabled.setAttribute('aria-label','Activer la correction de '+entry.from)
      enabled.onchange=()=>{
        entry.enabled=enabled.checked
        if(!persist()) info.textContent='Ce changement ne sera pas conservé.'
      }
      const label=document.createElement('button')
      label.textContent=entry.from+' → '+entry.to
      label.setAttribute('aria-label','Modifier '+label.textContent)
      label.onclick=()=>select(index)
      const del=document.createElement('button')
      del.setAttribute('aria-label','Supprimer la correction de '+entry.from)
      del.innerHTML='<svg><use href="#trash"/></svg>'
      del.onclick=()=>{
        if(!confirm('Supprimer la correction « '+entry.from+' » ?')) return
        entries.splice(index,1);select(-1);render()
        if(!persist()) info.textContent='Suppression valable uniquement pour cette session.'
      }
      row.append(enabled,label,del)
      list.append(row)
    }
  }
  $('lexCancel').onclick=()=>select(-1)
  form.onsubmit=e=>{
    e.preventDefault()
    const rule={from:clean(from.value),to:clean(to.value),enabled:true}
    if(!validRule(rule)) {info.textContent='Renseigne les deux expressions.';return}
    if(entries.some((r,i)=>i!==edit && keyFor(r.from)===keyFor(rule.from))) {
      info.textContent='Cette expression existe déjà. Touche sa ligne pour la modifier.';return
    }
    if(edit<0) entries.unshift(rule)
    else entries[edit]=rule
    select(-1);render();document.activeElement?.blur()
    info.textContent=persist()?'Correction enregistrée pour tes prochaines dictées.':'Correction disponible uniquement pour cette session.'
  }
  for(const hint of document.querySelectorAll('[data-sync]')) hint.hidden=!syncEnabled
  if(syncEnabled) link=setupSync({read:()=>entries,warn,replace:next=>{
    if(JSON.stringify(entries)===JSON.stringify(next))return true
    const editing=entries[edit]
    entries=next
    if(editing) {
      edit=entries.findIndex(r=>keyFor(r.from)===keyFor(editing.from))
      if(edit<0 || JSON.stringify(entries[edit])!==JSON.stringify(editing)) {
        select(-1)
        info.textContent='Cette correction a changé sur un autre appareil. Vérifie la liste avant de la modifier.'
      }
    }
    render()
    return persist(false)
  }})
  $('lexBtn').onclick=()=>{select(-1);render();dialog.showModal();link?.refresh()}
  return ()=>dictionary(entries)
}
