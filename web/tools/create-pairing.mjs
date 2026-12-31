// Un code par installation privée. Le serveur ne reçoit que le vérificateur.
import { randomBytes, createHash } from 'node:crypto'
import { mkdirSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'

const dir = join(homedir(), '.plume')
const path = join(dir, 'code.txt')
mkdirSync(dir, { mode: 0o700, recursive: true })
const code = randomBytes(16).toString('hex')
try {
  writeFileSync(path, code + '\n', { mode: 0o600, flag: 'wx' })
} catch (error) {
  if (error.code !== 'EEXIST') throw error
  console.error('Un code existe déjà dans ~/.plume/code.txt. Il reste inchangé.')
  process.exit(1)
}
const sha = value => createHash('sha256').update(value).digest('hex')
console.log('PLUME_LEXICON_VERIFIER=' + sha(sha('plume-v1:access:' + code)))
console.error('Code privé enregistré dans ~/.plume/code.txt. Ne le publie jamais.')
