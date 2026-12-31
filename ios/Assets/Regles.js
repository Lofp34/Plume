// Mise en page locale. Pas de génération de contenu ni de signature ajoutée.
const cap = str => str.replace(/^([\s«“"‘(–—•-]*)(\p{Ll})/u, (_,prefix,c) => prefix + c.toLocaleUpperCase('fr-FR'))
const finish = str => {
  if (!str || /[.!?…:;,»”)"\]]$/u.test(str) || /(?:^|\s)[#@]\S+$|\uE001$/u.test(str)) return str
  return str + '.'
}

function spokenCommands(str) {
  return str
    .replace(/\b(?:euh+|heu+)\b[,\s]*/gi, ' ')
    .replace(/[,;]?\s*\b(?:nouveau paragraphe|saut de paragraphe)\b[,.!?]?\s*/gi, '\n\n')
    .replace(/[,.;!?]?\s*(?:retour à la ligne|ligne suivante)\b[,.!?]?\s*/gi, '\n')
    .replace(/[,.;!?]?\s*\b(?:nouvelle puce|puce suivante)\b[,.]?\s*/gi, '\n• ')
    .replace(/[,.;!?]?\s*\bpoint d[’']interrogation\b[.!?,]?/gi, '?')
    .replace(/[,.;!?]?\s*\bpoint d[’']exclamation\b[.!?,]?/gi, '!')
    .replace(/\s*\bpoint final\b[.!?,]?/gi, '.')
    .replace(/[ \t]+/g, ' ').trim()
}

function layout(block, mode, first) {
  // Les retours volontaires, listes, citations et hashtags restent prioritaires.
  if (/^[•#>–—-]|^\d+[.)]\s/.test(block)) return block
  let text = block
  const parts = []
  if (mode === 'reply') {
    const m = text.match(/^((?:Bonjour|Bonsoir|Salut|Hello|Coucou)(?:\s+(?:à tous|à toutes|tout le monde|à toutes et à tous|[\p{Lu}][\p{L}’'\-]+(?:[ -][\p{Lu}][\p{L}’'\-]+)?))?)(?:\s*([,!.])\s+|\s+(?=(?:merci|je |j[’']|tu |vous |c[’']|j’espère|on |nous |comment |est-ce )))/u)
    if (m) {
      parts.push(m[1] + (m[2] === '!' ? ' !' : ','))
      text = cap(text.slice(m[0].length))
    }
  }
  let closing = ''
  if (mode === 'reply') {
    const m = text.match(/(?:[.!?…]\s+|,\s+|\s+)((?:à bientôt|à très bientôt|à demain|à tout à l’heure|bonne (?:soirée|journée|fin de journée)|bon week-end|bien (?:à toi|à vous|cordialement)|cordialement|amicalement)(?:[.!?,]?)(?:\s+\p{Lu}[\p{L}’-]+\.?)?)$/iu)
    if (m && m.index > 0) {
      closing = cap(m[1])
      const end = m.index + (/^[.!?…]/.test(m[0]) ? 1 : 0)
      text = text.slice(0, end).trim()
    }
  }
  if (text) {
    const sentences = finish(text).split(/(?<=[.!?…])\s+(?=[\p{L}«“"0-9])/u).map(cap)
    const groups = []
    let current = ''
    let count = 0
    for (const [i,sentence] of sentences.entries()) {
      if (current && ((mode === 'post' && ((first && i === 1) || (i === sentences.length-1 && /[?!]$/.test(sentence)))) ||
          (mode !== 'comment' && i === sentences.length-1 && sentence.endsWith('?') && current.length > 105) ||
          count >= (mode === 'post' ? 2 : mode === 'comment' ? 5 : 3) ||
          (current.length + sentence.length > (mode === 'post' ? 165 : mode === 'comment' ? 330 : 245)))) {
        groups.push(current); current = ''; count = 0
      }
      current += (current ? ' ' : '') + sentence
      count++
    }
    if (current) groups.push(current)
    parts.push(...groups)
  }
  if (closing) parts.push(closing)
  return parts.join('\n\n')
}

function formatText(source, mode = 'reply') {
  if (!source.trim()) return ''
  // Mettre à l’abri adresses, montants, abréviations, heures et ponctuation interne.
  const literals = []
  function keep(s) { literals.push(s); return '\uE000' + (literals.length-1) + '\uE001' }
  const normalized = source.replace(/\r\n?/g, '\n')
    .replace(/(?:https?:\/\/|www\.)[^\s<>]+|[\p{L}\d._%+-]+@[\p{L}\d-]+(?:\.[\p{L}\d-]+)+/giu, s => {
      const ending = /[.,;!?]+$/.exec(s)?.[0] || ''
      return keep(s.slice(0,s.length - ending.length)) + ending
    })
    .replace(/\b(?:M|Mme|Mlle|Dr|Pr|St|ex|p\. ex)\.|\b(?:[A-Z]\.){2,}|\b\d+(?:[.,:/-]\d+)+\b|\b[\p{L}\d-]+(?:\.[\p{L}\d-]+)*\.(?:fr|com|net|org|io|ai|eu|co|app)\b/gu,keep)
    .replace(/([\p{L}])'(?=\p{L})/gu, '$1’')
    .replace(/[ \t\u00a0\u202f]+/g, ' ')
    .replace(/ *([,.…])/g, '$1')
    .replace(/ *([;!?]+)/g,' $1')
    .replace(/ *:/g,' :')
    .replace(/« */g,'« ').replace(/ *»/g,' »')
    .replace(/([.!?,;:…])(?=[\p{L}«“])/gu,'$1 ')
    .replace(/(\d) *(%|€)/g,'$1 $2')
    .replace(/[ \t]+\n/g,'\n').trim()

  return normalized.split(/(\n+)/).map((part,i) => {
    if (i%2) return part.length > 1 ? '\n\n' : '\n'
    if (/^[•#>–—-]|^\d+[.)]\s/.test(part.trim())) return part.trim()
    const line = cap(part.trim())
    if (!line) return ''
    if (/^(?:Bonjour|Bonsoir|Salut|Hello|Coucou)(?:\s+[^,.!]{1,36})?[,!]$/.test(line)) return line
    if (/^(?:À bientôt|À très bientôt|Bonne journée|Bonne soirée|À demain|Bien à toi|Bien à vous|Cordialement)[,!.]?$/.test(line)) return line
    return layout(line,mode,i===0)
  }).join('').replace(/\uE000(\d+)\uE001/g,(all,n) => literals[n] ?? all)
}

// Entrées littérales. Une correction ne peut jamais déclencher la suivante.
const clean = text => text.normalize('NFC').trim().replace(/\s+/gu,' ')
const keyFor = text => clean(text).replace(/’/g,"'").toLocaleLowerCase('fr')
const validRule = rule => rule && ['from','to'].every(k =>
  typeof rule[k] === 'string' && rule[k].length <= 100 && clean(rule[k]).length > 0)

function dictionary(rules) {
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

function shorten(text,sentence=false) {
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
class Take {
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
