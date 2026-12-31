// NODE_PATH=<node_modules contenant playwright-core> node tests/mic-webkit.cjs
// Test de Web Audio sous WebKit avec une piste fournie par un oscillateur local.
const { webkit } = require('playwright-core');
const http = require('node:http');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const assert = require('node:assert/strict');

const server = http.createServer((request, response) => {
  response.setHeader('Permissions-Policy', 'microphone=(), camera=()');
  response.setHeader('Content-Security-Policy', "default-src 'self'; worker-src 'self'; script-src 'self'");
  if (request.url === '/') {
    response.setHeader('Content-Type', 'text/html');
    return response.end('<!doctype html><meta charset=utf-8><button>Test</button>');
  }
  if (!['/microphone.js', '/capture-worklet.js'].includes(request.url)) {
    return response.writeHead(404).end();
  }
  response.setHeader('Content-Type', 'text/javascript');
  response.end(readFileSync(join(__dirname, '../public', request.url)));
});

async function run(browser, url, fallback) {
  const page = await browser.newPage({ isMobile: true, viewport: { width: 390, height: 844 } });
  page.on('pageerror', console.error);
  const external = [];
  page.on('request', request => { if (!request.url().startsWith(url)) external.push(request.url()); });
  await page.goto(url);
  await page.evaluate(async forceFallback => {
    const { startCapture } = await import('./microphone.js');
    let worklet = false;
    const Original = window.AudioWorkletNode;
    window.AudioWorkletNode = forceFallback ? undefined : class extends Original {
      constructor(...args) { super(...args); worklet = true; }
    };
    let stream;
    Object.defineProperty(navigator, 'mediaDevices', {
      value: { getUserMedia: async () => stream }
    });
    document.querySelector('button').onclick = () => {
      window.test = (async () => {
        const generator = new AudioContext();
        const osc = generator.createOscillator();
        const gain = generator.createGain();
        gain.gain.value = 0.3;
        const output = generator.createMediaStreamDestination();
        stream = output.stream;
        osc.connect(gain).connect(output);
        osc.start();
        const resumed = generator.resume();
        let top = 0;
        const issues = [];
        const session = await startCapture({
          onLevel: level => { top = Math.max(top, level); },
          onInterruption: reason => issues.push(reason)
        });
        await resumed;
        await new Promise(resolve => setTimeout(resolve, 1250));
        const pcm = await session.stop();
        osc.stop();
        await generator.close();
        const sample = pcm.slice(-12000, -4000);
        const crossings = sample.reduce((n, value, i) => n + (value >= 0 && sample[i-1] < 0), 0);
        return { worklet, top, issues, frames: pcm.length, frequency: crossings * 2, state: stream.getAudioTracks()[0].readyState };
      })();
    };
  }, fallback);
  await page.click('button');
  const metrics = await page.evaluate(() => Promise.race([
    window.test, new Promise((_, reject) => setTimeout(() => reject(new Error('Délai dépassé')), 9000))
  ]));
  console.log(metrics);
  assert.deepEqual(external, []);
  assert.equal(metrics.worklet, !fallback);
  assert.equal(metrics.state, 'ended');
  assert.deepEqual(metrics.issues, []);
  assert.ok(metrics.top > 0.1 && metrics.top <= 1);
  assert.ok(metrics.frames > 13000 && metrics.frames < 30000);
  assert.ok(Math.abs(metrics.frequency - 440) <= 6);
  await page.close();
}

server.listen(0, '127.0.0.1', async () => {
  let browser;
  try {
    browser = await webkit.launch({ headless: true });
    for (const fallback of [false, true]) {
      await run(browser, 'http://127.0.0.1:' + server.address().port + '/', fallback);
    }
  } catch (error) {
    console.error(error);
    process.exitCode = 1;
  } finally {
    await browser?.close();
    server.close();
  }
});
