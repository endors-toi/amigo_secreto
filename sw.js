self.addEventListener("install", () => self.skipWaiting());

self.addEventListener("activate", (event) => event.waitUntil(self.clients.claim()));

self.addEventListener("push", (event) => {
  let d = {};
  try {
    d = (event.data && event.data.json()) || {};
  } catch {
    d = {};
  }
  if (typeof d !== "object") d = {};
  const hash = typeof d.url === "string" && d.url.startsWith("#") ? d.url : "";
  event.waitUntil(
    self.registration.showNotification(String(d.title || ""), {
      body: String(d.body || ""),
      tag: d.tag ? String(d.tag) : undefined,
      data: { url: new URL(hash, self.registration.scope).href },
    })
  );
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const target = (event.notification.data && event.notification.data.url) || self.registration.scope;
  event.waitUntil(
    (async () => {
      const list = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
      for (const c of list) if (c.url === target && "focus" in c) return c.focus();
      return self.clients.openWindow(target);
    })()
  );
});
