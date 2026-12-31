// NODE_PATH=<dossier de playwright-core> node iPhone/tests/lex-sync.cjs
// Deux profils éphémères, des textes synthétiques et une API en mémoire. Aucun compte.
const { webkit, devices } = require('playwright-core')
const { createHash, randomBytes, webcrypto } = require('node:crypto')
const { createServer } = require('node:http')
const { readFileSync, createReadStream, statSync } = require('node:fs')
const { resolve, join, extname } = require('node:path')
const assert = require('node:assert/strict')
const root = resolve(__dirname, '../public')
const code = randomBytes(16).toString('hex'), wrong = randomBytes(16).toString('hex')
const token = value => 'Bearer ' + createHash('sha256').update('plume-v1:access:' + value).digest('hex')
const drafts = { a:'Le brouillon privé du profil-alpha reste ici.', b:'Le brouillon privé du profil-bêta reste ici.' }
const a = ['azur céleste', 'AzurCéleste'], b = ['village pervenche', 'VillagePervenche']
const edited = [a[0], 'AzurCélestePro'], offline = ['hirondelle bleue', 'HirondelleBleue']
const detached = ['sureau rose', 'SureauRose']
const privateValues = [code, wrong, 'profil-alpha', 'profil-bêta', ...a, ...b, ...edited, ...offline, ...detached]
const issues = [], calls = [], envelopes = []
let box = null, etag = null, conflict = false
function containsPrivate(text) {
  return privateValues.some(value => text.toLowerCase().includes(value.toLowerCase()))
}
async function api(req, res) {
  const reply = (status, body) => res.writeHead(status, {
    'Content-Type':'application/json', 'Cache-Control':'no-store'
  }).end(JSON.stringify(body))
  const profile = req.headers['x-plume-test']
  const call = { profile, method:req.method }
  calls.push(call)
  let raw = ''
  for await (const chunk of req) raw += chunk
  const refuse = reason => {
    issues.push(reason)
    return reply(400, { error:'format' })
  }
  if (req.url !== '/api/lexicon' || containsPrivate(raw)) return refuse('Données privées dans la requête')
  if (req.headers.authorization !== token(code)) {
    if (req.headers.authorization !== token(wrong)) issues.push('En-tête d’autorisation incorrect')
    call.denied = true
    return reply(401, {error:'unauthorized'})
  }
  if (req.method === 'GET' && !raw) return reply(200, {version:1, box, etag})
  if (req.method !== 'PUT') return refuse('Méthode inattendue')
  let data
  try { data = JSON.parse(raw) } catch { return refuse('Corps JSON invalide') }
  if (data?.version !== 1 || Object.keys(data).sort().join() !== 'box,etag,version' ||
      typeof data.box !== 'string' || data.box.length < 40) return refuse('Enveloppe non conforme')
  const bytes = Buffer.from(data.box, 'base64')
  if (bytes.toString('base64') !== data.box || containsPrivate(bytes.toString())) return refuse('Lexique en clair ou encodage invalide')
  envelopes.push(bytes)
  if (conflict) { conflict = false; etag = randomBytes(12).toString('hex') }
  if (data.etag !== etag) { call.conflict = true; return reply(409, {error:'conflict'}) }
  box = data.box
  etag = randomBytes(12).toString('hex')
  call.saved = true
  return reply(200, {version:1, etag})
}
// Vérification indépendante côté test. Le serveur simulé ne manipule que les enveloppes.
async function verifyEnvelopes() {
  const material = createHash('sha256').update('plume-v1:encryption:' + code).digest()
  const key = await webcrypto.subtle.importKey('raw', material, 'AES-GCM', false, ['decrypt'])
  for (const bytes of envelopes) {
    const clear = await webcrypto.subtle.decrypt({name:'AES-GCM', iv:bytes.subarray(0,12)}, key, bytes.subarray(12))
    const text = new TextDecoder().decode(clear)
    assert.ok(!['profil-alpha','profil-bêta',code,wrong].some(value => text.includes(value)))
    const item = JSON.parse(text)
    assert.deepEqual(Object.keys(item).sort(), ['entries','version'])
    assert.equal(item.version, 1)
    for (const rule of item.entries) {
      assert.deepEqual(Object.keys(rule).sort(), ['agent','deleted','device','enabled','from','rev','to'])
    }
  }
}
const types = { '.js':'application/javascript', '.css':'text/css', '.html':'text/html; charset=utf-8',
  '.wasm':'application/wasm', '.png':'image/png', '.webmanifest':'application/manifest+json', '.gz':'application/gzip' }
