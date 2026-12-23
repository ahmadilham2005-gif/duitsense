# DuitSense

## Profile and settings

Tap your photo or initials at the top right of any dashboard tab. Sign out is at the bottom of Settings. Demo preferences last until you exit the demo.

| Settings | Edit profile | Privacy & security | Data management in Malay |
| --- | --- | --- | --- |
| <img src="docs/redesign/settings.png" width="220" alt="Account and financial settings"> | <img src="docs/redesign/profile.png" width="220" alt="Photo and password editor"> | <img src="docs/redesign/security.png" width="220" alt="Device lock and active sessions"> | <img src="docs/redesign/data-ms.png" width="220" alt="Pengurusan data"> |

### Accounts and privacy

- Edit your name, email, phone and occupation. Choose, replace or remove your profile photo. The API saves a square 256 px thumbnail. Enter your current password to save. Leave the new password blank to keep it.
- **Privacy & security** uses the phone’s biometric or device passcode prompt. Choose immediate locking or a delay of 1, 5 or 15 minutes after leaving the app. A cold start also locks a protected account. The default is Never.
- To enable two-factor sign-in, enter your password, add the setup key to an authenticator app, then enter its six-digit code. Keep a secure recovery copy of the setup key. There is no email recovery flow. A used code cannot be reused during its 30-second interval.
- Check session start times and revoke another session. Password changes and two-factor changes revoke other sessions. Revocation blocks subsequent API calls. It does not erase downloaded data or separately registered push installations. Offline sign-out removes the local session but server revocation requires connectivity.
- **Delete account** permanently deletes the account and associated server records, including feedback. It requires confirmation, the current password and an authenticator code when enabled. Exported copies remain outside the app.

### Financial and display preferences

- Edit the MYR pay cycle, opening balance, income, protected savings and buffer. Create or rename personal categories, choose icons and colours, archive them without deleting history, or restore them. The expense form offers a category picker and uses the selected default payment method for new manual entries.
- Pick a careful, normal or excessive spending scenario and a 7, 14, 30 or 90 day period, capped at payday. You can exclude recurring obligations or model one future income amount before payday. The amount expires on the selected date and never creates a transaction. These choices change the dashboard estimate only. The normal payday model still drives alerts and the PDF.
- Pause alerts without losing individual choices. Configure daily limit warnings, a spendable balance threshold, bill lead time and quiet hours. Optional summaries cover the previous week on Monday or previous month on the first day. A savings reminder is available the day before payday. These run on the first eligible alert check after the chosen Malaysia time, subject to quiet hours and an active cycle. Run the notification worker for checks while the app is closed.
- Choose English or Bahasa Melayu, theme, larger text, reduced motion, whole-ringgit display and spending tips. Hide amounts across dashboard tabs. Forms, exported data and operating system notifications remain separate. Display and forecast preferences are local to this device and account. Some server messages, technical errors and dynamic text remain in English.
- Feedback is stored in the server’s feedback table for the project team. No external ticket or email is sent.

### Reports, import and recovery

- Share a current-cycle PDF or copy expense CSV for all cycles. Other apps may read clipboard contents. Review email receipts on configured iOS builds.
- Import UTF-8 CSV with `Date` (YYYY-MM-DD), `MYR`, `Category` and optional `Merchant` and `Source`. The preview shows totals and a sample before confirmation. Imports accept up to 2,000 rows and 1 MB. They skip BILL rows, dates outside the current cycle through today and matching date, amount, category and merchant combinations. Identical legitimate purchases may be skipped.
- Save an encrypted **.dsbackup** file for the same account and server. It contains cycles, categories, bills, payment history, expenses and receipt fingerprints. It excludes sign-in details, profile photos, alerts and device preferences. The file limit is 12 MB. Preview the counts before replacing financial records. Restoration clears prior alert history. After a reset, open Data management from pay-cycle setup to restore.
- Clearing history removes expenses, receipt fingerprints, alerts and forecasts and marks bill payments unpaid. Resetting financial data also removes bills, personal categories and cycles. These actions keep your account. Both require typed confirmation and reauthentication.

