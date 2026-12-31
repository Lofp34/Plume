// Entrées littérales. Une correction ne peut jamais déclencher la suivante.
export const clean = text => text.normalize('NFC').trim().replace(/\s+/gu,' ')
export const keyFor = text => clean(text).replace(/’/g,"'").toLocaleLowerCase('fr')
export const validRule = rule => rule && ['from','to'].every(k =>
  typeof rule[k] === 'string' && rule[k].length <= 100 && clean(rule[k]).length > 0)

export function dictionary(rules) {
  const active = rules.filter(validRule).filter(r=>r.enabled!==false)
    .sort((a,b)=>b.from.length-a.from.length)
  if (!active.length) return text=>text
  const byKey = new Map(active.map(rule=>[keyFor(rule.from),rule]))
  const escape = s => clean(s).replace(/[.*+?^${}()|[\]\\]/g,'\\$&')
    .replace(/['’]/g,"['’]").replace(/ /g,'[ \\t\\u00a0\\u202f]+')
  const rx = new RegExp('(^|[^\\p{L}\\p{M}\\p{N}_])('+active.map(r=>escape(r.from)).join('|')+')(?![\\p{L}\\p{M}\\p{N}_])','giu')
  return str=>str.normalize('NFC').replace(rx,(match,before,term)=>{
    const rule=byKey.get(keyFor(term))
    if(!rule) return match
    return before+rule.to
  })
}

export function shorten(text,sentence=false) {
  let s=text.trimEnd()
  if(sentence) {
    // Conserver la ponctuation qui termine la phrase précédente.
    const breaks=[...s.matchAll(/(?:[.!?…]+[»”"]*|\n+)\s+(?=\S)/gu)]
    const last=breaks.at(-1)
    return last?s.slice(0,last.index+last[0].length).trimEnd():''
  }
  return s.replace(/(?:\s+[!?;:…».,]+)+$/u,'').replace(/\s*\S+$/u,'').trimEnd()
}

// Un effacement fige le texte conservé et marque la limite dans l’audio.
// Le moteur ne réinterprète ensuite que ce qui a été prononcé après le geste.
export class Take {
  constructor(correct) {
    this.correct=correct
    this.prefix=''
    this.tail=''
    this.frames=0
    this.cut=null
    this.generation=0
  }
  get text() { return [this.prefix,this.tail].filter(Boolean).join(' ') }
  update(raw,epoch) {
    if (epoch===this.generation) this.tail=this.correct(raw)
  }
  erase(sentence=false) {
    if (!this.text) return false
    this.prefix=shorten(this.text,sentence)
    this.tail=''
    this.cut=this.frames
    this.generation++
    return true
  }
  async finish(audio,transcribe,progress) {
    const suffix=this.cut==null ? null : audio.slice(this.cut)
    const raw=await transcribe(audio,p=>progress(p*(suffix?.length ? .65 : 1)))
    if (suffix===null) return {raw,text:this.correct(raw)}
    const last=suffix.length ? await transcribe(suffix,p=>progress(.65+.35*p)) : ''
    return {raw,text:[this.prefix,this.correct(last)].filter(Boolean).join(' ')}
  }
}
