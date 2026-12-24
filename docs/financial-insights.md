# Financial insights

## Reading the dashboard

Home starts with today's remaining non-bill allowance. Swipe between Today, Balance and Payday. Tap the card for reservations, the dynamic daily limit and settings-based scenarios. The bell opens Alerts. Profile holds account, pay-cycle and forecast settings. Pull down to refresh. The same Flutter widgets serve compact and wide layouts. Receipt import still requires a supported mobile platform.

Home status, PDF and alerts follow the normal forecast. Scenario preferences affect the expandable estimate. The interactive comparison always starts from the normal path. Its changes stay in memory. A negative payday balance indicates a potential shortfall. A positive balance below the protected amount indicates savings at risk.

The starting allowance adds today's non-bill expenses back before applying the buffer and dividing by days left. Remaining today subtracts that spending once. The live per-day limit continues to divide current spendable funds by remaining days. Paid bills reduce cash and release their reservation. Unpaid bills are reserved once and appear on their due date in the forecast.

Record extra income only if it is outside the opening balance. Monthly cash flow assigns base income to the cycle start and adds dated receipts. An opening balance is never an income event. Surplus is income less expenses. Goal contributions and withdrawals track earmarked money separately. They do not transfer cash or reserve it twice. Use protected savings in Profile to reserve money.

## Forecast evaluation

Up to 84 completed days within recorded cycles supply non-bill history. Days without purchases in those cycles count as zero. Missing records can therefore bias the result. Mark one-off purchases to keep them out of routine learning while preserving actual spending. With fewer than two matching weekdays the estimate uses up to seven recent tracked days. Otherwise it blends 80% weekday average (weekly decay 0.85) and 20% recent average. Today's prediction deducts recorded routine spending. No forecast is issued for empty history or a horizon beyond 366 days.

Daily error uses up to 28 past one-day predictions after 14 tracked days. The full-day range uses the empirical 90th percentile of absolute errors after 20 evaluations. It is descriptive and does not guarantee coverage. History confidence remains a compatibility field. The daily snapshot stores the last forecast of each date per cycle and model. Account settings and the alerts service use the same underlying plan.

Run `python backend/forecasting/compare.py` on the included synthetic ledger. Optional XGBoost 3.5.0 runs only in the comparison environment. On the last 48 dates of the 90-day fixture, fitting with earlier days only gave these results.

| Method | MAE | RMSE | WAPE |
| --- | ---: | ---: | ---: |
| Seven-day average | RM31.49 | RM45.15 | 34.6% |
| Weighted weekday | RM26.36 | RM40.94 | 29.0% |
| XGBoost | RM30.97 | RM45.46 | 34.0% |

Real-user accuracy and payday shortfall recall remain unmeasured.

## Deployment

Back up the target and inspect account ownership first. Use one path.

- Empty local PostgreSQL 15+ databases use the existing installer. It includes 007 through 009.
- Existing installations with forecasts and notifications referencing app_user and 007 already applied use `008_income.sql` then `009_insights.sql` in backend/database/postgres as owner.
- The connected dual-account Supabase database already received `duitsense_private_alerts_and_payday_insights` and `align_csv_import_and_reuse_existing_indexes`. The income compatibility update adds bill.category_name and keeps the existing income_entries ledger. Do not run the standard public upgrade there. For an equivalent legacy layout, inspect the SQL printed by `python backend/database/postgres/legacy_upgrade.py` before applying it in a single owner transaction. This renderer assumes the existing singular core, user_profile, the legacy users foreign key on public.forecasts, and the original expense source constraint.

The dual-account deployment resolves notifications, notification_preferences, notification_devices, forecasts and savings_goals from the private duitsense schema. Other tables resolve in public. Both schema ownership and the API's transaction-local search path matter. Use the trusted backend role with access to both schemas. Never ship its credentials to Flutter. Existing legacy users and public namesakes are separate. Direct anon and authenticated access to the six core tables has been removed.

Deploy the matching backend before releasing clients. Provide the same HTTPS API base including /api/v1 via DUITSENSE_API_URL on all Flutter builds. On web, serve the API through a same-origin reverse proxy. The debug default is the Android emulator host. For the iOS Simulator, use the local launcher. macOS uses the sandbox network client entitlement. Use the existing private JWT and encryption keys. Verify a test account can read /api/v1/insights, save an expense and check alerts. Refresh the app and compare balances. Roll back a client independently by reinstalling its last compatible build. Keep the migrations and the private search path when rolling back API logic. Do not restore direct grants or switch to the legacy account tables. If data recovery is necessary, restore the backup in an isolated instance and reconcile subsequent writes.

## Checks

Run the backend suite with PROFILE_TEST_DATABASE_URL set to a disposable PostgreSQL cluster. In mobile, run flutter analyze, flutter test, and flutter build web. With a temporary API and simulator, run the following from mobile. This creates an isolated test account and records. Use a disposable local server only.

```sh
flutter test integration_test/insights_test.dart -d <simulator-id> --dart-define=TEST_LOCAL_API=http://127.0.0.1:19832/api/v1
```

Widget platform overrides exercise layout and interaction only. Native plugins, credentials, biometrics, push and Gmail require separate platform checks.
