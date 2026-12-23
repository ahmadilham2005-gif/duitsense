import { chromium } from 'playwright'
import fs from 'node:fs'
import assert from 'node:assert/strict'
const port = Number(process.env.TEST_PORT || 18743)
if (!Number.isInteger(port) || port < 1 || port > 65535) throw Error('Invalid port')
const local = 'http://localhost:' + port
const origin = process.argv[2] || local
if (origin !== local && origin !== 'https://duitsense-alerts.sirrcartierr.workers.dev')
  throw Error('Unexpected origin')
const { PAIR } = JSON.parse(
  fs.readFileSync(
    origin.startsWith('https:') ? '.secrets.json' : '.dev.vars.json',
  ),
)
const ctx = await chromium.launchPersistentContext('', {
  channel: 'chrome',
  headless: true,
  ignoreDefaultArgs: ['--disable-background-networking'],
  viewport: { width: 390, height: 844 },
})
const page = ctx.pages()[0] || (await ctx.newPage())
page.setDefaultTimeout(32000)
page.on('pageerror', (e) => console.log(e.message))
try {
  await ctx.grantPermissions(['notifications'], { origin })
  await page.goto(origin)
  await page.fill('#code', PAIR)
  await page.click('#pair button')
  await page.waitForSelector('#dash')
  assert(await page.evaluate(() => document.body.scrollWidth <= innerWidth))
  console.log('Paired', origin)
  await page.click('#enable')
  await page.waitForFunction(
    () =>
      !document.querySelector('#test').hidden ||
      document.querySelector('#error').textContent,
  )
  if (await page.innerText('#error'))
    throw Error(await page.innerText('#error'))
  console.log('Subscribed')
  await page.fill('#clock', '13:47')
  await page.click('#save')
  await page.getByText('Every day at 13:47 MYT').waitFor()
  await page.reload()
  await page.getByText('Every day at 13:47 MYT').waitFor()
  await page.click('#stop')
  await page.waitForSelector('#stop', { state: 'hidden' })
  console.log('Schedule persisted and cancelled')
  await page.click('#test')
  await page.waitForFunction(
    () =>
      /Displayed|failed|Opened/i.test(
        document.querySelector('#result').textContent,
      ),
    null,
    { timeout: 60000 },
  )
  console.log(await page.innerText('#result'))
  assert.match(await page.innerText('#result'), /Displayed|Opened/)
} finally {
  if (await page.isVisible('#off')) {
    await page.click('#off')
    await page.waitForSelector('#pair')
  }
  await ctx.close()
}
