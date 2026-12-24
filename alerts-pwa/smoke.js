import { chromium } from 'playwright'
import fs from 'node:fs'
import assert from 'node:assert/strict'

const port = Number(process.env.TEST_PORT || 18743)
if (!Number.isInteger(port) || port < 1 || port > 65535)
  throw Error('Invalid port')
const origin = 'http://localhost:' + port
const { PAIR } = JSON.parse(fs.readFileSync('.dev.vars.json'))
const browser = await chromium.launch({ channel: 'chrome', headless: true })
const iphone =
  'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 Safari/604.1'
const android =
  'Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36 Chrome/135.0.0.0 Mobile Safari/537.36'
try {
  const other = await browser.newPage({ userAgent: android })
  await other.goto(origin)
  await other.waitForSelector('#unsupported')
  assert.equal(await other.isVisible('#pair'), false)
  assert.equal(await other.locator('link[rel=manifest]').count(), 0)
  assert.equal(
    await other.evaluate(
      async () => (await navigator.serviceWorker.getRegistrations()).length,
    ),
    0,
  )
  const post = (page, path, data = {}) =>
    page.request.post(origin + path, { headers: { Origin: origin }, data })
  assert.equal((await post(other, '/pair', { code: PAIR })).status(), 403)
  console.log('Android blocked before pairing and service worker registration')

  const ios = await browser.newPage({
    userAgent: iphone,
    viewport: { width: 390, height: 844 },
  })
  await ios.goto(origin)
  await ios.waitForSelector('#install')
  assert.equal(await ios.locator('link[rel=manifest]').count(), 1)
  await ios.addInitScript(() =>
    Object.defineProperty(navigator, 'standalone', { value: true }),
  )
  await ios.reload()
  await ios.fill('#code', PAIR)
  await ios.click('#pair button')
  await ios.waitForSelector('#dash')
  assert(await ios.evaluate(() => document.body.scrollWidth <= innerWidth))
  const subscribe = (endpoint) =>
    post(ios, '/subscribe', {
      sub: { endpoint, keys: { p256dh: 'A'.repeat(87), auth: 'B'.repeat(22) } },
    })
  for (const endpoint of [
    'https://fcm.googleapis.com/fcm/send/fixture',
    'https://updates.push.services.mozilla.com/fixture',
    'https://web.push.apple.com.example.org/fixture',
  ]) {
    assert.equal((await subscribe(endpoint)).status(), 400)
  }
  assert.equal(
    (await subscribe('https://web.push.apple.com/fixture')).status(),
    200,
  )
  assert.equal((await post(ios, '/off')).status(), 200)
  console.log(
    'Simulated iPhone setup and Apple-only subscription filtering passed. No push was sent.',
  )
} finally {
  await browser.close()
}
