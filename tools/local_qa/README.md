# Local Android and backend checks

Run from the repository root. Install Python, PostgreSQL command-line tools (including initdb), Flutter and the Android SDK. Use a normal user account. In PowerShell, adjust the PostgreSQL path for your installation.

```powershell
$env:Path = "C:\Program Files\PostgreSQL\18\bin;$env:Path"
.\tools\local_qa\run_tests.ps1
```

This creates a dedicated Python environment under LocalAppData, runs pytest and a live HTTP check, then runs Flutter analysis and tests. To run only the backend with an activated environment containing backend requirements, pytest and httpx, run `python tools/local_qa/runner.py test`.

## Automated emulator journey

Start and unlock emulator-5554. After the environment setup above, run

```powershell
& "$env:LOCALAPPDATA\DuitSenseQA\venv\Scripts\python.exe" tools/local_qa/runner.py android
```

The runner builds a temporary mobile copy with a separate application ID. It uses loopback ports 55878 and 18080. Registration defaults to qa@example.org. Optionally set DUITSENSE_QA_EMAIL in the terminal to a disposable test address. The address is embedded in the local test build. Passwords are generated per run. No mailbox access or push delivery is exercised.

The test returns a date directly from the open date dialog. It checks dashboard data and displayed limits, bill payment, a Food expense, tab navigation and re-login. Expected limits in RM are 24.50, 22.00, 22.00 and 21.90 with 19.90 left today. Only a completed emulator run verifies this journey. The backend check separately restarts the API.

## Manual demo

Run start_backend.ps1 in one terminal and start_android.ps1 in another from the root using the scripts in tools/local_qa. Quit Flutter with q, then run stop_duitsense.ps1 while the server is active. Manual mode uses ports 55876 and 8000. Backend tests use 55876 and 18761. Each launch creates a fresh local cluster and ignores backend/.env. Keep the server running to preserve a demo session. Temporary workspaces remain at the printed paths after shutdown.

## Optional live Android push check

Only use an approved test Firebase project and a disposable account. The automatic Android journey has no Firebase configuration. Normal local runs intentionally disable sending. Never commit or share key files.

1. Put the Android configuration for com.example.duitsense in mobile/android/app/google-services.json. Set FIREBASE_KEY_PATH to the absolute path of your test service account outside the repository, or use the ignored backend/firebase-key.json. Use an emulator with Google Play services.
2. Stop any previous manual runner. From the root in an activated backend environment run `python tools/local_qa/runner.py serve --firebase`. This verifies matching project IDs and package locally before enabling live sends. It cannot verify IAM privileges.
3. In a second terminal from mobile run `flutter run -d emulator-5554 --dart-define=DUITSENSE_API_URL=http://10.0.2.2:8000/api/v1 --dart-define=DUITSENSE_PUSH=true`. A full launch is required. Use a synthetic profile and allow notifications. Wait for "Push registration saved by DuitSense." Refresh to retry after a failure.
4. After registration, create a new bill due today outside quiet hours. Refresh Alerts. Confirm a new history entry and the foreground banner. Tap View to check routing. A saved entry alone does not prove delivery. For background testing, generate a different eligible alert from a second client while this one is backgrounded. Scheduled checks must use the same local database. Verify logout stops messages. Do not share tokens or identifiers in logs.

### Android registration retest · 24 December 2026 (MYT)

**PASS — device registration and backend sync.** On the Android 17 (API 37) emulator, the debug app at `6475ff5` ran with `DUITSENSE_PUSH=true` against the local FastAPI server. Flutter logged `Push registration saved by DuitSense.` after the authenticated device registration request succeeded.

**BLOCKED — live delivery.** The local server had no Firebase sending credentials configured. Foreground and background delivery, notification taps and post-logout delivery suppression still need a live test. This registration check is separate from the automated Android journey, which runs with push disabled.
