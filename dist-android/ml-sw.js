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
// çocuk modu (src/app/kids.js postMessage): bayrak Cache Storage'da kalıcı (çalışan yeniden başlasa da)
const KIDS_KEY = "/__ml-kids";
self.addEventListener("message", (e) => {
  if (e.data?.type !== "ml-kids") return;
  e.waitUntil?.(caches.open("ml-flags").then((c) => (e.data.on ? c.put(KIDS_KEY, new Response("1")) : c.delete(KIDS_KEY))));
});
const kidsMode = () => caches.open("ml-flags").then((c) => c.match(KIDS_KEY)).then((r) => !!r).catch(() => false);
// arayüz dili (src/app/i18n.js postMessage "ml-lang"): bildirim metinleri bu dilde; sunucu metni Türkçe olduğundan en/de'de türe göre genel metin
const LANG_KEY = "/__ml-lang";
self.addEventListener("message", (e) => {
  if (e.data?.type !== "ml-lang") return;
  e.waitUntil?.(caches.open("ml-flags").then((c) => c.put(LANG_KEY, new Response(String(e.data.lang || "tr")))));
});
const uiLang = () => caches.open("ml-flags").then((c) => c.match(LANG_KEY)).then((r) => (r ? r.text() : "tr")).catch(() => "tr");
const SW_T = {
  tr: { def: "Yeni bir bildirimin var", kids: "Yeni şarkılar seni bekliyor", msgT: "Yeni mesaj", msg1: "Okunmamış 1 mesajın var", msgN: "Okunmamış {n} mesajın var" },
  en: { def: "You have a new notification", kids: "New songs are waiting for you", msgT: "New message", msg1: "You have 1 unread message", msgN: "You have {n} unread messages",
    follow: "New follower", release: "New release from an artist you follow", invite: "You have a new invite", collab: "A shared playlist was updated", message: "New message" },
  de: { def: "Du hast eine neue Benachrichtigung", kids: "Neue Songs warten auf dich", msgT: "Neue Nachricht", msg1: "Du hast 1 ungelesene Nachricht", msgN: "Du hast {n} ungelesene Nachrichten",
    follow: "Neuer Follower", release: "Neuer Release eines Künstlers, dem du folgst", invite: "Du hast eine neue Einladung", collab: "Eine gemeinsame Playlist wurde aktualisiert", message: "Neue Nachricht" },
};
// sunucu metni (Türkçe) tr'de aynen; en/de'de türün genel metni
const nText = (L, n, fb) => (L === "tr" ? n.payload?.text || fb : SW_T[L][n.type] || SW_T[L].def);
const SOCIAL_URL = /^\/(mesajlar|arkadaslar|kullanici|jam|blend|ortak)(\/|$)/;
self.addEventListener("push", (e) => {
  e.waitUntil((async () => {
    const L = SW_T[await uiLang()] ? await uiLang() : "tr", T = SW_T[L];
    let title = "MüzikLab", body = T.def, url = "/guncellemeler";
    if (await kidsMode()) { // sunucu sosyal bildirimi bu cihaza yollamaz; yine de gelirse içerik gösterilmez
      let n = null; try { n = (await fetch("/api/social/notif?latest=1", { credentials: "include" }).then((r) => r.json())).items?.[0]; } catch {}
      const link = n?.payload?.link || "";
      if (n && !SOCIAL_URL.test(link) && n.type === "release") { title = n.payload?.title || title; body = nText(L, n, body); url = link || "/"; }
      else { title = "MüzikLab"; body = T.kids; url = "/"; }
      return self.registration.showNotification(title, { body, icon: "/icon-192.png", badge: "/favicon-32.png", tag: "ml", data: { url } });
    }
    try {
      const [c, n] = await Promise.all([fetch("/api/social/counts", { credentials: "include" }).then((r) => r.json()), fetch("/api/social/notif?latest=1", { credentials: "include" }).then((r) => r.json())]);
      const last = n.items?.[0];
      if (c.msg > 0 && !(last && !last.read && Date.now() / 1000 - last.at < 60)) { title = T.msgT; body = c.msg === 1 ? T.msg1 : T.msgN.replace("{n}", c.msg); url = "/mesajlar"; }
      else if (last) { title = last.payload?.title || title; body = nText(L, last, body); url = last.payload?.link || url; }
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