const headers = JSON.parse(readFileSync(join(root, 'vercel.json'))).headers[0].headers
const server = createServer(async (req, res) => {
  const path = new URL(req.url, 'http://localhost').pathname
  if (containsPrivate(decodeURIComponent(req.url) + JSON.stringify(req.headers))) issues.push('Fuite dans une URL ou un en-tête')
  if (path === '/config.js') return res.writeHead(200,{'Content-Type':'text/javascript'}).end('export const syncEnabled = true')
  if (path === '/api/lexicon') return api(req, res)
  const name = path === '/' ? 'index.html' : path.slice(1)
  const file = join(root, name)
  if (!/^(?:engine\/(?:parts\/)?)?[a-z0-9][\w.-]*\.(?:css|js|html|png|wasm|gz|bin|webmanifest|txt)$/i.test(name) ||
      req.method !== 'GET' || !statSync(file, {throwIfNoEntry:false})?.isFile()) return res.writeHead(404).end()
  for (const {key, value} of headers) res.setHeader(key, value)
  res.setHeader('content-type', types[extname(file)] || 'application/octet-stream')
  createReadStream(file).pipe(res)
})

const row = (page, [from, to]) => page.locator('.lexRow').filter({hasText:from + ' → ' + to})
async function panel(page) {
  if (!await page.locator('#lexDialog').isVisible()) await page.locator('#lexBtn').click()
  if (!await page.locator('#syncPanel').evaluate(node => node.open)) await page.locator('#syncPanel summary').click()
}
async function state(page, value) {
  try { await page.locator('#syncStatus[data-state="' + value + '"]').waitFor({state:'attached'}) }
  catch { throw new Error('État attendu « ' + value + ' », état observé « ' + await page.locator('#syncStatus').getAttribute('data-state') + ' »') }
}
async function save(page, pair) {
  await page.locator('#lexForm #heard').fill(pair[0])
  await page.locator('#lexForm #written').fill(pair[1])
  await page.locator('#lexForm #lexSubmit').click()
  await row(page, pair).waitFor()
}
async function connect(page, value, expected) {
  await panel(page)
  await page.locator('#syncCode').fill(value)
  await page.locator('#syncConnect').click()
  await state(page, expected)
}
async function sync(page) {
  await panel(page)
  const request = page.waitForRequest(r => r.url().endsWith('/api/lexicon'))
  await Promise.all([request, page.locator('#syncNow').click()])
  await state(page, 'ok')
}
async function profile(browser, url, id, pair) {
  const context = await browser.newContext({...devices['iPhone 13'], locale:'fr-FR', extraHTTPHeaders:{'x-plume-test':id}})
  await context.route('**/*', route => {
    if (route.request().url().startsWith(url + '/')) return route.continue()
    issues.push('Requête externe bloquée')
    return route.abort()
  })
  const page = await context.newPage()
  page.setDefaultTimeout(10000)
  page.on('dialog', d => d.accept())
  page.on('pageerror', e => issues.push(e.name))
  await page.goto(url)
  await page.waitForSelector('main[data-status=ready]', {timeout:45000})
  await page.locator('#editor').fill(drafts[id])
  await page.locator('#editor').blur()
  await panel(page)
  await state(page, 'off')
  await save(page, pair)
  return page
}
async function checkDraft(page, id) {
  assert.equal(await page.locator('#editor').inputValue(), drafts[id])
  const texts = await page.evaluate(() => Object.keys(localStorage).filter(k => k.startsWith('plume.draft.'))
    .map(k => JSON.parse(localStorage.getItem(k)).text))
  assert.deepEqual(texts, [drafts[id]])
}
async function run(browser, url) {
  const [A,B] = await Promise.all([profile(browser,url,'a',a), profile(browser,url,'b',b)])
  await A.waitForTimeout(1200)
  assert.equal(calls.length, 0, 'Émission sans association')
  await connect(B, wrong, 'error')
  assert.ok(calls.some(c => c.denied))
  assert.equal(box, null)
  await row(B,b).waitFor()
  console.log('Deux profils locaux sans émission. Code erroné refusé.')
  await connect(A, code, 'ok')
  assert.ok(box)
  await connect(B, code, 'ok')
  await sync(A)
  for (const p of [A,B]) {
    await row(p,a).waitFor()
    await row(p,b).waitFor()
  }
  console.log('Fusion des deux lexiques existants vérifiée.')
  if (process.argv.includes('--conflict')) conflict = true
  await row(A,a).getByRole('button', {name:/Modifier/}).click()
  await save(A, edited)
  await sync(A)
  await sync(B)
  await row(B,edited).waitFor()
  assert.equal(await row(B,a).getByRole('button', {name:'Modifier ' + a.join(' → '), exact:true}).count(), 0)
  for (const enabled of [false,true]) {
    await row(B,edited).getByRole('checkbox').setChecked(enabled)
    await sync(B)
    await sync(A)
    assert.equal(await row(A,edited).getByRole('checkbox').isChecked(), enabled)
  }
  await row(A,b).getByRole('button', {name:/Supprimer/}).click()
  await sync(A)
  await sync(B)
  assert.equal(await row(B,b).count(), 0)
  console.log('Modification, désactivation, réactivation et suppression vérifiées.')
  await B.context().setOffline(true)
  const previous = etag
  await save(B,offline)
  await state(B,'offline')
  assert.equal(etag, previous)
  await B.context().setOffline(false)
  await state(B,'ok')
  assert.notEqual(etag, previous, 'Le retour en ligne n’a pas relancé l’envoi automatiquement')
  await sync(A)
  await row(A,offline).waitFor()
  for (const [p,id] of [[A,'a'],[B,'b']]) {
    await p.reload()
    await p.waitForSelector('main[data-status=ready]', {timeout:45000})
    await checkDraft(p,id)
    await panel(p)
    await sync(p)
    await row(p,edited).waitFor()
    await row(p,offline).waitFor()
    assert.equal(await row(p,b).count(), 0)
  }
  console.log('Reprise automatique, redémarrage et confidentialité des brouillons vérifiés.')
  await B.locator('#syncDisconnect').click()
  await state(B,'off')
  const before = calls.length
  await save(B,detached)
  await B.reload()
  await B.waitForSelector('main[data-status=ready]', {timeout:45000})
  await panel(B)
  await state(B,'off')
  await row(B,detached).waitFor()
  await B.waitForTimeout(1300)
  assert.ok(calls.some(c => c.profile === 'b' && c.saved))
  assert.equal(calls.slice(before).filter(c => c.profile === 'b').length, 0, 'Émission après déconnexion')
  await sync(A)
  assert.equal(await row(A,detached).count(), 0)
  assert.deepEqual(issues, [])
  await verifyEnvelopes()
  if (process.argv.includes('--conflict')) assert.ok(calls.some(c => c.conflict))
  console.log('Déconnexion vérifiée.', calls.filter(c => c.saved).length, 'écritures chiffrées acceptées,',
    calls.filter(c => c.conflict).length, 'conflit(s).')
}

server.listen(0,'127.0.0.1',async () => {
  let browser
  try {
    browser = await webkit.launch({headless:true})
    await run(browser, 'http://127.0.0.1:' + server.address().port)
  } catch (error) {
    console.error(error.message.replaceAll(code,'***').replaceAll(wrong,'***'), issues)
    process.exitCode = 1
  } finally {
    if (browser) await browser.close()
    server.close()
    server.closeAllConnections()
  }
})
