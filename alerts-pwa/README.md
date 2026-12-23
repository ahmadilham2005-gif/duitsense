# DuitSense Alerts for iOS

[Open the hosted PWA](https://duitsense-alerts.sirrcartierr.workers.dev/)

This companion runs on Cloudflare Workers with a SQLite-backed Durable Object. It accepts Apple Web Push subscriptions only. Android users continue using the native app. The web interface checks for iOS or iPadOS before pairing. The Worker rejects Android pairing requests and skips non-Apple subscriptions during delivery. Browser detection is a compatibility check, not hardware attestation. It does not require a running Mac, the Flutter app, a Firebase key or an Apple developer membership. Free-tier quotas apply. Deployment is separate from merging changes into GitHub.

## Install and verify

1. On iOS 16.4 or later, open the hosted link in Safari. Choose **Share → Add to Home Screen** and keep **Open as Web App** enabled if shown.
2. Open the new icon. Obtain the private pairing code from the deployment owner, enter it, then choose **Enable notifications** and **Allow**. A previous temporary tunnel installation has a separate subscription.
3. Select **Send test in 15 seconds**, lock the phone and tap the alert. The push provider accepting a request, the service worker displaying it and the user opening it are three separate events. Check **Recent alerts** for the latest status.
4. To receive a daily reminder, choose a time in Malaysia time and save it. Use **Cancel daily reminder** to stop it. Use **Disconnect this device** before removing the icon.

The private demo supports up to 40 device sessions, each with its own last ten events. Sessions expire after 180 days. Pair again and restore your schedule after expiry. The generic authenticated `POST /notify` hook broadcasts a fixed message to paired subscribers with a 30-second cooldown. Never use the broadcast hook for personal financial alerts.

## Spending monitor status

**Inactive pending access.** A verified account with a current pay cycle and a restricted read-only connection to the team's hosted PostgreSQL database are required. The disposable simulator database cannot supply transactions when the Mac is off. No shared database changes have been made.

Once configured and linked to one device, the monitor checks every five minutes. It uses a parameterized SELECT inside a read-only transaction. The query matches the account ID and email, limits expenses to the active cycle, reserves protected savings and unpaid bills before payday, applies the buffer and rounds down to whole sen. Paid bills reduce the balance but do not count as discretionary spending.

- The device can receive a warning at 80%, a second alert at 100% and a shortfall alert if commitments exceed the balance. Each higher level can trigger once per Malaysia calendar day. This differs from the backend's one limit alert per day.
- The monitor reads the singular `app_user`, `pay_cycle`, `expense`, `bill` and `bill_payment` tables. The hosted legacy notification preferences refer to a separate identity table. Do not join those tables by matching numeric IDs.
- Only the day and level leave the query. Push text is generic. The linked device can see the category in its history. A missing cycle or unavailable source does not generate a spending alert.

## Local development

Use Node.js 22.16 or newer, npm and Google Chrome. From the repository root run

```sh
cd alerts-pwa
npm ci
npm run setup:local
npm run dev
```

The setup command creates ignored local settings and refuses to overwrite them. Open http://localhost:18743 and use the locally generated PAIR value. Keep local settings and production credentials separate.

Run these from another terminal in `alerts-pwa`

```sh
npm test
npm run test:db
npx wrangler deploy --dry-run
```

The browser test uses isolated Chrome contexts to simulate Android and iPhone setup. It checks Apple endpoint filtering without sending a push. Verify real delivery and the daily schedule on an iPhone using the steps above. For the separate launcher test, run `python -m pytest -q tools/ios/test_launcher.py` at the repository root with backend dependencies and pytest installed. The database test needs Bash, initdb and pg_ctl on PATH. It starts a temporary socket-only PostgreSQL instance with fictional data and runs the calculation under a SELECT-only role. It does not connect to Supabase.

## Deployment owner

Use Wrangler with the intended Cloudflare account. For a separate installation, choose a distinct Worker name and subdomain. Keep the Worker name, origin, Durable Object class and migration stable for updates to an existing installation. The object generates its own VAPID keys.

Create a private, ignored `.secrets.json` containing a random eight-digit PAIR string and a separate high-entropy HOOK value. Run `npm run deploy` only for the intended deployment. Never commit these files, subscription endpoints, signing keys or database credentials.

For monitoring, provision FINANCE_DSN, FINANCE_UID, FINANCE_EMAIL and FINANCE_LINK as private Worker secrets only after confirming authorized access. The adapter expects a restricted project-specific transaction pooler connection on port 6543. See [the adapter](monitoring/spending.js) for its host and role checks. Do not substitute an owner or service-role credential. FINANCE_UID is a decimal string. FINANCE_LINK is an independent random 32-character lowercase hex code. Enter that code only on the intended paired device. Use **Stop spending alerts** to unlink it.