### Upgrade before deploying

1. Back up the database. Existing PostgreSQL installations need [005_profile.sql](backend/database/postgres/005_profile.sql) followed by [006_settings.sql](backend/database/postgres/006_settings.sql). The fresh installer includes both. The app does not migrate existing databases automatically.
2. Install the updated backend requirements and set a stable, private `DUITSENSE_DATA_KEY` in addition to `JWT_SECRET`. Generate the key once with `python -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"`. Store it separately from the database and keep it out of Git. Losing it prevents decryption of existing backups and enrolled authenticator secrets. The local disposable launchers generate temporary keys that last one run.
3. Deploy the API, then run `flutter pub get` in `mobile` and rebuild the app. Sessions issued before this upgrade require a fresh login. The new authenticated routes live under `/api/v1/settings`. The existing account, budget and notification endpoints remain in use.

### Verification

Flutter analysis reported no issues. All 28 Flutter tests and 35 backend tests passed with a disposable PostgreSQL cluster. The iOS Simulator debug build succeeded. Screenshots above use synthetic data rendered in Flutter widget tests.

Coverage includes profile photos, category editing, Malay cancellation of account deletion, PDF generation, session revocation, authenticator enrollment and replay rejection, CSV deduplication, backup restoration and permanent deletion of a disposable account. Physical biometrics, native file and share dialogs, Android runtime, live Gmail and live push delivery still need device verification.

## Startup and liquid glass panels

| Launch preview | Sign-in | Home |
| --- | --- | --- |
| <img src="docs/redesign/startup.gif" width="245" alt="Animated mint and indigo rings around the DS logo"> | <img src="docs/redesign/login.png" width="245" alt="Translucent sign-in panel"> | <img src="docs/redesign/home.png" width="245" alt="Daily allowance and glass forecast panels"> |

The DS rings animate while the app initializes. On a fast launch the intro lasts about 1.15 seconds. If account restoration takes longer, the screen continues to show activity until the account, sign-in or recovery screen is ready.

- Refreshing and signing out use the full-screen animation. Smaller rings show progress during authentication, pay-cycle saves, expense and bill entry, payment recording, receipt processing and notification settings or history requests.
- Reduced motion skips the timed intro and keeps the rings still. High contrast replaces translucent panels with opaque surfaces.
- The shared [Flutter components](mobile/lib/glass.dart) draw the rings and apply clipped background blur. The looping preview uses Flutter test frames. Actual wait times depend on the device and network.

## Dashboard and visual identity

DuitSense shows how much you can spend each day until payday, after accounting for bills, protected savings and your buffer. Choose **Explore a read-only demo** on the sign-in screen to try the five tabs without creating an account.

| Previous Home | Wide layout | Insights in dark mode |
| --- | --- | --- |
| <img src="docs/redesign/before-home.png" width="260" alt="Previous daily limit and spending chart"> | <img src="docs/redesign/wide.png" width="340" alt="Dark layout with sidebar"> | <img src="docs/redesign/insights.png" width="260" alt="Weekly bars and selected Food category"> |

[Previous sign-in](docs/redesign/before-login.png) · [Updated sign-in](docs/redesign/login.png) · [Wide layout](docs/redesign/wide.png)

- Tap the eye to hide amounts on Home. This also hides financial summaries on the other tabs. Signed-in users can add expenses and bills directly from Home.
- Open Expenses or Insights and tap a category or chart segment to view its total. Tap again to return to the cycle total.
- The app follows the system appearance. At 950 logical pixels and above, a collapsible sidebar replaces the bottom navigation.
- Forecasts use the existing server response. The demo has no forecast, so the screenshots show the unavailable state. All screenshots use sample data rendered in Flutter widget tests.

### Brand assets

The [DS mark](mobile/brand/mark.svg) supplies the Flutter logo, Android, iOS, macOS and web icons, [transparent symbol](mobile/brand/symbol.svg) and wordmarks for [light](mobile/brand/wordmark-light.svg) and [dark](mobile/brand/wordmark-dark.svg) surfaces. After editing the mark, run `swift brand/export.swift` from `mobile` on macOS and commit the generated assets together. Rebuild each target to pick up icon changes.

