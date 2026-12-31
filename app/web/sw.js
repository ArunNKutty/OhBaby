// Keeps a copy of the app, so it opens without a connection. The network comes
// first, so a new release shows as soon as there is one. The API is never kept.
//
// shortcut: on a very weak signal it waits for the network before using the
// copy; add a time limit if people report slow opening.
const CACHE = 'ohbaby-app';

const ours = (url) =>
  url.origin === location.origin && !/^\/(v1|__|healthz)(\/|$)/.test(url.pathname);

// keep() lets a copy be written after the answer is on its way.
async function fresh(url, key, keep) {
  const cache = await caches.open(CACHE);
  try {
    // Asks the server even when the browser holds an old copy.
    const response = await fetch(url, { cache: 'no-cache' });
    // A copy that cannot be written, on a full phone, must not lose the answer.
    if (response.status === 200) keep(cache.put(key, response.clone()).catch(() => {}));
    // A server that is restarting is as good as no connection.
    if (response.status >= 500) return (await cache.match(key)) ?? response;
    return response;
  } catch (error) {
    const kept = await cache.match(key);
    if (kept) return kept;
    throw error;
  }
}

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()));

self.addEventListener('fetch', (event) => {
  const request = event.request;
  const url = new URL(request.url);
  if (request.method !== 'GET' || !ours(url)) return;
  // Every page is the same app, and its address may carry a one-time code.
  // A file opened by itself, such as /favicon.png, is not that page.
  const page = request.mode === 'navigate' && !url.pathname.includes('.');
  const key = page ? '/' : request.url;
  event.respondWith(fresh(request.url, key, (copy) => event.waitUntil(copy)));
});

// The first visit loads its files before this worker is in charge.
self.addEventListener('message', (event) => {
  const urls = event.data.map((u) => new URL(u, location.origin)).filter(ours);
  const writes = [];
  const keep = (copy) => writes.push(copy);
  const fetches = urls.map((u) => fresh(u.href, u.pathname === '/' ? '/' : u.href, keep));
  event.waitUntil(Promise.allSettled(fetches).then(() => Promise.all(writes)));
});
