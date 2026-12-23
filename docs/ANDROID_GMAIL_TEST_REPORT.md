# Android Gmail verification · 23 December 2026

Base 4b739117. Draft, pending Flutter and device verification. No private mailbox or shared Supabase access.

|ID|Scenario|Expected|Actual|Status|Evidence / remarks|
|---|---|---|---|---|---|
|DB1|Pay RM50 rent on RM590 opening with RM100 savings, 5% buffer and 19 days|22 → 22|22 → 22|PASS|PostgreSQL 18 disposable install and public.v_safe_daily_limit|
|DB2|Rollback then replay same message twice for one user|One expense, RM2|1 / 2.00|PASS|Direct SQL using receipt_imports ON CONFLICT and source GMAIL|
|DB3|Same fingerprint for second user|Allowed|Returned user 2|PASS|Local database only|
|DB4|Limit after food|538 balance, 21.90 limit|538 / 0 reserved / 21.90|PASS|SQL view. No API or Android assertion|
|PY1|Compile modified Python files|No errors|syntax OK|PASS|Python 3.12 compile|
|API1|Invalid date rollback, 201 then 409, one GMAIL row, 1990 sen remaining|All assertions pass|No pytest in runtime|BLOCKED|Extended test_alerts_and_receipts|
|D1|Standalone parser checks|Reject unsafe candidates and normalize supported dates|29 checks passed|PASS|Dart 3.14.4 standalone harness using the parser functions and synthetic cases, excluding MIME and widget tests|
|D2|Dart format|Clean|3 files, 0 changes on repeat|PASS|Flutter 3.50.4 SDK installed. Doctor stopped at package download. Offline resolution lacked flutter_lints.|
|M1|Parser, invalid amounts, dates, nested HTML, oversized messages|Safe review|Packages unavailable|BLOCKED|mobile/test/android_gmail_test.dart and receipt_test.dart|
|M2|Analyze, full suite, APK, bundle|Clean build|pub.dev inaccessible|BLOCKED|No artifact|
|G1|Consent, cancel, revoke, reconnect, network errors|Clear recovery and no unintended import|No OAuth session|NOT TESTED|Dedicated mailbox only|
|G2|Review, edit, save, retry, restart, switch account|One debit per message and user, updated dashboard|No Android runtime|NOT TESTED|Check RM22 → RM21.90, remaining RM19.90|
|G3|iOS sign-in, PDF, manual expenses, alerts|No regression|No device|NOT TESTED|Run before merge|

Run flutter analyze, flutter test and flutter build apk --debug in mobile. Run python -m pytest profiling/tests in backend with PROFILE_TEST_DATABASE_URL pointing only to a disposable local database. Follow [setup](ANDROID_GMAIL_SETUP.md) for the Google Play device test. Confirm a synthetic Example Cafe RM2 receipt dated today, retry it and inspect the dashboard after restart. Separately verify Google denial, expired consent, offline retry, duplicate taps and logout. No provider-specific coverage is claimed.
