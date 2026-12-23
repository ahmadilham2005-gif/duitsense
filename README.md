# DuitSense

DuitSense helps students plan spending until payday. The **User Profiling and Dashboarding** module connects the Flutter app to FastAPI and Supabase PostgreSQL. Start with the read-only demo or sign in to use a real pay cycle.

[Mobile source](mobile/lib) · [Profiling API](backend/profiling) · [K-Means notebook](backend/profiling/spending_profiles.ipynb) · [Teammate prompt](backend/profiling/HANDOFF.md)

## Run locally on an iPhone Simulator

On macOS, open Xcode once and install an iOS runtime under Settings → Components. Create an iPhone in Devices and Simulators. Confirm that `xcrun simctl list devices available` lists it. Install Flutter, Python 3.12 or uv, and native PostgreSQL tools or Node.js 22 with npm. From the repository root run:

```sh
./Run-iOS.command
```

This boots an available iPhone, starts a new private Unix-socket database and launches Flutter with the correct loopback API address. The script prefers native PostgreSQL and prints a notice when using the PGlite WASM fallback. Only use disposable accounts. Quitting the launcher discards the local database. Use `./Run-iOS.command --server-only` for API testing without Xcode. A physical phone requires separate signing and a reachable test server with trusted HTTPS.

The [bootstrap script](backend/bootstrap_local.py) is only for empty local development databases. It uses the minimal numeric schema and local roles. Do not execute the bootstrap or legacy replacement migration 002 on a shared environment. For existing numeric installations review the updated 001 view, optional 003 research table, and additive 004 receipt ledger independently. No app startup migrations run.

## Run the app

Use Flutter 3.50.2 with Dart 3.14.2, or a compatible SDK. Start an Android emulator and run these commands from the repository root.

```sh
cd mobile
flutter pub get
flutter run
```

Choose **Explore a read-only demo** to try all five tabs without an account or database. The demo never saves changes. A failed sign-in or connection shows an error and never switches to sample data.

The Android emulator uses `http://10.0.2.2:8000/api/v1` in debug mode. For another target, supply the full API prefix with no trailing slash. Release builds require HTTPS.

```sh
flutter run --dart-define=DUITSENSE_API_URL=https://your-api.example/api/v1
```

## Start the API for real accounts

