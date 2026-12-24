import { configured, evaluate, poll } from './monitoring/spending.js'
import { DurableObject } from 'cloudflare:workers'
import { buildPushHTTPRequest } from '@pushforge/builder'

const json = (data = {}, status = 200, headers = {}) =>
  Response.json(data, {
    status,
    headers: { 'cache-control': 'no-store', ...headers },
  })
const id = () => crypto.randomUUID()
const day = 86400000
const sessionLife = 180 * day
const appleOrigin = 'https://web.push.apple.com'
const appleSubscription = (sub) => sub?.endpoint?.startsWith(appleOrigin + '/')
const iosClient = (req) => {
  const ua = req.headers.get('user-agent') || ''
  // iPadOS can advertise a Macintosh user agent. The client also checks touch support.
  return !/Android/i.test(ua) && /iPhone|iPad|iPod|Macintosh/.test(ua)
}

export function nextDaily(time, now) {
  const [h, m] = time.split(':').map(Number)
  const offset = 8 * 3600000
  const today =
    Math.floor((now + offset) / day) * day - offset + (60 * h + m) * 60000
  return today > now ? today : today + day
}

export default {
  async fetch(req, env) {
    const { origin, pathname } = new URL(req.url)
    if (req.method !== 'POST') return env.ASSETS.fetch(req)
    if (pathname === '/notify') {
      if (
        !env.HOOK ||
        req.headers.get('authorization') !== 'Bearer ' + env.HOOK
      )
        return json({}, 403)
    } else if (req.headers.get('origin') !== origin) return json({}, 403)
    else if (!['/receipt', '/off'].includes(pathname) && !iosClient(req))
      return json({ error: 'iOS only' }, 403)
    if (
      req.headers.get('content-type') !== 'application/json' ||
      Number(req.headers.get('content-length') || 0) > 4096
    )
      return json({}, 400)
    return env.ALERTS.getByName('duitsense').fetch(req)
  },
}

