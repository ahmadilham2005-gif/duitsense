# Android Gmail verification

## 25 December 2026 — Native OCR on the Pixel 7 emulator

The [repeatable Android journey](../tools/local_qa/README.md#android-receipt-and-replay-checks) passed on the Pixel 7 emulator. It rendered a synthetic PNG and an image-only PDF and verified the parsed date, merchant, amount, direction and category through native OCR. With a disposable account, the RM50 expense reduced RM590 to RM540. Replaying the same message fingerprint returned HTTP 409 and left RM540. A separate text credit added RM10.25 once. Replaying it also returned HTTP 409 and left RM550.25. These checks used the authenticated API directly after parsing. Google sign-in, live mailbox scans and the review UI remain separate checks.

### Earlier standalone OCR check

The Android reader at commit `84658a4` processed a synthetic PNG and a one-page PDF containing only that image. A temporary Flutter integration test passed each attachment through `receiptBody`, the Android method channel, ML Kit and `parseReceipt`. Both returned Petronas, RM50.00, Transport and an eligible transaction. The recognized text included 24 December 2026. No Gmail inbox was accessed and no transaction was saved.

This one clean fixture verifies the native path for both formats. It does not measure accuracy on real receipts. The temporary test used a separate Android namespace and application ID. The standard app remained installed after cleanup.

For the live demonstration, use an approved test inbox and disposable financial account. Scan a receipt, verify its date and direction, save once, scan again and confirm the balance changes only once. Repeat with an income credit and check that it appears in the income ledger.

Earlier results below refer to their original builds. The historical image exclusion check no longer describes the current reader.

## 24 December 2026

## Integrated Android sign-off · 6d561df

Arif reported **12 of 12 checks passed** on the integrated Android emulator build after the interface redesign and Gmail branch were combined. These are manual results reported by the tester.

| Android check | Result |
|---|---|
| Animated startup | PASS |
| Redesigned login | PASS |
| Liquid glass dashboard | PASS |
| Light and dark themes | PASS |
| Hide and show balance | PASS |
| Expenses navigation | PASS |
| Gmail connection | PASS |
| Email receipt extraction | PASS |
| PDF receipt extraction | PASS |
| Edit and save a receipt | PASS |
| Duplicate prevention | PASS |
| Dashboard balance refresh | PASS |

Flutter analysis found no issues and all 65 Flutter tests passed. The teammate reported 29 passing backend tests and an iOS simulator build with light and dark login checks. Live Gmail and native PDF extraction on the integrated iOS build remain unverified. Android sign-off does not imply GitHub review approval.

## Earlier verification

Verified on Windows at `e352b13` with application code from `16c50eb`. All mailbox examples use synthetic receipts. No shared database was used.

## Text-only update

All 61 Flutter tests passed and Flutter analysis reported no issues. The Android PDF reader compiled separately against the Android SDK and Flutter embedding. Regression tests cover ignoring image attachments without downloading them, preserving accompanying email text, and skipping inline images. The PDF channel is mocked in Flutter tests. The rebuilt debug APK passed archive integrity and signing checks. Its Flutter kernel matched all 11 Dart source files at `07a46f4`. The APK contained neither the ML Kit OCR model assets nor the old image sampling helper.

## Earlier automated checks at e352b13

| Check | Result | Evidence |
|---|---|---|
| Flutter static analysis | No issues | Flutter 3.50.4, Dart 3.14.4, cached dependencies |
| Flutter suite | 58 passed | Six test files. Updated the stale expectation that the signed-in Android Expenses tab has no Gmail action. Added Android and iOS navigation variants. |
| Receipt tests | Passed | Text, nested HTML, mocked PDF and image extraction, ignored PNGs, date and amount validation, preview editing and explicit confirmation |
| Backend compilation | Passed | Python compileall on the backend source |
| API smoke test | Passed | Fresh PostgreSQL 18 cluster, schema installation, registration 201 and login 200, then clean shutdown |
| Backend pytest | 28 passed in 16.80 s | pytest 9.2.0 on disposable PostgreSQL 18. Includes receipt rollback, replay protection, account isolation and alert checks. One Starlette TestClient deprecation warning about httpx. The temporary database shut down normally. |
| Existing Android debug APK | Verified | ZIP integrity and apksigner verification passed. Debug SHA-1 matched the Android OAuth registration. The debug kernel contained the current source of all 11 Dart files. The native sampling helper and bundled recognition assets were present. |
| Android debug build | Passed | Windows PowerShell log for `e352b13` confirms Gradle `assembleDebug` completed in 124.5 s and produced `mobile/build/app/outputs/flutter-apk/app-debug.apk`. |

The signature check was on the earlier APK. The new build was not tested on a device as part of the verification script. Flutter widget and mocked channel tests do not exercise Google authentication, native OCR or iOS PDF rendering.

## Earlier SQL checks

| ID | Scenario | Expected | Actual | Status | Evidence |
|---|---|---|---|---|---|
|DB1|Pay RM50 rent on RM590 opening with RM100 savings, 5% buffer and 19 days|22 → 22|22 → 22|PASS|PostgreSQL 18 disposable install and public.v_safe_daily_limit|
|DB2|Rollback then replay same message twice for one user|One expense, RM2|1 / 2.00|PASS|Direct SQL using receipt_imports ON CONFLICT and source GMAIL|
|DB3|Same fingerprint for second user|Allowed|Returned user 2|PASS|Local database only|
|DB4|Limit after food|538 balance, 21.90 limit|538 / 0 reserved / 21.90|PASS|SQL view. No API or Android assertion|

## Device evidence and handover

The Android emulator showed the approved Gmail connection and populated previews for Test Cafe (RM2.00, Food, email text) and Test Shop (RM45.00, Shopping, PDF), both dated 2026-12-23. The tester reported PDF success. The current scope excludes all image recognition.

### Android manual checklist

Arif reported all ten scenarios passed on 24 December 2026. These are tester-reported results. The exact APK revision was not recorded.

| ID | Scenario | Result |
|---|---|---|
| T01 | Edit amount and category before confirmation | PASS |
| T02 | Save once and verify the balance deduction | PASS |
| T03 | Retry the same receipt without a second deduction | PASS |
| T04 | Verify expenses and balance after restart | PASS |
| T05 | Disconnect and reconnect Gmail without losing saved expenses | PASS |
| T06 | Cancel Google authentication without crashing or saving | PASS |
| T07 | Ignore the PNG attachment without an error | PASS |
| T08 | Recover from an offline scan after reconnecting | PASS |
| T09 | Keep expense histories separate across accounts | PASS |
| T10 | Trigger the spending alert without duplicates | PASS |

### Device follow-up after image recognition removal

Arif confirmed the following Android checks passed after the change.

| Scenario | Result |
|---|---|
| Import a receipt from email text | PASS |
| Import a PDF with embedded text | PASS |
| Exclude image-only receipts | PASS |
| Explicitly deny Gmail permission | PASS |

Arif also reported that the iOS teammate completed native regression testing successfully. The exact iOS revision, device and individual results were not supplied. This is a team-reported outcome, separate from the Flutter widget tests and GitHub review approval.

## Reproduce

Follow the [Android setup guide](ANDROID_GMAIL_SETUP.md). In `mobile` run `flutter pub get`, `flutter analyze`, `flutter test` and `flutter build apk --debug` with the same local Dart defines as the emulator. In `backend` install requirements and pytest in an isolated environment, point `PROFILE_TEST_DATABASE_URL` at a disposable local PostgreSQL database with schema creation rights and run `python -m pytest -q -rs profiling/tests`. Check for database skips. Keep secrets, receipt bodies, generated files and personal screenshots out of the PR.
