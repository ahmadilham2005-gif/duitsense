# Android Gmail verification · 24 December 2026

PR #13 remains a draft. Runtime baseline `16c50eb`. The verification update changes tests and documentation only. All mailbox examples use synthetic receipts. No shared database was used.

## Automated checks

| Check | Result | Evidence |
|---|---|---|
| Flutter static analysis | No issues | Flutter 3.50.4, Dart 3.14.4, cached dependencies |
| Flutter suite | 58 passed | Six test files. Updated the stale expectation that the signed-in Android Expenses tab has no Gmail action. Added Android and iOS navigation variants. |
| Receipt tests | Passed | Text, nested HTML, mocked PDF and image extraction, ignored PNGs, date and amount validation, preview editing and explicit confirmation |
| Backend compilation | Passed | Python compileall on the backend source |
| API smoke test | Passed | Fresh PostgreSQL 18 cluster, schema installation, registration 201 and login 200, then clean shutdown |
| Backend regression | 28 passed via local harness | Both profiling test modules ran on disposable PostgreSQL 18. An ad hoc runner expanded parameter sets, invoked fixture functions and used unittest context managers for patching and exception assertions. Includes test_alerts_and_receipts (rollback, duplicate prevention, one GMAIL row, RM19.90 remaining), account isolation and alert checks. This was not a pytest run. |
| Standard pytest invocation | Blocked | pytest absent from the local virtual environment. The package index could not be resolved. |
| Existing Android debug APK | Verified | ZIP integrity and apksigner verification passed. Debug SHA-1 matched the Android OAuth registration. The debug kernel contained the current source of all 11 Dart files. The native sampling helper and bundled recognition assets were present. |
| New Android build | Blocked | Gradle 9.5.0 rejected the Flutter SDK Gradle project directory during configuration in the restricted Windows environment. No new APK was produced here. |

The existing APK checks do not prove that a fresh build is reproducible. Flutter widget and mocked channel tests do not exercise Google authentication, native OCR or iOS PDF rendering.

## Earlier SQL checks

| ID | Scenario | Expected | Actual | Status | Evidence |
|---|---|---|---|---|---|
|DB1|Pay RM50 rent on RM590 opening with RM100 savings, 5% buffer and 19 days|22 → 22|22 → 22|PASS|PostgreSQL 18 disposable install and public.v_safe_daily_limit|
|DB2|Rollback then replay same message twice for one user|One expense, RM2|1 / 2.00|PASS|Direct SQL using receipt_imports ON CONFLICT and source GMAIL|
|DB3|Same fingerprint for second user|Allowed|Returned user 2|PASS|Local database only|
|DB4|Limit after food|538 balance, 21.90 limit|538 / 0 reserved / 21.90|PASS|SQL view. No API or Android assertion|

## Device evidence and handover

The Android emulator showed the approved Gmail connection and populated previews for Test Cafe (RM2.00, Food, email text) and Test Shop (RM45.00, Shopping, PDF), both dated 2026-12-23. The tester reported PDF success. Earlier PNG recognition failed. The current scope skips PNGs. Device verification of JPEG, WebP and scanned PDFs remains open.

| Owner | Check before review | Expected evidence |
|---|---|---|
| Android | Cancel sign-in, deny Gmail, disconnect, reconnect and retry offline | No unintended save. Clear recovery or retry. |
| Android | Scan a PNG-only message alongside a supported PDF | PNG ignored, PDF visible, no PNG error or debug counters |
| Android | Edit one synthetic receipt in the active cycle, confirm, rescan and retry | One GMAIL expense with the confirmed amount and category. Duplicate rejected. |
| Android | Refresh, restart, switch account and check alerts | Correct balance, remaining limit and applicable alerts persist. No cross-account records. |
| iOS teammate | Test existing iOS OAuth, PDF preview, edit and save, manual expense and alerts | Existing sign-in and expense flows still work. Record device, build and outcome without mailbox content. |

## Reproduce

Follow the [Android setup guide](ANDROID_GMAIL_SETUP.md). In `mobile` run `flutter pub get`, `flutter analyze`, `flutter test` and `flutter build apk --debug` with the same local Dart defines as the emulator. In `backend` install requirements and pytest in an isolated environment, point `PROFILE_TEST_DATABASE_URL` at a disposable local PostgreSQL database with schema creation rights and run `python -m pytest -q -rs profiling/tests`. Check for database skips. Keep secrets, receipt bodies, generated files and personal screenshots out of the PR.
