# DuitSense

DuitSense is a budgeting app for Android and iOS. It estimates how much you can spend each day until payday after accounting for expenses, upcoming bills, savings and a safety buffer. You can track spending by category, record bill payments and review budget alerts.

## Try the demo

Install Flutter and start an Android emulator or iPhone simulator. Run these commands from the repository root.

```sh
cd mobile
flutter pub get
flutter run
```

On the sign-in screen, select **Explore a read-only demo**. It uses sample data and requires no account or backend.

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

In `backend/.env`, set `DATABASE_URL=postgresql:///duitsense_local` and set `JWT_SECRET` to the output of `python -c 'import secrets; print(secrets.token_hex(32))'`. Keep this file private.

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

Sign in to DuitSense and open **Expenses → Review email receipts**. Check the receipt details before saving. Android supports email text and HTML. Android 15 and newer also read PDFs with embedded text. Image-only receipts are skipped.

See [Android Gmail setup](docs/ANDROID_GMAIL_SETUP.md) for the Web client ID, signing certificate and test inbox configuration. See [Android test results](docs/ANDROID_GMAIL_TEST_REPORT.md) for the integrated checks.

## Development

- **Flutter** — Run `flutter analyze` and `flutter test` from `mobile`.
- **Backend** — From `backend`, install `pytest` and `httpx`, then run `python -m pytest -q profiling/tests`. Set `PROFILE_TEST_DATABASE_URL` to a separate, disposable PostgreSQL database to include database tests.
- **Optional features** — See the [forecasting guide](backend/forecasting/README.md) and [iOS Home Screen alerts guide](alerts-pwa/README.md).
