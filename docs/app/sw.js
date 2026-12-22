'use strict';
// Caches only the app's own files, so it opens offline. Network first, so an update shows on the next open.
const CACHE = 'builds-shell';

self.addEventListener('fetch', (event) => {
  const { request } = event;
  if (request.method !== 'GET' || new URL(request.url).origin !== location.origin) return;
  event.respondWith((async () => {
    const cache = await caches.open(CACHE);
    try {
      const res = await fetch(request, { cache: 'no-cache' });
      if (res.ok) await cache.put(request, res.clone());
      return res;
    } catch (e) {
      const saved = await cache.match(request);
      if (saved) return saved;
      throw e;
    }
  })());
});
