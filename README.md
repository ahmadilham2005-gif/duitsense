<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="mobile/brand/wordmark-dark.svg">
    <img src="mobile/brand/wordmark-light.svg" width="320" alt="DuitSense">
  </picture>
</p>

<p align="center"><strong>How much can I spend today and still cover my bills until payday?</strong></p>

DuitSense is a mobile budgeting app for Android and iOS. It turns a pay cycle, available cash and upcoming commitments into a daily spending estimate in Malaysian ringgit.

[Try the demo](#try-the-demo) · [Local setup](#run-with-a-local-account) · [Architecture](#architecture) · [Development](#development) · [Creators](#creators)

## Try the demo

Install Flutter with Dart 3.14.2 or later and start an Android emulator or iPhone simulator. From the repository root, run

```sh
cd mobile
flutter pub get
flutter run
```

Choose **Explore a read-only demo** on the sign-in screen. The sample account works without an API server. Open **Home → Today** to inspect the calculation, then change a spending scenario in **Insights** to see how it affects the forecast.

The phone app requests a single landscape orientation. During device testing, enable auto-rotate and check that turning the phone upright or to the opposite side leaves the interface in place.

## Budgeting through payday

For example, with RM 900 available, RM 250 in unpaid bills, RM 100 in protected savings and a RM 50 buffer, the remaining RM 500 covers ten spending days at **RM 50 per day**. Paying the reserved bill reduces both cash and the outstanding reservation by RM 250, leaving the daily estimate unchanged.

| Tab | What to try |
| --- | --- |
| Home | Swipe between Today, Balance and Payday. Tap Today to see how the daily limit was calculated. |
| Insights | Compare income and expenses, review savings goals and simulate spending through payday without changing your balance. |
| Flow | Record expenses or additional income, review email transactions and open expense history with optional receipt photos on supported devices. |
| Bills | Schedule recurring bills and mark a payment complete. The bill reservation clears when the payment reduces your balance. |
| Profile | Manage your pay cycle, account, privacy, alerts, exports and language preferences. |

## Architecture

The [Flutter app](mobile/lib) calls a [FastAPI backend](backend/main.py) under `/api/v1`. The API handles authentication and financial operations against PostgreSQL. The shared deployment uses Supabase Postgres. Local development can use a standalone PostgreSQL database.

- [Profiling](backend/profiling) uses spending history to classify patterns as saver, balanced or impulsive with K-Means. Sparse history can leave the profile unclassified.
- [Forecasting](backend/forecasting/README.md) estimates future balances. The notification worker checks alert conditions when the app is closed. In-app alert history and push delivery are separate checks.
- [Local receipts](mobile/lib/local_receipts) keeps encrypted receipt photos on the device. A database restore cannot recover those photos.

See [financial calculations and deployment paths](docs/financial-insights.md).

## Accounts and data

Profile settings cover device lock, active sessions, language, categories and financial preferences. Use CSV for expense interchange and an encrypted `.dsbackup` for same-account recovery. **Restoring a backup replaces financial records.** Receipt photos stay on the original device.

See [account settings and recovery](docs/account-and-recovery.md) for import limits, backup contents and reset behaviour.

## Run with a local account

### iPhone simulator on macOS

Set up Flutter, Xcode with an iPhone simulator, Python 3.12 or uv, and either PostgreSQL tools or Node.js 22 with npm. Start the launcher from the repository root.

```sh
./Run-iOS.command
```

The launcher starts the API and app together. **Closing the launcher deletes the temporary database.** Use the manual setup below to keep your data between runs.

### Manual setup for Android or iOS

For an existing database, follow the [migration sequence](docs/account-and-recovery.md#upgrade-before-deploying) first.

The commands below use a POSIX shell. Windows users can also follow the [isolated QA guide](tools/local_qa/README.md). With Python 3.12 and PostgreSQL 15 or later installed and PostgreSQL running, create a local database from the repository root. Run the installer **only on a new, empty database**.

```sh
createdb duitsense_local
psql -X -d duitsense_local -f backend/database/postgres/install.sql
cd backend
python3.12 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
cp -n env.example .env
```

In `backend/.env`, set `DATABASE_URL=postgresql:///duitsense_local` and set `JWT_SECRET` to the output of `python -c 'import secrets; print(secrets.token_hex(32))'`. Set `DUITSENSE_DATA_KEY` as described in [Upgrade before deploying](docs/account-and-recovery.md#upgrade-before-deploying). Keep this file private.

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

Sign in to DuitSense and open **Flow → Review email receipts**. Check whether each match represents incoming money or a payment before saving. Android reads plain text and HTML and uses on-device OCR for images and scanned PDFs. Verify the amount and date against the original receipt.

See [Android Gmail setup](docs/ANDROID_GMAIL_SETUP.md) for the Web client ID, signing certificate and test inbox configuration. See [Android test results](docs/ANDROID_GMAIL_TEST_REPORT.md) for the integrated checks.

## Development

See the [six-minute demonstration rehearsal](docs/demo-rehearsal.md) and [isolated Android checks](tools/local_qa/README.md) before running integration tests on an emulator with an existing installation.

- **Flutter** — Run `flutter analyze` and `flutter test` from `mobile`.
- **Backend** — From `backend`, install `pytest` and `httpx`, then run `python -m pytest -q profiling/tests`. Set `PROFILE_TEST_DATABASE_URL` to a separate, disposable PostgreSQL database to include database tests.
- **Optional features** — See the [forecasting guide](backend/forecasting/README.md) and [iOS Home Screen alerts guide](alerts-pwa/README.md).

Regenerate the [logo](mobile/brand/mark.svg), wordmarks and platform icons on macOS by running `swift brand/export.swift` from `mobile`.

## Creators

**Universiti Sains Malaysia · CAT304 · Group 33**

| Creator | GitHub |
| --- | --- |
| Ahmad Ilham · Team lead | [@ahmadilham2005-gif](https://github.com/ahmadilham2005-gif) |
| Arif | [@arif065](https://github.com/arif065) |
| Ammar Syarif Azali | [@SirrCartierr](https://github.com/SirrCartierr) |
| Aiman Faris | [@aimanfaris10](https://github.com/aimanfaris10) |

In the [six-minute rehearsal](docs/demo-rehearsal.md), Ilham (team lead) covers cycle setup, daily limits and privacy. Arif demonstrates bills and expenses, Ammar explains forecasts and Insights, and Aiman covers alerts. Prepare an account with historical spending for the forecast segment.
