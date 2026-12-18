// push_sw.js — Push-only Service Worker (NO fetch caching so Flutter Wasm updates immediately).

self.addEventListener('install', (event) => {
  event.waitUntil(self.skipWaiting());
});

self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim());
});

self.addEventListener('push', (event) => {
  event.waitUntil(
    (async () => {
      let data = {};
      try {
        data = event.data ? event.data.json() : {};
      } catch (_) {
        try {
          data = { body: event.data ? event.data.text() : '' };
        } catch (_) {
          data = {};
        }
      }

      const title =
        (data && data.title) || 'ICDL Attendance Reminder';
      const body =
        (data && data.body) || 'Open ICDL to check in or check out for your scheduled class.';
      const tag =
        (data && data.tag) || 'icdl-class-reminder';
      const url =
        (data && data.url) || '/';

      await self.registration.showNotification(title, {
        body,
        icon: '/icons/Icon-192.png',
        badge: '/icons/Icon-192.png',
        tag,
        renotify: true,
        requireInteraction: true,
        data: { url },
      });
    })()
  );
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const targetPath =
    (event.notification &&
      event.notification.data &&
      event.notification.data.url) ||
    '/';
  const targetUrl = new URL(targetPath, self.location.origin).href;

  event.waitUntil(
    (async () => {
      const windowClients = await self.clients.matchAll({
        type: 'window',
        includeUncontrolled: true,
      });

      for (const client of windowClients) {
        if (client.url.startsWith(self.location.origin) && 'focus' in client) {
          return client.focus();
        }
      }

      if (self.clients.openWindow) {
        return self.clients.openWindow(targetUrl);
      }
      return undefined;
    })()
  );
});
