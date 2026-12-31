// NODE_PATH=<node_modules contenant playwright-core> node tests/recovery.cjs
// Test local de la véritable application, un profil WebKit vierge par scénario.
// L’accès au micro est coupé dans les profils et sur le serveur.
const { webkit, devices } = require('playwright-core')
const { createServer } = require('node:http')
const { createReadStream, readFileSync, statSync } = require('node:fs')
const { join, resolve, extname } = require('node:path')
const { once } = require('node:events')
const assert = require('node:assert/strict')

const root = resolve(__dirname, '../public')
const headers = JSON.parse(readFileSync(join(root, 'vercel.json'))).headers[0].headers
const cacheName = 'plume-fr-c2e03f2'
const parts = Array.from({ length: 16 }, (_, i) => '/engine/parts/fr-' + String(i).padStart(2, '0') + '.bin')
const sizes = parts.map(path => statSync(join(root, path)).size)
const isModel = path => path.startsWith('/engine/') && !path.endsWith('.js')
const mime = {
  '.html': 'text/html; charset=utf-8', '.js': 'application/javascript', '.css': 'text/css',
  '.webmanifest': 'application/manifest+json', '.wasm': 'application/wasm', '.gz': 'application/gzip',
  '.txt': 'text/plain', '.png': 'image/png'
}

async function serve(label) {
  let notify
  const blocked = new Promise(resolve => { notify = resolve })
  const fixture = { hold: true, blocked, requests: [], attempts: [], offline: false }
  const server = createServer((request, response) => {
    const path = new URL(request.url, 'http://localhost').pathname
    const file = join(root, path === '/' ? 'index.html' : path)
    const stat = statSync(file, { throwIfNoEntry: false })
    if (!file.startsWith(root + '/') || path.includes('/.') || !stat?.isFile()) {
      return response.writeHead(404).end()
    }
    if (isModel(path)) fixture.requests.push(path)
    if (fixture.offline) return response.writeHead(503).end()
    for (const { key, value } of headers) response.setHeader(key, value)
    response.setHeader('Permissions-Policy', 'microphone=(), camera=(), geolocation=()')
    // Exclure le cache HTTP, afin de mesurer ce que conserve réellement Cache Storage.
    response.setHeader('Cache-Control', 'no-store')
    response.setHeader('Content-Type', mime[extname(file)] || 'application/octet-stream')
    response.setHeader('Content-Length', stat.size)
    if (fixture.hold && path === parts[3]) {
      fixture.attempts.push(performance.now())
      // Livrer un fragment, puis ne plus jamais clore le corps de cette réponse.
      // Seule une nouvelle requête pourra obtenir le fichier après déblocage.
      response.write(readFileSync(file).subarray(0, 1024))
      notify()
      console.log(label, '· segment 03 bloqué, tentative', fixture.attempts.length)
      return
    }
    const input = createReadStream(file)
    input.on('error', () => response.destroy()).pipe(response)
    response.on('close', () => input.destroy())
  })
  server.listen(0, '127.0.0.1')
  await once(server, 'listening')
  fixture.url = 'http://127.0.0.1:' + server.address().port + '/'
  fixture.close = () => { server.close(); server.closeAllConnections() }
  return fixture
}

function cacheSizes(page, paths) {
  return page.evaluate(async ({ key, paths }) => {
    const store = await caches.open(key)
    const sizes = []
    for (const path of paths) {
      const file = await store.match(path)
      sizes.push(file ? (await file.arrayBuffer()).byteLength : 0)
    }
    return sizes
  }, { key: cacheName, paths })
}

