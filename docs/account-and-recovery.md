# Account settings and data recovery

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

1. Stop all older API processes before changing the schema. Back up the database. Existing installations need [005_profile.sql](../backend/database/postgres/005_profile.sql), [006_settings.sql](../backend/database/postgres/006_settings.sql) and [007_remove_authenticator.sql](../backend/database/postgres/007_remove_authenticator.sql) in order. Apply only outstanding scripts. The last script refuses to remove stored authenticator data or attempt history. If it stops, keep the previous API and review the affected accounts before proceeding. Old API versions cannot log in against the upgraded schema. After 007, apply [008_income.sql](../backend/database/postgres/008_income.sql) for income and bill categories. Then apply [009_insights.sql](../backend/database/postgres/009_insights.sql). Apply [010_expense_requests.sql](../backend/database/postgres/010_expense_requests.sql) after 009. It adds a nullable `request_id` to `public.expense` and a unique index per user for non-null retry IDs. Apply [011_historical_receipts.sql](../backend/database/postgres/011_historical_receipts.sql) next. The [fresh installer](../backend/database/postgres/install.sql) includes these migrations. Check the [deployment path](financial-insights.md#deployment) for dual-account databases.
2. Install the updated backend requirements and set a stable, private `DUITSENSE_DATA_KEY` in addition to `JWT_SECRET`. Generate the key once with `python -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"`. Store it separately from the database and keep it out of Git. Losing it prevents decryption of existing backups. The local disposable launchers generate temporary keys that last one run.
3. Deploy the API, then run `flutter pub get` in `mobile` and rebuild the app. Sessions issued before this upgrade require a fresh login. The new authenticated routes live under `/api/v1/settings`. The existing account, budget and notification endpoints remain in use.

### Recovery boundaries

Keep a protected copy of the original `DUITSENSE_DATA_KEY` separate from the database. Replacing a lost key cannot unlock earlier user exports. A user's **.dsbackup** covers selected financial data for that account. For operational recovery, back up both application schemas (`public` and `duitsense` where present), keep credentials and archives out of Git, and rehearse restoration in an isolated database. A schema dump alone excludes platform configuration, external storage and phone photos.