### Redesign verification

From `mobile`, run `flutter pub get`, `flutter analyze`, `flutter test` and, on macOS with Xcode, `flutter build ios --simulator`.

In the earlier dashboard-only run, all 21 tests passed and analysis reported no issues. Coverage includes authentication, offline recovery, pay-cycle editing, forecast scenarios, expense entry, alerts, receipt review, Home visibility and wide-screen category selection. The loading tests check delayed startup, reduced motion, high contrast and animation cleanup. The iOS simulator build succeeded. Android runtime, physical devices, live Gmail, push delivery and production API access were not tested in this pass.

## Version 1.0.2+3 · Android setup and test results

DuitSense targets Android and iOS. The API client trims trailing slashes and rejects base URLs with user info, a query or a fragment. Android now skips the Google Services plugin when its local configuration is absent. It uses the DuitSense label, disables Android app backup, and denies cleartext traffic in release. The offline error screen scrolls within the safe area so Retry and Sign out stay accessible in short landscape windows.

Android alerts have a high-importance channel, a monochrome icon and a teal accent. A matching foreground message offers **View** without showing financial details. The app checks the recipient before opening Alerts and cancels foreground listening on sign-out. Background delivery uses the notification payload from the server. Device settings control sound and visibility.

### Run Android

The Windows emulator run used Flutter 3.50.2, Dart 3.14.2 and JDK 25. The original build configuration used Flutter 3.50.4 with Dart 3.14.4, JDK 21 (Java and Kotlin target 17), Android SDK platforms 34, 35 and 36, build tools 36.0.0, platform tools and NDK 28.2.13676358. The Flutter defaults here target API 36 and support API 24 and later. Keep the included Gradle 9.5.0 wrapper settings, AGP 9.3.1 and Kotlin 2.4.20. Install the components in Android Studio and review SDK licences with `flutter doctor --android-licenses`.

