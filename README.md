# DuitSense

DuitSense helps students plan spending until payday. The **User Profiling and Dashboarding** module connects the Flutter app to FastAPI and Supabase PostgreSQL. Start with the read-only demo or sign in to use a real pay cycle.

[Mobile source](mobile/lib) · [Profiling API](backend/profiling) · [K-Means notebook](backend/profiling/spending_profiles.ipynb) · [Teammate prompt](backend/profiling/HANDOFF.md)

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

The opening balance already includes income. Subtract recorded expenses once, reserve savings and unpaid active bill payments due from today through the day before payday, and apply the safety buffer to the non-negative remainder. Divide by the number of days left and round down to whole sen. For RM400 with RM50 protected, a 10% buffer, no bills and 10 days left, the daily limit is **RM31.50**. Today's spending already affects the balance. All dates follow Malaysia time.

Home shows the current plan and a seven-day chart. Expenses shows category totals for the active cycle. Bills lists upcoming unpaid payments. Alerts shows local cycle reminders. These views read existing records. Expense entry, bill scheduling and push delivery belong to the other modules. An expense needs the signed-in user's ID and active cycle ID. A bill needs its scheduled `bill_payment` rows. Refresh after new records arrive.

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

The forecasting implementation is developed separately. If `backend/forecasting/baseline.py` is installed and there is completed spending history, the dashboard uses its careful, normal and excessive scenarios. Otherwise `forecast` is null and the app explains why. This module never writes to the separate `forecasts` table.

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
