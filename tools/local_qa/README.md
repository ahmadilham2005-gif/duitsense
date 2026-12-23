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
