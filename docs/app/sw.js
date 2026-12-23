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
      // Not the page GitHub returns to after a login: its address holds the one-time code.
      if (res.ok && !new URL(request.url).search) await cache.put(request, res.clone());
      return res;
    } catch (e) {
      const saved = await cache.match(request, { ignoreSearch: true });
      if (saved) return saved;
      throw e;
    }
  })());
});
