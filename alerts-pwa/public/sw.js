const report = (key, open = false) =>
  fetch('/receipt', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ key, open }),
  }).catch(() => {})
self.addEventListener('push', (event) => {
  const data = event.data.json()
  event.waitUntil(
    self.registration
      .showNotification(
        data.kind === 'Test' ? 'DuitSense · Live test' : 'DuitSense',
        {
          body:
            data.kind === 'Test'
              ? 'Web Push reached this device. Tap to confirm.'
              : data.kind === 'Daily reminder'
                ? 'Time to check today’s spending in DuitSense.'
                : 'A spending alert is ready. Tap to review it in DuitSense Alerts.',
          icon: '/icon.png',
          data: { key: data.key },
        },
      )
      .then(() => report(data.key)),
  )
})
self.addEventListener('notificationclick', (event) => {
  event.notification.close()
  event.waitUntil(
    Promise.all([
      report(event.notification.data.key, true),
      clients
        .matchAll({ type: 'window', includeUncontrolled: true })
        .then((list) =>
          list.length ? list[0].focus() : clients.openWindow('/'),
        ),
    ]),
  )
})
