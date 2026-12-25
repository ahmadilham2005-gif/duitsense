# DuitSense

DuitSense is a budgeting app for Android and iOS. It estimates how much you can spend each day until payday after accounting for expenses, upcoming bills, savings and a safety buffer. You can track spending by category, record bill payments and review budget alerts.

## Home and Insights

Swipe between Today, Balance and Payday. Use Insights to explore income versus expenses, spending routines, savings goals and forecast simulations. See [financial calculations, deployment paths and checks](docs/financial-insights.md).

## Try the demo

Install Flutter and start an Android emulator or iPhone simulator. Run these commands from the repository root.

```sh
cd mobile
flutter pub get
flutter run
```

On the sign-in screen, select **Explore a read-only demo**. It uses sample data and requires no account or backend.

## Profile and settings

Select Profile in the navigation bar or tap the avatar in the demo. Sign out is at the bottom of Settings. Demo preferences last until you exit the demo.

| Settings | Edit profile | Privacy & security | Data management in Malay |
| --- | --- | --- | --- |
| <img src="docs/redesign/settings.png" width="220" alt="Account and financial settings"> | <img src="docs/redesign/profile.png" width="220" alt="Photo and password editor"> | <img src="docs/redesign/security.png" width="220" alt="Device lock and active sessions"> | <img src="docs/redesign/data-ms.png" width="220" alt="Pengurusan data"> |

### Accounts and privacy

- Edit your name, email, phone and occupation. Choose, replace or remove your profile photo. The API saves a square 256 px thumbnail. Enter your current password to save. Leave the new password blank to keep it.
- **Privacy & security** uses the phone’s biometric or device passcode prompt. Choose immediate locking or a delay of 1, 5 or 15 minutes after leaving the app. A cold start also locks a protected account. The default is Never.
- Sign in with email and password. Device lock protects the existing session on this device. A new sign-in needs only the account credentials.
- Check session start times and revoke another session. Password changes revoke other sessions. Revocation blocks subsequent API calls. It does not erase downloaded data or separately registered push installations. Offline sign-out removes the local session but server revocation requires connectivity.
- **Delete account** permanently deletes the account and associated server records, including feedback. It requires confirmation and the current password. Exported copies remain outside the app.

### Financial and display preferences

- Edit the MYR pay cycle, opening balance, income, protected savings and buffer. Create or rename personal categories, choose icons and colours, archive them without deleting history, or restore them. The expense form offers a category picker and uses the selected default payment method for new manual entries.
- Pick a careful, normal or excessive spending scenario and a 7, 14, 30 or 90 day period, capped at payday. You can exclude recurring obligations or model one future income amount before payday. The amount expires on the selected date and never creates a transaction. These choices change the expandable scenario estimate only. The normal payday model still drives alerts and the PDF.
- Pause alerts without losing individual choices. Configure daily limit warnings, a spendable balance threshold, bill lead time and quiet hours. Optional summaries cover the previous week on Monday or previous month on the first day. A savings reminder is available the day before payday. These run on the first eligible alert check after the chosen Malaysia time, subject to quiet hours and an active cycle. Run the notification worker for checks while the app is closed.
- Choose English or Bahasa Melayu, theme, larger text, reduced motion, whole-ringgit display and spending tips. Hide amounts across dashboard tabs. Forms, exported data and operating system notifications remain separate. Display and forecast preferences are local to this device and account. Some server messages, technical errors and dynamic text remain in English.
- Feedback is stored in the server’s feedback table for the project team. No external ticket or email is sent.

### Reports, import and recovery

- Share a current-cycle PDF or copy expense CSV for all cycles. Other apps may read clipboard contents. Review email receipts on configured Android and iOS builds.
- Import UTF-8 CSV with `Date` (YYYY-MM-DD), `MYR`, `Category` and optional `Merchant` and `Source`. The preview shows totals and a sample before confirmation. Imports accept up to 2,000 rows and 1 MB. They skip BILL rows, dates outside the current cycle through today and matching date, amount, category and merchant combinations. Identical legitimate purchases may be skipped.
- Save an encrypted **.dsbackup** file for the same account and server. It contains cycles, categories, bills, payment history, expenses and receipt fingerprints. It excludes sign-in details, profile photos, alerts and device preferences. The file limit is 12 MB. Preview the counts before replacing financial records. Restoration clears prior alert history. After a reset, open Data management from pay-cycle setup to restore.
- Clearing history removes expenses, additional income, savings transactions, receipt fingerprints, alerts and forecasts and marks bill payments unpaid. Resetting financial data also removes goals, bills, personal categories and cycles. These actions keep your account. Both require typed confirmation and reauthentication.

### Upgrade before deploying

