param([string]$Device='')
$ErrorActionPreference='Stop'
if ((Invoke-RestMethod 'http://127.0.0.1:8000/').status -ne 'ok') { throw 'Check QA backend' }
$devices= @((flutter devices --machine | Out-String) | ConvertFrom-Json | ForEach-Object { $_ } | Where-Object { $_.targetPlatform -like 'android*' -and $_.emulator })
if (!$Device -and $devices.Count -eq 1) { $Device=$devices[0].id }
if (!$Device -or $Device -notin $devices.id) { flutter devices; throw 'Start an Android emulator or specify -Device emulator-5554' }
Push-Location mobile
try {
    $api='--dart-define=DUITSENSE_API_URL=http://10.0.2.2:8000/api/v1'
    flutter build apk --debug $api
    if ($LASTEXITCODE -or !(Test-Path build\app\outputs\flutter-apk\app-debug.apk)) { throw 'APK build failed' }
    flutter run -d $Device $api
    if ($LASTEXITCODE) { throw 'Flutter launch failed' }
} finally { Pop-Location }
