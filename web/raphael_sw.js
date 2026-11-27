/*
 * RAPHAEL service worker.
 *
 * 1. Cross-origin isolation: adds COOP/COEP headers (the browser database
 *    storage uses SharedArrayBuffer), even on servers that cannot send
 *    them (e.g. `flutter run -d web-server`). Header logic adapted from
 *    coi-serviceworker v0.1.7 by Guido Zuidhof and contributors (MIT).
 * 2. Offline app: every same-origin file the app loads is cached, so RAPHAEL
 *    opens without a network after one online visit. Network first (always
 *    fresh when online), cache when offline.
 */
const APP_CACHE = 'raphael-app-v3';

self.addEventListener('install', () => self.skipWaiting());

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    for (const key of await caches.keys()) {
      if (key.startsWith('raphael-app-') && key !== APP_CACHE) await caches.delete(key);
      // Old speech cache layout (single entries, replaced by parts).
      if (key === 'raphael-speech-v1' || key === 'raphael-models-v1') await caches.delete(key);
    }
    await self.clients.claim();
  })());
});

function isolated(response) {
  if (!response || response.status === 0) return response; // opaque
  const headers = new Headers(response.headers);
  headers.set('Cross-Origin-Embedder-Policy', 'require-corp');
  headers.set('Cross-Origin-Opener-Policy', 'same-origin');
  headers.set('Cross-Origin-Resource-Policy', 'cross-origin');
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers,
  });
}

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.cache === 'only-if-cached' && request.mode !== 'same-origin') return;
  if (request.method !== 'GET') {
    event.respondWith(fetch(request).then(isolated));
    return;
  }
  const url = new URL(request.url);
  const sameOrigin = url.origin === self.location.origin;
  // Speech files are kept by the app's own speech store; do not duplicate.
  const appFile = !url.pathname.includes('/speech/');
  if (!sameOrigin) {
    // Models and other cross-origin files: pass through, isolated.
    event.respondWith(fetch(request).then(isolated));
    return;
  }
  event.respondWith((async () => {
    try {
      const response = await fetch(request);
      // Cache complete successful responses (not partial range responses).
      if (appFile && response.ok && response.status === 200 && !request.headers.has('range')) {
        const cache = await caches.open(APP_CACHE);
        cache.put(request, response.clone()).catch(() => {});
      }
      return isolated(response);
    } catch (error) {
      const cache = await caches.open(APP_CACHE);
      const cached = (await cache.match(request)) ||
        (request.mode === 'navigate' ? await cache.match(new URL('./', self.location).href) : undefined);
      if (cached) return isolated(cached);
      throw error;
    }
  })());
});