Start the [local PostgreSQL and FastAPI setup](#start-the-api-for-real-accounts) below using a fresh disposable database. Keep the server on loopback. In Device Manager create and boot a virtual phone (tested on Android 17, API 37). Choose an image with Google Play services for Firebase. For a USB phone, enable USB debugging, authorize your computer and select its ID from `adb devices`. Set EMULATOR_ID or PHONE_ID to the identifier from `flutter devices`. Run the commands for one target from the repository root.

```sh
cd mobile
flutter doctor -v
flutter clean
flutter pub get
flutter devices
flutter run -d "$EMULATOR_ID" --dart-define=DUITSENSE_API_URL=http://10.0.2.2:8000/api/v1
# USB phone
adb -s "$PHONE_ID" reverse tcp:8000 tcp:8000
flutter run -d "$PHONE_ID" --dart-define=DUITSENSE_API_URL=http://127.0.0.1:8000/api/v1
```

### Optional Android push

Register `com.example.duitsense` in Firebase and keep `mobile/android/app/google-services.json` local. Use an emulator with Google Play services. Android auto-registration is disabled. To enable registration, start the local API and launch a fresh debug build from `mobile` with the emulator ID shown by `flutter devices`.

```powershell
flutter run -d emulator-5554 --dart-define=DUITSENSE_API_URL=http://10.0.2.2:8000/api/v1 --dart-define=DUITSENSE_PUSH=true
```

Sign in, complete the pay cycle and allow notifications. Look for **Push registration saved by DuitSense.** in the Flutter terminal. This confirms the backend accepted the installation ID. If registration fails, check permissions and refresh Home to retry.

For live delivery, follow the [Firebase QA instructions](tools/local_qa/README.md#optional-live-android-push-check). The default QA server disables sending. With approved credentials for the matching project, run `python tools/local_qa/runner.py serve --firebase` from the repository root instead. Keep the service account key on the server only. Each runner launch creates a fresh disposable database.

Verify a Firebase console message independently from a backend-generated alert. For the latter check device registration, Alerts history and tap routing for the signed-in account. Test background, locked, terminated and offline states, permission denial, refresh, restart, logout and account switching. Keep service credentials and signing files outside Git.

### Builds and checks

From mobile, set DUITSENSE_API_URL to your approved HTTPS endpoint ending in /api/v1 with no trailing slash. Release currently uses the existing debug signing key. Configure a private upload key before Play distribution.

```sh
flutter analyze
flutter test
flutter build apk --debug
flutter build apk --release --dart-define="DUITSENSE_API_URL=${DUITSENSE_API_URL:?Set the HTTPS API base first}"
flutter build appbundle --release --dart-define="DUITSENSE_API_URL=${DUITSENSE_API_URL:?Set the HTTPS API base first}"
```

Run the PostgreSQL tests below with PROFILE_TEST_DATABASE_URL pointing only to a disposable local database. Run `python -m pytest -q` from backend for the full suite.

### Android verification · 24 December 2026 (MYT)

| Check | Result | Evidence |
| --- | --- | --- |
| Debug APK | PASS | Built, installed and launched on Android 17 (API 37), x86_64 emulator, Windows 11. |
| Android integration journey | PASS | Registration, pay-cycle setup, rent payment, Food expense, Insights and Alerts navigation, logout and re-login passed against local FastAPI and PostgreSQL 18.6. The test now selects Home before verifying the displayed limit. |
| Flutter checks | PASS | Clean analysis and 17 tests passed before the Firebase changes. |
| Backend | PASS | 29 tests passed with simulated Firebase sending, including device targeting and unlinking. |
| Firebase registration | PASS | A separate push-enabled run confirmed backend device registration on commit [6475ff5](https://github.com/ahmadilham2005-gif/duitsense/commit/6475ff5). |
| Live notifications | BLOCKED | Server credentials were unavailable. Foreground delivery, background delivery, tap routing and logout behaviour still need a live test. |
| Release APK and app bundle | BLOCKED | Awaiting an approved HTTPS API endpoint. Physical Android hardware and production signing remain untested. |

**Budget regression.** With RM590 opening cash, RM100 protected, 19 days left and a 5% buffer, the daily limit started at RM24.50. Reserving RM50 rent reduced it to RM22.00. Paying rent kept it at RM22.00. After RM2 Food, the dashboard showed a RM21.90 limit. The model retained RM538 cash and RM19.90 left today after re-login.

**Cleanup warning.** ADB reported `DELETE_FAILED_INTERNAL_ERROR` during teardown after the assertions passed. The uninstall command targeted `com.example.duitsense` while the QA build uses `com.example.duitsense.localqa`. Cleanup remains unverified.

See [local QA](tools/local_qa/README.md) for the isolated backend and emulator commands. The automated Android journey runs without live push. Android Gmail import and expense edit/delete remain unimplemented. Synthetic receipt redaction, CSV dry run and offline budget sample checks passed in the earlier run.

## Version 1.0.1+2 · iOS and backend

Verified with Flutter 3.50.3, Dart 3.14.3, Xcode 27.3, iOS 27.3 Simulator, Python 3.12 and disposable PostgreSQL 17.12. Flutter analysis, 9 Flutter tests, 23 backend tests, the simulator build and unsigned release build passed.

- The API and tests start without Firebase credentials. The new PostgreSQL installer supports a blank local database.
- Home, alert checks and the SQL view use the same spending rules, including overdue commitments, bill payments, the buffer and whole-sen rounding. The alert check calculates the current forecast from live cycle inputs.
- Alerts shows saved history, preferences and Malaysia-time quiet hours. The app checks on dashboard load, after a successful save and refresh, on resume and when opening Alerts. Urgent alerts can still arrive during quiet hours.
- iOS follows system appearance. At accessibility sizes, the seven-day chart switches to labeled horizontal bars.
- Push delivery requires private configuration and device verification. The receipt scripts support research datasets. Optional iOS Gmail review is described below.

### iOS Simulator

Start the local API below, then run these commands from the repository root on macOS with Xcode and a booted simulator. Replace `SIMULATOR_ID` with the device ID from `flutter devices`.

```sh
cd mobile
flutter pub get
flutter devices
flutter run -d "SIMULATOR_ID" --dart-define=DUITSENSE_API_URL=http://127.0.0.1:8000/api/v1
```

Use a reachable HTTPS address for a signed device build. The simulator's loopback address points to the Mac.

DuitSense helps students plan spending until payday. The **User Profiling and Dashboarding** module connects the Flutter app to FastAPI and Supabase PostgreSQL. Start with the read-only demo or sign in to use a real pay cycle.

[Mobile source](mobile/lib) · [Profiling API](backend/profiling) · [K-Means notebook](backend/profiling/spending_profiles.ipynb) · [Teammate prompt](backend/profiling/HANDOFF.md)

## Run locally on an iPhone Simulator

On macOS, open Xcode once and install an iOS runtime under Settings → Components. Create an iPhone in Devices and Simulators. Confirm that `xcrun simctl list devices available` lists it. Install Flutter, Python 3.12 or uv, and native PostgreSQL tools or Node.js 22 with npm. From the repository root run:

```sh
./Run-iOS.command
```

This boots an available iPhone, starts a new private Unix-socket database and launches Flutter with the correct loopback API address. The script prefers native PostgreSQL and prints a notice when using the PGlite WASM fallback. Only use disposable accounts. Quitting the launcher discards the local database. Use `./Run-iOS.command --server-only` for API testing without Xcode. A physical phone requires separate signing and a reachable test server with trusted HTTPS.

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

Use Python 3.12 and PostgreSQL 15 or newer. Create a fresh local database with your PostgreSQL owner account. Run the installer only on an empty database. It creates the account, cycle, budget, profiling, view and notification objects without requiring Supabase roles.

```sh
createdb duitsense_local
psql -X -d duitsense_local -f backend/database/postgres/install.sql
cd backend
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
export DATABASE_URL=postgresql:///duitsense_local
export JWT_SECRET="$(python -c 'import secrets; print(secrets.token_hex(32))')"
python -m uvicorn main:app --reload --port 8000
```

The example generates a temporary signing secret. For persistent sessions, keep a stable private secret on the server. Windows PowerShell uses `.\.venv\Scripts\Activate.ps1`. Set `DATABASE_URL`, `JWT_SECRET` and `DUITSENSE_DATA_KEY` through the environment or an untracked `backend/.env`. [Interactive API docs](http://127.0.0.1:8000/docs) are available locally.

The app uses the existing FastAPI register, login and `/auth/me` routes. The Flutter client stores the bearer token and optional push installation ID in platform secure storage and clears it on sign-out or session expiry. New accounts and expired cycles go to setup. A returning user with a current cycle opens Home. Use the menu on Home to **Edit pay cycle** or **Start new pay cycle**. Edits preserve the cycle ID, start date and expense links. Starting a new cycle archives the previous one.

### Database prerequisites

For an existing installation, back up the database and review the migrations on a copy first. The API uses a trusted backend owner role. Verify the six singular tables and apply [profiling](backend/profiling/user_profile.sql) if missing, then [budget](backend/budget/setup.sql), [view 001](backend/database/postgres/001_safe_daily_limit_view.sql) and [notifications 002](backend/database/postgres/002_notifications_forecasts.sql) in order. Migration 002 preserves existing records and stops on incompatible UUID account columns. Existing numeric installations also need 002 for the device table. Apply [004](backend/database/postgres/004_import.sql) for receipt imports, followed by [005](backend/database/postgres/005_profile.sql) and [006](backend/database/postgres/006_settings.sql) for profiles, sessions and settings. The API performs no startup migrations.

The current login and pay-cycle routes use numeric `app_user.user_id` and `pay_cycle.cycle_id`. The older `docs/schema.sql` describes a separate UUID design. The plural `users`, `pay_cycles`, `spending_profiles` and `forecasts` tables also use different foreign keys. Never match those systems by assuming their IDs coincide. The [test fixture](backend/profiling/tests/schema.sql) is for a disposable test schema only.

## What the dashboard measures

The opening balance already includes income. Subtract recorded expenses once, reserve savings and unpaid active bill payments due before payday, including overdue amounts, and apply the safety buffer to the non-negative remainder. Divide by the number of days left and round down to whole sen. For RM400 with RM50 protected, a 10% buffer, no bills and 10 days left, the daily limit is **RM31.50**. Today's spending already affects the balance. All dates follow Malaysia time.

Home shows the current plan and a seven-day chart. Expenses shows category totals for the active cycle. Bills lists upcoming unpaid payments. Alerts shows generated history alongside local cycle reminders. Signed-in users can record expenses and schedule or pay bills. The demo remains read-only. Push delivery is separate.

## Budgeting module

### Budget example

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

The app uses `/api/v1/notifications/{user_id}` with the existing bearer session. Legacy `/notifications/{user_id}` routes also require the matching signed-in account. GET returns the latest 50 alerts. POST `/check` evaluates spending, bill dates, projected shortfall and unusually large purchases. GET and PUT `/prefs` read and change alert types and quiet hours. PUT and DELETE `/devices` link and unlink the current Firebase installation. Legacy token uploads remain available at POST `/fcm-token`.

To check accounts when the app is closed, run `python -m notifications.run_checks` periodically from `backend` with the same server environment. Configure this in your scheduler, for example every 15 minutes. Checks serialize on the account row and store at most one alert per type per Malaysia calendar day.

#### Optional iPhone push delivery

1. The test target uses `com.sirrcartierr.duitsense.test`. Use an Apple team and a push-enabled bundle ID that matches the Firebase iOS app. Configure APNs in Firebase and use the correct provisioning profile. The Runner target includes the push entitlement.
2. Place the private client configuration at `mobile/ios/Runner/GoogleService-Info.plist`. Xcode copies it during the build. Add `--dart-define=DUITSENSE_PUSH=true` alongside the HTTPS API URL. Keep all credentials outside version control.
3. Install the server service-account file at `backend/firebase-key.json` or set `FIREBASE_KEY_PATH` to its private path. Firebase Admin 7.8+ supports installation ID delivery. Sign in and grant permission on the test iPhone.
4. Verify registration, foreground, background, closed and locked delivery, tap-to-Alerts, refresh and account switching. Verify console delivery separately from messages generated by the backend. Simulator checks cover the in-app history. Physical APNs delivery requires a connected device and the private project configuration.

#### iOS receipt review

For iOS receipt review, enable Gmail API for a dedicated test OAuth client. Create an ignored `mobile/ios/Flutter/DuitSense.local.xcconfig` with separate `GMAIL_CLIENT_ID = <iOS client ID>` and `GMAIL_REVERSED_ID = <reversed client ID>` lines. Use an iOS client matching the bundle ID. Invite only dedicated test accounts in Google Auth Platform → Audience. Confirm the selected inbox before granting read-only access. In Expenses select **Review email receipts**. Read-only Gmail consent allows a search for up to ten recent matching messages. Review extracted amounts before confirming. Text, HTML and the first five text-bearing PDF pages (up to 2 MB per part) are read locally. Scanned images have no OCR. The parser is heuristic. Refunds, transfers, income, unsupported currencies and ambiguous totals should be reviewed without posting a debit. Only confirmed expense fields and a per-message fingerprint are submitted. Import requires migration 004. No inbox synchronization runs in the background.

#### Private receipt research

Use a separate research database. For `tools/load_receipts.py`, apply [legacy_samples.sql](backend/budget/legacy_samples.sql) there and point the loader's `DATABASE_URL` at that database. Its CSV columns are `file,source_type,merchant,amount,txn_date,label_category,direction`. Run with `--dry-run` first. The budget research workflow below uses its own table, categories and CSV.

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
createdb duitsense_test
export PROFILE_TEST_DATABASE_URL=postgresql:///duitsense_test
python -m pytest -q profiling/tests
```

The database tests run only when `PROFILE_TEST_DATABASE_URL` points to a disposable local PostgreSQL instance. Each creates and removes an isolated test schema and exercises sign-in, cycle rollover, edits, profile persistence, user separation and the forecast contract. Never use the shared project for automated test data.
