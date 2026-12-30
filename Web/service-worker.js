// Vite prepends inventory + release. Only freshly fetched, public build bytes
// can enter this cache. Never forward the caller's request headers or cookies.
const root = self.registration.scope
const prefix = `pangrupa-static:${root}:`
const version = prefix + release
const assets = new Map(
  Object.entries(inventory).map(([path, hash]) => [new URL(path, root).href, hash]),
)
const engine = (url) => /\/(cad\.worker-[^/]+\.js|[^/]+\.wasm)$/.test(url)

async function load(cache, url, installing = false) {
  const response = await fetch(url, {
    credentials: 'omit',
    cache: 'no-store',
    redirect: 'error',
    mode: 'same-origin',
    integrity: assets.get(url),
  })
  if (
    response.status !== 200 ||
    /\b(private|no-store)\b/i.test(response.headers.get('cache-control')) ||
    (url.endsWith('.wasm') &&
      response.headers.get('content-type')?.split(';')[0] !== 'application/wasm')
  )
    throw Error('Invalid static response')
  // Cache pressure must not prevent using an otherwise valid online build.
  try {
    await cache.put(url, response.clone())
  } catch (error) {
    if (installing) throw error
  }
  return response
}

async function install() {
  const cache = await caches.open(version)
  // On upgrades preserve offline CAD access for users who already loaded it.
  // A chat-only installation never requests the engine.
  const prior = (await caches.keys()).filter((key) => key.startsWith(prefix) && key !== version)
  let withEngine = false
  for (const key of prior) {
    const old = await caches.open(key)
    if ((await old.keys()).some((request) => engine(request.url))) withEngine = true
  }
  const urls = [...assets.keys()].filter((url) => withEngine || !engine(url))
  try {
    await Promise.all(urls.map((url) => load(cache, url, true)))
  } catch (error) {
    await caches.delete(version)
    throw error
  }
}

self.addEventListener('install', (event) => event.waitUntil(install()))
// No skipWaiting: the active tab and its workers keep their exact release.
self.addEventListener('activate', (event) => {
  event.waitUntil(
    (async () => {
      for (const key of await caches.keys()) {
        if (key.startsWith(prefix) && key !== version) await caches.delete(key)
      }
      await self.clients.claim()
    })(),
  )
})

self.addEventListener('fetch', (event) => {
  const request = event.request
  if (
    request.method !== 'GET' ||
    request.headers.has('Authorization') ||
    request.headers.has('Range')
  )
    return
  // A navigation may include the hash route. Keep query strings significant.
  const [path] = request.url.split('#')
  const url = path === root ? new URL('index.html', root).href : path
  if (!assets.has(url)) return
  event.respondWith(
    (async () => {
      const cache = await caches.open(version)
      return (await cache.match(url)) ?? load(cache, url)
    })(),
  )
})