1. From the root, open a second terminal. Use Python 3.12, create a virtual environment and install the backend packages.
2. Copy `backend/env.example` to `backend/.env`. Set `DATABASE_URL` to the team's PostgreSQL connection string with SSL and set `JWT_SECRET` to an independent random secret. Generate one with `python -c "import secrets; print(secrets.token_hex(32))"`. Keep both values on the server.
3. Check the database prerequisites below. Start the server from `backend` and open [the interactive API docs](http://127.0.0.1:8000/docs).

```sh
cd backend
python -m venv .venv
# Windows PowerShell
.\.venv\Scripts\Activate.ps1
# On macOS or Linux use source .venv/bin/activate instead
python -m pip install -r requirements.txt
python -m uvicorn main:app --reload --port 8000
```

The app uses the existing FastAPI register, login and `/auth/me` routes. The Flutter client stores only the bearer token in platform secure storage and clears it on sign-out or session expiry. New accounts and expired cycles go to setup. A returning user with a current cycle opens Home. Use the menu on Home to **Edit pay cycle** or **Start new pay cycle**. Edits preserve the cycle ID, start date and expense links. Starting a new cycle archives the previous one.

### Database prerequisites

The shared Supabase project already has [the profiling table](backend/profiling/user_profile.sql). Run that migration **once** only on another Supabase environment with the existing `app_user`, `pay_cycle`, `expense`, `category`, `bill` and `bill_payment` tables. Use a trusted backend database role that can access the server-only table. Row-level security is enabled and mobile clients have no direct grants. The migration does not change the existing tables.

The current login and pay-cycle routes use numeric `app_user.user_id` and `pay_cycle.cycle_id`. The older `docs/schema.sql` describes a separate UUID design. The plural `users`, `pay_cycles`, `spending_profiles` and `forecasts` tables also use different foreign keys. Never match those systems by assuming their IDs coincide. The [test fixture](backend/profiling/tests/schema.sql) is for a disposable test schema only.

## What the dashboard measures

The opening balance already includes income. Subtract recorded expenses once, reserve savings and unpaid active bill payments due before payday, including overdue amounts, and apply the safety buffer to the non-negative remainder. Divide by the number of days left and round down to whole sen. For RM400 with RM50 protected, a 10% buffer, no bills and 10 days left, the daily limit is **RM31.50**. Today's spending already affects the balance. All dates follow Malaysia time.

Home shows the current plan and a seven-day chart. Expenses shows category totals for the active cycle. Bills lists upcoming unpaid payments. Alerts shows local reminders and signed-in notification history. Signed-in users can record expenses and schedule or pay bills. The demo remains read-only. Push delivery is separate.

## Budgeting module

### What Arif can try

1. Sign in and create a cycle with RM590 opening balance, RM100 protected, payday 19 days away and a 5% buffer. Opening balance includes income. Editing a cycle keeps its expenses. Starting a new one archives them.
2. In **Bills**, add RM50 rent due today. The API should show RM440 before the buffer. Home should show RM418 after the buffer and **RM22.00 per day**. Current cash stays RM590 until payment.
3. Tap the check icon beside rent and confirm only after paying. This records a payment. It never transfers money. Cash falls to RM540 and reserved rent falls to zero. The daily limit stays RM22. Replaying the same payment returns HTTP 409.
4. In **Expenses**, add RM2.00 under Food. Cash becomes RM538, the recalculated limit becomes RM21.90 and remaining today is RM19.90. Home counts the RM50 payment in total spending but excludes it from today's discretionary usage. Insights and the forecast inputs refresh from the same records.

### How the numbers fit together

[Budget routes](backend/budget/router.py) use the same authenticated numeric account and active cycle as [profiling](backend/profiling/router.py). Never join the PDF's plural tables to these tables by matching numeric IDs. Supabase PostgreSQL is the runtime database. The Oracle branch and UUID design are reference material only.

[Shared calculations](backend/profiling/insights.py) use integer sen. The signed before-buffer amount is current cash less savings and unpaid commitments, including overdue bills and excluding payday. Negative values set shortfall and reduce the daily allowance to zero. The existing spendable_cents field remains the buffered amount. New cycles default to 5%, existing cycles retain their setting. Divide the buffered amount by remaining Malaysia calendar days and round down. The PDF's remaining_today_cents subtracts today's non-bill expenses from that recalculated limit. This comparison never debits the ledger again.

[Scheduling](backend/budget/schedule.py) creates one occurrence per due date through the first date on or after payday. Multiple weekly payments are reserved separately. Monthly dates recover after short months. Creating or editing a cycle extends active schedules. A payment locks the account, marks one occurrence paid, advances the next due date or retires a one-off bill, and writes one BILL expense in the same transaction. The next insights read rebuilds the profile cache. Completed days include actual bill expenses in historical spending. Forecasting receives raw cash and unpaid obligations separately, without the safety buffer. The [forecasting baseline](backend/forecasting/baseline.py) runs through the profiling module when completed days contain spending.

### API under /api/v1/budget

Send the existing bearer token. Every POST needs the current cycle_id. Use decimal RM strings for amounts and YYYY-MM-DD for dates. The server derives account ownership from the session.

| Method and path | Input or result |
| --- | --- |
| GET /limit | Dashboard totals, before_buffer_cents, shortfall, non_bill_today_cents, remaining_today_cents and forecast inputs |
| GET /bills | Unpaid occurrences before payday, including bill_id, due_date, name and amount_cents |
| POST /expenses | Positive amount, category and optional expense_date in this cycle through today. Reuses a personal or shared category or creates a personal one. |
| POST /bills | Name in name, amount, due_date from today until before payday, and frequency ONCE, WEEKLY, MONTHLY or YEARLY |
| POST /bills/{bill_id}/pay | Exact due_date from the list. A stale cycle or unavailable payment returns 409. |

### Integration with notifications and receipt tools

The authenticated [notification routes](backend/notifications/router.py) use numeric account IDs at `/api/v1/notifications/{user_id}`. The original root prefix remains available with the same ownership checks. Dashboard refresh automatically requests an alert check. For background checks, schedule `python -m notifications.worker` from backend every few minutes. It evaluates active accounts with registered devices. Preferences accept paired quiet_start and quiet_end times in Malaysia time. Urgent history remains visible during quiet hours and remote delivery is suppressed.

For physical iPhone push, select a signing team for the test bundle `com.sirrcartierr.duitsense.test` and place the matching Firebase file at `mobile/ios/Runner/GoogleService-Info.plist`. The build phase checks the bundle ID and copies this ignored file. Do not also add it to Copy Bundle Resources. Enable Push Notifications for the Apple App ID and configure an APNs key in Firebase. This client uses Firebase installation ID registration. The alert check returns `push_status`. Only `accepted_by_fcm` means the provider accepted the send, and that alone cannot establish device delivery. Keep server credentials outside Git and point GOOGLE_APPLICATION_CREDENTIALS to the test service account. Firebase is optional for the local API. One device token is stored per account. Logout attempts to unregister and unlink it. Offline revocation and notification delivery require device testing.

For iOS receipt review, enable Gmail API for a dedicated test OAuth client. Create an ignored `mobile/ios/Flutter/DuitSense.local.xcconfig` with separate `GMAIL_CLIENT_ID = <iOS client ID>` and `GMAIL_REVERSED_ID = <reversed client ID>` lines. Use an iOS client matching the bundle ID. Invite only dedicated test accounts in Google Auth Platform → Audience. Confirm the selected inbox before granting read-only access. In Expenses select **Review email receipts**. Read-only Gmail consent allows a search for up to ten recent matching messages. Review extracted amounts before confirming. Text, HTML and the first five text-bearing PDF pages (up to 2 MB per part) are read locally. Scanned images have no OCR. The parser is heuristic. Refunds, transfers, income, unsupported currencies and ambiguous totals should be reviewed without posting a debit. Only confirmed expense fields and a per-message fingerprint are submitted. Import requires migration 004. No inbox synchronization runs in the background.

The team’s [receipt loader](tools/load_receipts.py) uses a different CSV format and the original `receipt_samples` table. Follow its instructions for that dataset. The optional research workflow below uses a separate schema.

### Database review and remaining work

- Review [setup.sql](backend/budget/setup.sql) in staging before deployment. It expects the existing singular tables, generated IDs for category and bill, a trusted backend owner role and the profiling migration. Confirm existing source/status constraints accept MANUAL, BILL, PAID and UNPAID. Check duplicate bill/date pairs first. The script enables RLS and removes direct client grants for the four budget tables. Confirm other clients use FastAPI before applying. Review RLS separately on the other modules. No shared database migration runs at app startup.
- Verify legacy bill amounts, frequencies and due dates before extending schedules. Unknown frequency rows retain only existing payment records. Edit tracking, cancellation and idempotency keys for expense and bill creation remain open. After a timeout, refresh before resubmitting. Test two staging accounts and compare the worked example with Arif's separate SQL function before retiring either schema.
- Keep receipts outside this public repository. In a private folder use labels.csv with columns `filename,source_type,merchant,date,amount,category,direction`, numbered files like 001.txt, YYYY-MM-DD dates, positive amounts such as 12.50, and expense or income. Use the [loader's category list](backend/budget/samples.py). Review every redaction manually. The basic pattern check cannot guarantee anonymity. Never include credentials or raw messages.
- From backend run `python -m budget.samples /private/path/receipts` for offline validation. For reviewed data only, provision [samples.sql](backend/budget/samples.sql) in a private research database, configure RESEARCH_DATABASE_URL on the server and append `--import-reviewed`. This stages rows separately from public.receipt_samples and app expenses. Existing filenames are skipped. Keep a held-out fifth of the sample set. Resolve the mapping to the team's original sample table before combining datasets.

### Review prompt for Arif

> Check this branch against the 18 December Spending Limit and Budget summary using a disposable PostgreSQL database. Compare the actual Supabase columns and grants with setup.sql. Report mismatches before applying changes. Reproduce the RM22 example, pay rent twice, add weekly bills across payday and test a second account. Compare Home, /budget/limit, /insights and /profile/forecast-inputs after each change. Confirm payment and cash are counted once. Document any differences from fn_safe_daily_limit with expected and actual sen, add regression tests, and submit fixes for review without merging or sharing personal data.

### API and forecasting handoff

All routes below require `Authorization: Bearer <token>` and start at `/api/v1`.

| Method and path | Purpose |
| --- | --- |
| `POST /profile/cycle` | Validate amounts and dates, then start one active cycle in a transaction. |
| `GET /profile/cycle/active` | Fetch the saved cycle or return 404 for a first-time user. |
| `PUT /profile/cycle/{cycle_id}` | Correct the current cycle in place. |
| `GET /insights` | Return the plan, category totals, seven-day trend, profile, bills and optional forecast. Refresh the stored classification if it changes. |
| `GET /profile/forecast-inputs` | Return the five arguments for the forecasting team's `forecast_period(**inputs)`. |

Cycle requests use decimal RM amounts in `income_amount`, `opening_balance`, `protected_savings`, a whole `buffer_pct` from 0 to 50, and ISO `start_date` and `next_payday`. The current day must fall within the cycle, excluding payday. Insights and forecast amounts use integer sen in fields ending in `_cents`.

The input contract supplies `daily_spending_cents`, `current_balance_cents`, `protected_savings_cents`, `upcoming_bills_cents` and `days_remaining`. The series contains up to 30 completed days of the current cycle in date order and fills missing dates with zeros. Today affects the balance but stays out of the historical average. The buffer applies to the spending limit only.

With spending on at least one completed day, the dashboard shows careful, normal and excessive scenarios. Otherwise `forecast` is null and the app explains why. This module never writes to the separate `forecasts` table.

### Spending profile

Insights uses a three-cluster K-Means model trained on 300 synthetic examples. The five features are mean daily spending relative to the opening daily plan, food and shopping shares, weekend share and the fraction of days above plan. The opening plan uses the opening balance less protected savings, adjusted for the buffer over the original cycle length. It stays fixed as expenses arrive. With fewer than seven completed days, fewer than three spending days or no positive plan, the app shows **Learning**. Otherwise it shows Saver, Balanced or Impulsive with a suggestion.

The synthetic silhouette score is **0.3641**. It measures separation in the training examples only. The labels have not been validated on real students. Inference uses checked-in centroids. To reproduce them, install `scikit-learn==1.10.0` in a development environment and run `python profiling/train.py` from `backend`.

## Verify changes

From `mobile`, run `flutter analyze` and `flutter test`. From `backend`, run the commands below.

```sh
python -m pip install pytest httpx
python -m pytest -q profiling/tests
```

The database test runs only when `PROFILE_TEST_DATABASE_URL` points to a disposable local PostgreSQL instance. It creates and removes an isolated test schema and exercises sign-in, cycle rollover, edits, profile persistence, user separation and the forecast contract. Never use the shared project for automated test data.
