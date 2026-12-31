import assert from 'node:assert/strict'
import {formatText as f,spokenCommands as cmd} from '../public/format.js'
let a = "bonjour, merci pour ton retour. je te rappelle demain. à bientôt"
assert.equal(f(a), "Bonjour,\n\nMerci pour ton retour. Je te rappelle demain.\n\nÀ bientôt")
assert.equal(f('bonjour merci pour ton message'), 'Bonjour,\n\nMerci pour ton message.')
assert.equal(f("merci,ça m'intéresse! tu as un exemple?",'comment'), "Merci, ça m’intéresse ! Tu as un exemple ?")
const post = 'une question change tout. le client hésite. je le laisse parler. et vous ?'
assert.equal(f(post,'post'), 'Une question change tout.\n\nLe client hésite. Je le laisse parler.\n\nEt vous ?')
assert.equal(f('RDV à 12:45 au café. budget : 12,50 € !'),'RDV à 12:45 au café. Budget : 12,50 € !')
assert.equal(f('voir https://example.org/a?b=1&c=2 ou test@example.org'), 'Voir https://example.org/a?b=1&c=2 ou test@example.org')
assert.equal(f('c’est décidé.\n\n• lundi\n• mardi\n#B2B', 'post'),'C’est décidé.\n\n• lundi\n• mardi\n#B2B')
assert.equal(f(cmd('euh on démarre. nouveau paragraphe ça te va point d’interrogation')), 'On démarre.\n\nÇa te va ?')
for (const mode of ['post','reply','comment']) for (const s of [a,post,'un essai? oui!','c’est ici : https://example.org/a.','À très bientôt','à 10:30, lundi 05/02.']) assert.equal(f(f(s,mode),mode),f(s,mode))
console.log('Mise en forme, préservation des données et stabilité des trois modes vérifiées.')