1. Stop all older API processes before changing the schema. Back up the database. Existing installations need [005_profile.sql](backend/database/postgres/005_profile.sql), [006_settings.sql](backend/database/postgres/006_settings.sql) and [007_remove_authenticator.sql](backend/database/postgres/007_remove_authenticator.sql) in order. Apply only outstanding scripts. The last script refuses to remove stored authenticator data or attempt history. If it stops, keep the previous API and review the affected accounts before proceeding. Old API versions cannot log in against the upgraded schema. After 007, apply [008_income.sql](backend/database/postgres/008_income.sql) for income and bill categories. Then apply [009_insights.sql](backend/database/postgres/009_insights.sql). Check the [deployment path](docs/financial-insights.md#deployment) for dual-account databases.
2. Install the updated backend requirements and set a stable, private `DUITSENSE_DATA_KEY` in addition to `JWT_SECRET`. Generate the key once with `python -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"`. Store it separately from the database and keep it out of Git. Losing it prevents decryption of existing backups. The local disposable launchers generate temporary keys that last one run.
3. Deploy the API, then run `flutter pub get` in `mobile` and rebuild the app. Sessions issued before this upgrade require a fresh login. The new authenticated routes live under `/api/v1/settings`. The existing account, budget and notification endpoints remain in use.

### Earlier profile and settings verification

Flutter analysis reported no issues. After integrating Android Gmail import, all 72 Flutter tests, 35 backend tests and the iOS launcher test passed. Backend tests used a disposable PostgreSQL cluster. The iOS Simulator debug build succeeded before this integration. Screenshots above use synthetic data rendered in Flutter widget tests.

Coverage includes profile photos, category editing, Malay cancellation of account deletion, PDF generation, session revocation, password login without a backup key, CSV deduplication, backup restoration and permanent deletion of a disposable account. Physical biometrics, native file and share dialogs, Android runtime, live Gmail and live push delivery still need device verification.

## Run with a local account

### iPhone simulator on macOS

Set up Flutter, Xcode with an iPhone simulator, Python 3.12 or uv, and either PostgreSQL tools or Node.js 22 with npm. Start the launcher from the repository root.

```sh
./Run-iOS.command
```

The launcher starts the API and app together. **Closing the launcher deletes the temporary database.** Use the manual setup below to keep your data between runs.

### Manual setup for Android or iOS

With Python 3.12 and PostgreSQL 15 or later installed and PostgreSQL running, create a local database from the repository root. Run the installer **only on a new, empty database**.

```sh
createdb duitsense_local
psql -X -d duitsense_local -f backend/database/postgres/install.sql
cd backend
python3.12 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
cp -n env.example .env
```

In `backend/.env`, set `DATABASE_URL=postgresql:///duitsense_local` and set `JWT_SECRET` to the output of `python -c 'import secrets; print(secrets.token_hex(32))'`. Set `DUITSENSE_DATA_KEY` as described in [Upgrade before deploying](#upgrade-before-deploying). Keep this file private.

Start the [FastAPI server](http://127.0.0.1:8000/docs) from `backend` with the virtual environment active.

```sh
python -m uvicorn main:app --reload --port 8000
```

In a second terminal, run `flutter pub get` from `mobile`, then choose the command for your device.

| Device | Launch command |
| --- | --- |
| Android emulator | `flutter run --dart-define=DUITSENSE_API_URL=http://10.0.2.2:8000/api/v1` |
| iPhone simulator | `flutter run --dart-define=DUITSENSE_API_URL=http://127.0.0.1:8000/api/v1` |

Register an account and set up your pay cycle. Release builds require an HTTPS API URL ending in `/api/v1`.

### Optional Gmail receipt import

Sign in to DuitSense and open **Expenses → Review email receipts**. Check the receipt details before saving. Android reads plain text and HTML and uses on-device OCR for images and scanned PDFs. Verify the amount, date and transaction direction before saving.

See [Android Gmail setup](docs/ANDROID_GMAIL_SETUP.md) for the Web client ID, signing certificate and test inbox configuration. See [Android test results](docs/ANDROID_GMAIL_TEST_REPORT.md) for the integrated checks.

## Development

See the [six-minute demonstration rehearsal](docs/demo-rehearsal.md) and [isolated Android checks](tools/local_qa/README.md) before running integration tests on an emulator with an existing installation.

- **Flutter** — Run `flutter analyze` and `flutter test` from `mobile`.
- **Backend** — From `backend`, install `pytest` and `httpx`, then run `python -m pytest -q profiling/tests`. Set `PROFILE_TEST_DATABASE_URL` to a separate, disposable PostgreSQL database to include database tests.
- **Optional features** — See the [forecasting guide](backend/forecasting/README.md) and [iOS Home Screen alerts guide](alerts-pwa/README.md).