async function scenario(browser, name) {
  const context = await browser.newContext({ ...devices['iPhone 13'], locale: 'fr-FR' })
  const server = await serve(name)
  const page = await context.newPage()
  const issues = []
  const offlineRequests = []
  const button = page.locator('#recordBtn')
  const state = () => page.locator('main').getAttribute('data-status')
  const wait = (s, timeout = 20000) => page.locator('main[data-status="' + s + '"]').waitFor({ timeout })
  const count = path => server.requests.filter(item => item === path).length
  page.on('pageerror', e => issues.push(e.message))
  context.on('request', request => {
    if (!request.url().startsWith(server.url) || request.method() !== 'GET') issues.push(request.url())
    if (server.offline && isModel(new URL(request.url()).pathname)) offlineRequests.push(request.url())
  })
  await context.addInitScript(() => {
    Object.defineProperty(navigator, 'mediaDevices', {
      value: { getUserMedia: async () => { throw new Error('Micro désactivé pour ce test.') } }
    })
  })

  try {
    await page.goto(server.url, { waitUntil: 'domcontentloaded' })
    let timer
    try {
      await Promise.race([server.blocked, new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error('Le segment 03 n’a pas été demandé.')), 15000)
      })])
    } finally { clearTimeout(timer) }
    assert.equal(await state(), 'loading')
    assert.deepEqual(await cacheSizes(page, parts.slice(0, 3)), sizes.slice(0, 3))
    if (name === 'Pause') {
      assert.ok(await button.isEnabled(), 'Pause inaccessible pendant le chargement')
      await button.click({ timeout: 3000 })
      await wait('failed', 3000)
      assert.equal(server.attempts.length, 1)
    } else if (name === 'Délai') {
      await wait('failed', 45000)
      const elapsed = (performance.now() - server.attempts[0]) / 1000
      console.log(name, '· bouton disponible après', elapsed.toFixed(2), 's')
      assert.equal(server.attempts.length, 2, 'Deux tentatives sont attendues avant de rendre la main.')
      assert.ok(elapsed <= 45, 'Le chargement bloqué dépasse 45 secondes.')
    } else if (name === 'Retour du réseau') {
      await context.setOffline(true)
      await wait('failed', 45000)
      assert.equal(await page.evaluate(() => navigator.onLine), false)
    }
    assert.ok(await button.isEnabled(), 'La commande de reprise est indisponible.')
    assert.deepEqual(await cacheSizes(page, parts.slice(0, 4)), [...sizes.slice(0, 3), 0])
    server.hold = false
    if (name === 'Retour du réseau') await context.setOffline(false)
    if (name === 'Pause' || name === 'Délai') await button.click({ timeout: 3000 })
    // Pour « Deuxième essai », la première réponse reste suspendue. La requête
    // suivante doit aboutir sans geste ni changement de connexion.
    await wait('ready', 30000)
    assert.deepEqual(await cacheSizes(page, parts), sizes)
    assert.deepEqual(parts.slice(0, 3).map(count), [1, 1, 1], 'Un segment déjà acquis a été retéléchargé.')
    assert.equal(count(parts[3]), server.attempts.length + 1)
    console.log(name, '· les trois premiers segments ont été conservés, les seize sont complets.')

    if (name === 'Pause') {
      const damaged = parts[8]
      const before = server.requests.length
      await page.evaluate(async ({ key, path }) => {
        const cache = await caches.open(key)
        const source = await (await cache.match(path)).arrayBuffer()
        await cache.put(path, new Response(source.slice(0, 1024)))
      }, { key: cacheName, path: damaged })
      assert.deepEqual(await cacheSizes(page, [damaged]), [1024])
      await page.reload({ waitUntil: 'domcontentloaded' })
      await wait('ready')
      assert.deepEqual(server.requests.slice(before), [damaged])
      assert.deepEqual(await cacheSizes(page, [damaged]), [sizes[8]])
      console.log(name, '· seul le segment 08 tronqué a été remplacé.')
    }

    assert.ok(await page.evaluate(() => !!navigator.serviceWorker.controller))
    await page.evaluate(() => { window.beforeReload = true })
    const before = server.requests.length
    server.offline = true
    await context.setOffline(true)
    await page.reload({ waitUntil: 'domcontentloaded', timeout: 12000 })
    await wait('ready')
    assert.ok(await page.evaluate(() => !window.beforeReload && !navigator.onLine && !!navigator.serviceWorker.controller))
    assert.deepEqual(server.requests.slice(before), [], 'Une requête de modèle a atteint le serveur hors ligne.')
    assert.deepEqual(offlineRequests, [], 'Le navigateur a redemandé un modèle hors ligne.')
    assert.deepEqual(issues, [])
    console.log(name, '· nouveau document hors connexion, moteur prêt sans requête de modèle.')
  } catch (error) {
    console.error(name, await page.evaluate(() => ['plume', 'recordLabel', 'detail', 'cacheState'].map(id => {
      const el = document.getElementById(id)
      return id === 'plume' ? el?.dataset.status : el?.textContent?.slice(0, 200)
    })).catch(() => []), 'Dernières requêtes', server.requests.slice(-6), issues)
    throw error
  } finally {
    server.close()
    await context.close()
  }
}

async function main() {
  const browser = await webkit.launch({ headless: true })
  try {
    const cases = ['Pause', 'Délai', 'Deuxième essai', 'Retour du réseau']
    const results = await Promise.allSettled(cases.map(name => scenario(browser, name)))
    for (const result of results) if (result.status === 'rejected') throw result.reason
  } finally { await browser.close() }
}

main().catch(error => { console.error(error); process.exitCode = 1 })
