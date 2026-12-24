const $ = (id) => document.getElementById(id)
const ios =
  /iPhone|iPad|iPod/.test(navigator.userAgent) ||
  (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1)
const installed =
  navigator.standalone || matchMedia('(display-mode: standalone)').matches
let reg,
  key,
  paired = false

async function api(path, body = {}) {
  const r = await fetch('/' + path, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  })
  if (r.status === 401) {
    $('pair').hidden = false
    $('dash').hidden = true
    paired = false
    if (path === 'state') return
    throw Error('Check your pairing code.')
  }
  if (!r.ok)
    throw Error(
      r.status === 429
        ? 'Please wait a minute before retrying.'
        : 'Could not connect. Check your connection or device link code.',
    )
  const d = await r.json()
  if (d.removed) return
  paired = true
  $('pair').hidden = true
  $('dash').hidden = false
  key = d.publicKey
  $('history').textContent = d.history.length
    ? ''
    : 'No alerts yet. Send a test to check this device.'
  for (const e of d.history) {
    const item = document.createElement('div')
    item.textContent =
      e.kind + ' · ' + new Date(e.time).toLocaleString() + ' — ' + e.status
    $('history').append(item)
  }
  const allowed = reg && 'PushManager' in window && 'Notification' in window
  const on = !!(allowed && d.connected && Notification.permission === 'granted')
  $('enable').hidden = on
  $('enable').disabled = !allowed || Notification.permission === 'denied'
  $('test').hidden = $('schedule').hidden = !on
  $('off').hidden = !d.connected
  $('connection').textContent = on ? 'Connected' : 'One more step'
  $('detail').textContent = on
    ? 'Web Push is on for this device.'
    : 'Allow alerts to receive reminders.'
  $('plan').textContent = d.time
    ? 'Every day at ' + d.time + ' MYT'
    : 'Off. Choose a time to review your spending.'
  $('stop').hidden = !d.time
  if (!$('clock').dataset.loaded && d.time) $('clock').value = d.time
  $('clock').dataset.loaded = 'yes'
  $('finance').hidden = !on || !d.finance
  $('financeForm').hidden = d.linked
  $('unlink').hidden = !d.linked
  $('financeState').textContent = d.linked
    ? d.monitor +
      (d.checked
        ? ' · Last checked ' + new Date(d.checked).toLocaleString()
        : '')
    : 'Receive alerts at 80% and 100% of your daily spending limit, or for a budget shortfall. Only this linked device will receive them.'
  $('test').disabled = d.next > Date.now()
  $('status').textContent = !allowed
    ? 'Use a supported browser or an iPhone Home Screen app on iOS 16.4 or later.'
    : Notification.permission === 'denied'
      ? 'Allow notifications in Settings, then reopen the app.'
      : on
        ? 'Connected. Start a test, then lock your phone. The cloud sends the alert even when your Mac is off.'
        : 'Allow notifications to test delivery and set a daily reminder.'
  $('result').textContent = d.pending
    ? 'Scheduled for ' + new Date(d.pending).toLocaleTimeString()
    : d.history[0]?.status || ''
  $('error').textContent = ''
}
function run(fn) {
  Promise.resolve()
    .then(fn)
    .catch((e) => {
      $('error').textContent = e.message
    })
}
$('pair').onsubmit = (e) => {
  e.preventDefault()
  run(() => api('pair', { code: $('code').value }))
}
$('enable').onclick = () => {
  const permission = Notification.requestPermission()
  run(async () => {
    if ((await permission) !== 'granted')
      throw Error('Permission was not granted.')
    const sub =
      (await reg.pushManager.getSubscription()) ||
      (await reg.pushManager.subscribe({
        userVisibleOnly: true,
        applicationServerKey: Uint8Array.from(
          atob(key.replaceAll('-', '+').replaceAll('_', '/').padEnd(88, '=')),
          (c) => c.charCodeAt(0),
        ),
      }))
    await api('subscribe', { sub })
  })
}
$('test').onclick = () => run(() => api('test'))
$('off').onclick = () =>
  run(async () => {
    await api('off')
    try {
      await (await reg.pushManager.getSubscription())?.unsubscribe()
    } finally {
      location.reload()
    }
  })
$('save').onclick = () => {
  if ($('clock').reportValidity())
    run(() => api('daily', { time: $('clock').value }))
}
$('stop').onclick = () => run(() => api('daily', { time: '' }))
$('financeForm').onsubmit = (e) => {
  e.preventDefault()
  run(async () => {
    const code = $('privateCode').value.trim()
    $('privateCode').value = ''
    await api('link-spending', { code })
    setTimeout(() => run(() => api('state')), 10000)
  })
}
$('unlink').onclick = () => run(() => api('unlink-spending'))
if (ios) {
  const manifest = document.createElement('link')
  manifest.rel = 'manifest'
  manifest.href = '/manifest.webmanifest'
  document.head.append(manifest)
}
if (!ios) $('unsupported').hidden = false
else if (!installed) $('install').hidden = false
else
  run(async () => {
    if ('serviceWorker' in navigator) {
      await navigator.serviceWorker.register('/sw.js')
      reg = await navigator.serviceWorker.ready
    }
    await api('state')
    const update = () => {
      if (paired && !document.hidden) run(() => api('state'))
    }
    setInterval(() => {
      if (/Scheduled|Sending|Accepted/.test($('result').textContent)) update()
    }, 6000)
    document.addEventListener('visibilitychange', update)
  })
