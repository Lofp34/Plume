import { readFileSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { strict as assert } from 'node:assert'
import { parts, assets } from '../public/engine/assets.js'

function verify(name, bytes) {
  const digest = createHash('sha256').update(bytes).digest('hex')
  assert.ok(assets[name].some(([size, sha]) => size === bytes.length && digest === sha), name)
}
function load(name) {
  const bytes = readFileSync(new URL('../public/engine/' + name, import.meta.url))
  verify(name, bytes)
  return bytes
}
const all = Buffer.concat(parts.map(load))
verify('fr-de.tzf.gz', all)
for (const name of ['tinyasr.wasm', 'silero_vad.onnx.gz', 'tinypar.tpar.gz']) load(name)
console.log('Intégrité de TinyASR, de ses 16 fragments, de TinyPar et de Silero vérifiée.')
