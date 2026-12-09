// MüzikLab hizmet çalışanı (F5 push + F7 PWA). Prod'da sayfa açılınca kaydedilir (src/app/pwa.js), push açılınca da (social.js).
// fetch: YALNIZ iki şeye karışır. (1) Sayfa gezintisi: ağ önce, ağ yoksa son kaydedilen kabuk (çevrimdışı açılış).
// (2) /assets/* (Vite'ın adı karmalı, değişmez dosyaları): önbellek önce. /api, WebSocket, Range (ses) ve büyük model/wasm dosyalarına dokunmaz.
const V = "ml-v2", SHELL = V + "-shell", ASSETS = V + "-assets";
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (e) => e.waitUntil((async () => {
  // yalnız eski sürümün kabuk/varlık önbellekleri (ml-vN-shell / ml-vN-assets). Model (sesim-models-v1, transformers-cache)
  // ve F8 indirilenleri (ml-dl-v1) ASLA silinmez.
  for (const k of await caches.keys()) if (/^ml-v\d+-(shell|assets)$/.test(k) && !k.startsWith(V + "-")) await caches.delete(k);
  await self.clients.claim();
})()));
self.addEventListener("fetch", (e) => {
  const r = e.request;
  if (r.method !== "GET" || r.headers.has("range")) return;
  const u = new URL(r.url);
  if (u.origin !== location.origin || u.pathname.startsWith("/api/")) return;
  if (r.mode === "navigate") {
    e.respondWith((async () => {
      try {
        const res = await fetch(r);
        if (res.ok && (res.headers.get("content-type") || "").includes("text/html")) { const c = await caches.open(SHELL); c.put("/", res.clone()); }
        return res;
      } catch {
        return (await caches.match("/", { cacheName: SHELL })) || new Response("<!doctype html><meta charset=utf-8><title>MüzikLab</title><body style='background:#070605;color:#f6f1ea;font-family:sans-serif;padding:24px'>Bağlantı yok. İnternetini kontrol edip yeniden dene.", { status: 503, headers: { "content-type": "text/html; charset=utf-8" } });
      }
    })());
    return;
  }
  if (u.pathname.startsWith("/assets/") && !/\.(wasm|onnx|bin|data)$/i.test(u.pathname)) {
    e.respondWith((async () => {
      const hit = await caches.match(r, { cacheName: ASSETS });
      if (hit) return hit;
      const res = await fetch(r);
      if (res.ok && res.status === 200) { const c = await caches.open(ASSETS); c.put(r, res.clone()); }
      return res;
    })());
  }
});
self.addEventListener("push", (e) => {
  e.waitUntil((async () => {
    let title = "MüzikLab", body = "Yeni bir bildirimin var", url = "/guncellemeler";
    try {
      const [c, n] = await Promise.all([fetch("/api/social/counts", { credentials: "include" }).then((r) => r.json()), fetch("/api/social/notif?latest=1", { credentials: "include" }).then((r) => r.json())]);
      const last = n.items?.[0];
      if (c.msg > 0 && !(last && !last.read && Date.now() / 1000 - last.at < 60)) { title = "Yeni mesaj"; body = c.msg === 1 ? "Okunmamış 1 mesajın var" : `Okunmamış ${c.msg} mesajın var`; url = "/mesajlar"; }
      else if (last) { title = last.payload?.title || title; body = last.payload?.text || body; url = last.payload?.link || url; }
    } catch {}
    await self.registration.showNotification(title, { body, icon: "/icon-192.png", badge: "/favicon-32.png", tag: "ml", renotify: true, data: { url } });
  })());
});
self.addEventListener("notificationclick", (e) => {
  e.notification.close();
  const url = e.notification.data?.url || "/";
  e.waitUntil((async () => {
    const all = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
    for (const c of all) if ("focus" in c) { await c.focus(); c.navigate?.(url); return; }
    await self.clients.openWindow(url);
  })());
});
