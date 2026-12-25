# Manual expense receipts

Deploy backend/database/postgres/010_expense_requests.sql to existing databases after 009_insights.sql, then deploy the API and mobile client. Fresh databases include it in install.sql. The optional financial request ID prevents duplicate manual expenses on retry. The API rejects extra fields such as photo bytes or local paths. No Gmail API changes are needed.

## Using receipts

In Expenses, choose Add expense. Take a photo or choose an image from the gallery. Check readability in the preview before saving. Skip the attachment to save normally. Expense history & receipts also supports attaching to an existing manual expense, replacing a photo and explicitly removing the phone copy.

Sign in online once and configure a device passcode or biometrics. If the service becomes unavailable, use Offline receipts on the connection error screen and authenticate locally. Signing out removes offline access until you sign in again. The encrypted documents stay on the phone across logout and pay cycles.

## Recovery

Export encrypted backup from Expense history & receipts. Use a strong unique passphrase of at least 12 characters and keep it separately. Choose a local folder outside the app such as Downloads on Android or On My iPhone on iOS. Avoid synced folders. Android export and restore use the system storage or downloads provider and require Android 8 or newer. Export each part separately if prompted. Repeat after adding or replacing photos.

After reinstalling, sign in to the same account on the same API deployment. Choose Restore backup and enter the original passphrase for each part. Restore skips existing receipt, expense and request IDs. It never creates financial transactions. A missing passphrase cannot be reset. Clearing app data or uninstalling can destroy unexported receipts. A backup on the same device will not protect against losing that device.

## Storage and testing

The private phone-receipts directory holds one encrypted document per receipt. The directory scope uses the API base and account ID. The relative filename is the random receipt ID plus .dsr. A length-prefixed authenticated header stores the local expense snapshot and image hash. A second authenticated section stores the JPEG. The app re-encodes the image without source metadata and uses a temporary encrypted file in the same directory for atomic replacement. Device keys use Flutter Secure Storage. Backups use a separate salted PBKDF2-HMAC-SHA256 key and AES-GCM. Only attachment records are backed up.

Test with synthetic receipts. Verify that deleting the original, force-stopping, clearing cache, rebooting, updating in place and changing pay cycles preserve the image. Check that a second account cannot see it or restore its backup. Test offline unlock and cancellation, insufficient storage, denied camera permission, and interrupted expense responses. Rehearse reinstall recovery on a disposable device with an exported backup. Confirm that a second restore adds zero receipts and the expense total stays unchanged.
