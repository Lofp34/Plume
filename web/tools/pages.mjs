// Prépare la démo statique de ce dépôt. Ne déploie rien et ne modifie pas web/public.
import { cp, mkdir, readFile, writeFile } from 'node:fs/promises'
import { join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const src = fileURLToPath(new URL('../public/', import.meta.url))
const root = fileURLToPath(new URL('../../', import.meta.url))
const destination = process.argv[2]
if (!destination) throw Error('Indique un nouveau dossier de sortie.')
const dest = resolve(destination)
if (dest.startsWith(root)) throw Error('Utilise un dossier en dehors du dépôt.')
await mkdir(dest)
for (const file of [
  'index.html', 'app.js', 'capture-worklet.js', 'config.js', 'diction.js',
  'engine', 'format.js', 'lex-sync.js', 'lexicon.js', 'microphone.js',
  'apple-touch-icon.png', 'icon-192.png', 'icon-512.png', 'manifest.webmanifest',
  'licences.txt', 'style.css', 'sw.js'
]) {
  await cp(join(src, file), join(dest, file), { recursive: true })
}
await cp(join(root, 'LICENSE'), join(dest, 'LICENSE.txt'))
const config = await readFile(join(dest, 'config.js'), 'utf8')
if (!/^export const syncEnabled = false$/m.test(config)) throw Error('Démo publique avec synchronisation désactivée uniquement.')
const html = await readFile(join(dest, 'index.html'), 'utf8')
const url = 'https://lofp34.github.io/Plume/'
const repo = 'https://github.com/Lofp34/Plume'
const preview = `<link rel="canonical" href="${url}">
  <meta name="referrer" content="no-referrer">
  <meta property="og:type" content="website">
  <meta property="og:url" content="${url}">
  <meta property="og:title" content="Plume — Dictée en français">
  <meta property="og:description" content="Dicte, corrige et copie ton texte. Plume transcrit ta voix sur ton appareil, sans compte.">
  <meta property="og:image" content="${url}icon-512.png">
  <meta property="og:image:alt" content="Plume blanche sur fond bleu">
  <meta name="twitter:card" content="summary">`
await writeFile(join(dest, 'index.html'), html
  .replace('<meta name="robots" content="noindex,nofollow,noarchive">', preview)
  .replace('Application indépendante ·', `<a href="${repo}" target="_blank" rel="noopener noreferrer">Plume sur GitHub</a> · <a href="./LICENSE.txt">Licence MIT</a> ·`))
await writeFile(join(dest, '.nojekyll'), '')
