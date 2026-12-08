// 우리집 열쇠 서비스 워커 (12-08) — 새 거래 알림(웹 푸시)만 받는다. 페이지 저장(오프라인 캐시)은 하지 않는다(늘 최신 화면).
// 알림 내용: {title, body, url, tag}. 연봉·현금은 서버에 없으므로 '내 돈 기준'은 알림을 눌러 들어온 화면에서 계산한다.
self.addEventListener("install", function () { self.skipWaiting(); });
self.addEventListener("activate", function (e) { e.waitUntil(self.clients.claim()); });

self.addEventListener("push", function (e) {
  var d = {};
  try { d = e.data ? e.data.json() : {}; } catch (err) { d = { title: "우리집 열쇠", body: e.data ? e.data.text() : "" }; }
  var title = d.title || "우리집 열쇠";
  e.waitUntil(self.registration.showNotification(title, {
    body: d.body || "찜한 단지에 새 거래가 올라왔어요",
    icon: "/icons/icon-192.png",
    badge: "/icons/icon-192.png",
    tag: d.tag || "ujk-trade",
    renotify: true,
    data: { url: d.url || "/?src=push#find" }
  }));
});

self.addEventListener("notificationclick", function (e) {
  e.notification.close();
  var url = (e.notification.data && e.notification.data.url) || "/?src=push";
  e.waitUntil(self.clients.matchAll({ type: "window", includeUncontrolled: true }).then(function (list) {
    for (var i = 0; i < list.length; i++) {
      var c = list[i];
      if (c.url.indexOf(self.registration.scope) === 0 && "focus" in c) { c.navigate(url); return c.focus(); }
    }
    return self.clients.openWindow(url);
  }));
});
