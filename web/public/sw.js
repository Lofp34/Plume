const prefix='plume-app:'+new URL('./',self.location.href).pathname+':'
const APP=prefix+'v1'
const shell=['./','style.css','app.js','config.js','lexicon.js','lex-sync.js',
  'diction.js','format.js','microphone.js','capture-worklet.js','engine/client.js',
  'engine/worker.js','engine/storage.js','engine/assets.js','manifest.webmanifest',
  'icon-192.png','icon-512.png','apple-touch-icon.png','licences.txt']
  .map(path=>new URL(path,self.location.href).href)
self.addEventListener('install',event=>event.waitUntil((async()=>{
  const cache=await caches.open(APP)
  await cache.addAll(shell.map(url=>new Request(url,{cache:'reload'})))
  await self.skipWaiting()
})()))
self.addEventListener('activate',event=>event.waitUntil((async()=>{
  await self.clients.claim()
  for(const key of await caches.keys()) if(key.startsWith(prefix) && key!==APP) await caches.delete(key)
})()))
self.addEventListener('fetch',event=>{
  const url=new URL(event.request.url)
  if(event.request.method!=='GET'||url.origin!==self.location.origin)return
  url.search=''
  if(url.pathname.endsWith('/index.html'))url.pathname=url.pathname.slice(0,-10)
  if(!shell.includes(url.href))return
  event.respondWith((async()=>{
    try {
      const response=await (await caches.open(APP)).match(url.href)
      if(response)return response
    }catch{}
    return fetch(event.request)
  })())
})