export class Alerts extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env)
    this.db = ctx.storage
    this.financeOn = configured(env)
    ctx.blockConcurrencyWhile(async () => {
      if (this.financeOn) {
        const bytes = new TextEncoder().encode(
          JSON.stringify([
            env.FINANCE_UID,
            env.FINANCE_EMAIL,
            env.FINANCE_LINK,
          ]),
        )
        this.binding = Array.from(
          new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)),
        ).join('-')
      }
      this.devices = (await this.db.get('devices')) || {}
      this.keys = await this.db.get('keys')
      if (!this.keys) {
        const pair = await crypto.subtle.generateKey(
          { name: 'ECDSA', namedCurve: 'P-256' },
          true,
          ['sign', 'verify'],
        )
        const raw = new Uint8Array(
          await crypto.subtle.exportKey('raw', pair.publicKey),
        )
        this.keys = {
          privateJWK: await crypto.subtle.exportKey('jwk', pair.privateKey),
          publicKey: btoa(String.fromCharCode(...raw))
            .replaceAll('+', '-')
            .replaceAll('/', '_')
            .replaceAll('=', ''),
        }
        await this.db.put('keys', this.keys)
      }
    })
  }
  bound(d) {
    return !!(
      this.financeOn &&
      appleSubscription(d.sub) &&
      d.binding === this.binding
    )
  }
  async save() {
    const times = []
    for (const d of Object.values(this.devices))
      times.push(
        d.expiry,
        (appleSubscription(d.sub) && d.testAt) || Infinity,
        (appleSubscription(d.sub) && d.dailyAt) || Infinity,
        (appleSubscription(d.sub) && d.notifyAt) || Infinity,
        this.bound(d) ? d.pollAt || Infinity : Infinity,
        d.spendingAt || Infinity,
      )
    const next = Math.min(...times)
    await Promise.all([
      this.db.put('devices', this.devices),
      Number.isFinite(next) ? this.db.setAlarm(next) : this.db.deleteAlarm(),
    ])
  }
  async fetch(req) {
    const { pathname: path, origin } = new URL(req.url)
    const b = await req.json().catch(() => null)
    if (!b || JSON.stringify(b).length > 4096) return json({}, 400)
    const now = Date.now()
    if (path === '/receipt') {
      if (typeof b.key !== 'string' || !b.key) return json({}, 400)
      for (const d of Object.values(this.devices)) {
        const event = d.history.find((e) => e.key === b.key)
        if (event) {
          if (b.open || event.status !== 'Opened on device')
            event.status = b.open ? 'Opened on device' : 'Displayed on device'
          await this.save()
          return json()
        }
      }
      return json({}, 404)
    }
    if (path === '/notify') {
      let queued = 0
      for (const d of Object.values(this.devices))
        if (
          appleSubscription(d.sub) &&
          d.expiry > now &&
          !d.notifyAt &&
          now - (d.lastNotify || 0) > 30000
        ) {
          d.notifyAt = now + 1000
          d.lastNotify = now
          queued++
        }
      if (queued) await this.save()
      return json({ queued })
    }
    let token = req.headers
      .get('cookie')
      ?.match(/(?:^|; )ds=([a-f0-9-]{36})/)?.[1]
    let d = this.devices[token]
    const headers = {}
    if (path === '/pair') {
      const rate = await this.db.get('rate')
      const count = rate?.until > now ? rate.count : 0
      if (count >= 8) return json({}, 429)
      if (!this.env.PAIR || b.code !== this.env.PAIR) {
        await this.db.put('rate', {
          until: count ? rate.until : now + 60000,
          count: count + 1,
        })
        return json({}, 401)
      }
      if (!d || d.expiry <= now) {
        if (Object.keys(this.devices).length >= 40) return json({}, 429)
        token = id()
        d = this.devices[token] = {
          origin,
          expiry: now + sessionLife,
          history: [],
        }
      }
      headers['set-cookie'] =
        'ds=' +
        token +
        '; Secure; HttpOnly; SameSite=Strict; Path=/; Max-Age=' +
        sessionLife / 1000
    }
    if (!d || d.expiry <= now || d.origin !== origin) return json({}, 401)
    if (path === '/link-spending') {
      if (
        !this.financeOn ||
        !appleSubscription(d.sub) ||
        b.code !== this.env.FINANCE_LINK
      )
        return json({}, 403)
      if (
        Object.values(this.devices).some(
          (other) => other !== d && this.bound(other) && other.expiry > now,
        )
      )
        return json({}, 409)
      d.binding = this.binding
      d.pollAt = now + 1000
      d.monitor = 'Waiting for first check'
    } else if (path === '/unlink-spending') {
      for (const field of [
        'binding',
        'pollAt',
        'monitor',
        'peak',
        'spendingAt',
        'spendingKind',
        'checked',
      ])
        delete d[field]
    } else if (path === '/subscribe') {
      const s = b.sub
      let url
      try {
        url = new URL(s.endpoint)
      } catch {
        return json({}, 400)
      }
      if (
        url.origin !== appleOrigin ||
        url.username ||
        url.password ||
        !/^[-_a-zA-Z0-9]{87}$/.test(s.keys?.p256dh) ||
        !/^[-_a-zA-Z0-9]{22}$/.test(s.keys?.auth)
      )
        return json({}, 400)
      for (const [k, v] of Object.entries(this.devices))
        if (k !== token && v.sub?.endpoint === url.href) delete this.devices[k]
      d.sub = {
        endpoint: url.href,
        keys: { auth: s.keys.auth, p256dh: s.keys.p256dh },
      }
    } else if (path === '/off') {
      delete this.devices[token]
      await this.save()
      return json({ removed: true }, 200, {
        'set-cookie':
          'ds=; Secure; HttpOnly; SameSite=Strict; Path=/; Max-Age=0',
      })
    } else if (path === '/test') {
      if (!appleSubscription(d.sub)) return json({}, 409)
      if (d.next > now) return json({}, 429)
      d.testAt = now + 15000
      d.next = now + 30000
    } else if (path === '/daily') {
      if (
        !appleSubscription(d.sub) ||
        typeof b.time !== 'string' ||
        (b.time && !/^([01]\d|2[0-3]):[0-5]\d$/.test(b.time))
      )
        return json({}, 400)
      d.time = b.time
      d.dailyAt = b.time ? nextDaily(b.time, now) : null
    } else if (!['/pair', '/state'].includes(path)) return json({}, 404)
    if (path !== '/state') await this.save()
    return json(
      {
        publicKey: this.keys.publicKey,
        connected: appleSubscription(d.sub),
        next: d.next,
        time: d.time,
        finance: this.financeOn && appleSubscription(d.sub),
        linked: this.bound(d),
        monitor: this.bound(d) ? d.monitor : null,
        checked: this.bound(d) ? d.checked : null,
        pending: d.testAt,
        history: d.history.map(({ key, ...e }) => e),
      },
      200,
      headers,
    )
  }
  async alarm() {
    const now = Date.now(),
      jobs = [],
      checks = []
    for (const [token, d] of Object.entries(this.devices)) {
      if (d.expiry <= now) {
        delete this.devices[token]
        continue
      }
      if (this.bound(d) && d.pollAt && d.pollAt <= now) {
        d.pollAt = now + 300000
        checks.push([token, d])
      }
      if (!this.bound(d)) delete d.spendingAt
      for (const [field, kind] of [
        ['testAt', 'Test'],
        ['dailyAt', 'Daily reminder'],
        ['notifyAt', 'Budget alert'],
        ['spendingAt', d.spendingKind],
      ]) {
        if (!d[field] || d[field] > now) continue
        d[field] = field === 'dailyAt' ? nextDaily(d.time, now) : null
        if (!appleSubscription(d.sub)) continue
        const e = { time: now, kind, status: 'Sending', key: id() }
        d.history.unshift(e)
        d.history.length = Math.min(d.history.length, 10)
        jobs.push([d, e, d.sub])
      }
    }
    await this.save()
    for (const [d, e, sub] of jobs) {
      try {
        const { endpoint, headers, body } = await buildPushHTTPRequest({
          privateJWK: this.keys.privateJWK,
          subscription: sub,
          message: {
            payload: { key: e.key, kind: e.kind },
            adminContact: d.origin,
            options: { ttl: 600, urgency: 'high' },
          },
        })
        const r = await fetch(endpoint, {
          method: 'POST',
          headers,
          body,
          redirect: 'manual',
          signal: AbortSignal.timeout(10000),
        })
        if (e.status === 'Sending')
          e.status = r.ok
            ? 'Accepted by push service'
            : 'Delivery failed (' + r.status + ')'
        if ([404, 410].includes(r.status) && d.sub === sub) {
          d.sub = null
          d.dailyAt = null
          d.time = ''
        }
      } catch {
        if (e.status === 'Sending') e.status = 'Delivery failed'
      }
    }
    for (const [token, d] of checks) {
      try {
        const snapshot = await poll(this.env)
        if (
          this.devices[token] !== d ||
          !this.bound(d) ||
          d.expiry <= Date.now()
        )
          continue
        const decision = evaluate(d.peak, snapshot)
        d.monitor = snapshot
          ? 'Checking every 5 minutes'
          : 'No matching active cycle'
        d.checked = Date.now()
        if (decision.state) d.peak = decision.state
        if (decision.kind) {
          d.spendingKind = decision.kind
          d.spendingAt = Date.now() + 1000
        }
      } catch {
        if (this.bound(d))
          d.monitor = 'Source unavailable. Retrying in 5 minutes.'
      }
    }
    if (jobs.length || checks.length) await this.save()
  }
}
