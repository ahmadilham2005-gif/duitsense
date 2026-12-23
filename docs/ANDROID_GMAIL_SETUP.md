# Gmail receipt review on Android

Optional, on demand, independent of DuitSense login and push notifications. The Android build bundles ML Kit Latin text recognition 16.0.1. No new database migration is needed. Use the existing google_sign_in 7.2.0, HTTP, crypto and HTML dependencies. Keep the existing iOS callback setup. Database owners should verify migration 004_import.sql on a disposable local database.

## Configure a test build

1. Use a Google Play enabled Android device and a dedicated synthetic test mailbox. In Google Cloud enable the Gmail API. In Google Auth Platform set Branding, Audience (External, Testing), add the dedicated test user and configure Data Access for https://www.googleapis.com/auth/gmail.readonly. Reading message bodies needs more than metadata. Consent covers the mailbox, even though the app requests only ten recent matches.
2. From mobile/android on Windows run `.\gradlew.bat signingReport` after Flutter generates local build files. Record the SHA-1 and SHA-256 for each build variant locally. Create an Android OAuth client for com.example.duitsense and the matching SHA-1. Register release and Play App Signing certificates separately when applicable. Add SHA-256 to Firebase if needed for other services. Do not commit signing keys.
3. In the same project create a Web OAuth client. Supply its public client ID, never its secret, as GMAIL_SERVER_CLIENT_ID. No Gmail dependency on google-services.json. The build remains usable without this setting. Rebuild after changing it.
4. Start the disposable local API on port 8000. From mobile in PowerShell run

```powershell
flutter pub get
$web = Read-Host 'Web OAuth client ID'
flutter run --dart-define="GMAIL_SERVER_CLIENT_ID=$web" --dart-define=DUITSENSE_API_URL=http://10.0.2.2:8000/api/v1
```

For USB use adb reverse tcp:8000 tcp:8000 and replace 10.0.2.2 with 127.0.0.1. Release builds need a trusted HTTPS API and the release certificate registered.

## Review and privacy

Open **Expenses → Review email receipts → Connect test Gmail**. Confirm the dedicated inbox, approve read-only access and select **Check receipts**. A manual scan checks up to ten matching messages from the last 30 days. It does not continuously sync.

| Input | Android handling |
|---|---|
| Plain text and HTML | Reads nested MIME parts, selecting one alternative to avoid counting the same amount twice. |
| PDF | Reads up to five pages. Android API 35+ uses embedded text when it contains a supported currency amount. Other pages and older devices use on-device OCR. |
| JPEG and WebP | Uses bundled on-device OCR. Live recognition still needs confirmation. |
| PNG | Skips standalone PNG attachments. Eligible text and PDF parts in the same message can still be read. |

Each decoded part is limited to 2,000,000 bytes. The reader skips oversized parts and rejects PDFs over five pages. An unreadable attachment can prevent a message from appearing. A payment in a PNG alone will not produce a preview.

Check the merchant, amount, date and category. Only eligible single-amount MYR expenses can be saved. Tap **Edit details** to correct the amount, date or category, then **Review changes**. Confirm the expense only once. The date must fall in the active cycle through today in Malaysia. Skip bills already entered separately. Reopen the screen to scan again or disconnect. See the [verification report](ANDROID_GMAIL_TEST_REPORT.md) for examples and pending device checks.

Only the cycle, date, amount, category and SHA-256 fingerprint of the Google account ID and message ID go to the authenticated budget endpoint. The database labels the expense GMAIL. Replaying the same message for the same user is blocked, but different email copies or manual entries may describe the same purchase. No email body, token or merchant preview is submitted. Leaving the screen clears previews. Disconnect revokes Google access and leaves saved expenses intact. Google Account permissions can also revoke access.

## Troubleshooting and release

For cancellation or missing credentials check the Android package, SHA-1, Google Play services, Web client ID and test user. Reconnect after expired access. For 403 check API enablement and consent. For 429 wait before retrying. After a timeout refresh before resubmitting. For conflicts check cycle and existing expenses. No matching mail may mean the format, date or amount is unsupported.

Testing grants can expire. Before public distribution review restricted-scope verification, privacy policy, Limited Use obligations and whether server processing of derived data requires a security assessment. Do not assume on-device parsing exempts a deployment.

- [Android sign-in](https://pub.dev/packages/google_sign_in_android)
- [Gmail scopes](https://developers.google.com/workspace/gmail/api/auth/scopes)
- [Google user data policy](https://developers.google.com/terms/api-services-user-data-policy)
