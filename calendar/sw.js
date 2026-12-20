/* 오프라인에서도 화면은 뜨게: 앱 파일은 캐시에서, 일정 데이터는 늘 네트워크 먼저(앱이 localStorage 에 따로 보관) */
var CACHE = 'tfcal-v3';
var FILES = ['./', 'index.html', 'style.css', 'app.js', 'domino.js', 'holidays.js', 'vendor/qrcode.js', 'manifest.webmanifest', 'icons/icon-192.png', 'icons/icon-512.png', 'fonts/PretendardVariable.woff2', 'icons/logo.png'];
self.addEventListener('install', function (e) { e.waitUntil(caches.open(CACHE).then(function (c) { return c.addAll(FILES); })); self.skipWaiting(); });
self.addEventListener('activate', function (e) {
  e.waitUntil(caches.keys().then(function (ks) { return Promise.all(ks.filter(function (k) { return k !== CACHE; }).map(function (k) { return caches.delete(k); })); }));
  self.clients.claim();
});
self.addEventListener('fetch', function (e) {
  var u = new URL(e.request.url);
  if (e.request.method !== 'GET' || u.origin !== location.origin || /\.json$/.test(u.pathname)) return;   // 데이터·다른 서버는 건드리지 않는다
  e.respondWith(fetch(e.request).then(function (r) {
    var copy = r.clone(); caches.open(CACHE).then(function (c) { c.put(e.request, copy); }); return r;
  }).catch(function () { return caches.match(e.request); }));
});
