$ErrorActionPreference='Stop'
if (!(Test-Path backend\requirements.txt)) { throw 'Run from DuitSense root' }
$v=Join-Path $env:LOCALAPPDATA 'DuitSenseQA\venv'
if (!(Test-Path "$v\Scripts\python.exe")) {
    python -m venv $v
    if ($LASTEXITCODE) { throw 'venv creation failed' }
}
$py="$v\Scripts\python.exe"
& $py -m pip install -r backend\requirements.txt pytest httpx
if ($LASTEXITCODE) { throw 'Dependency installation failed' }
& $py "$PSScriptRoot\runner.py" test
if ($LASTEXITCODE) { throw 'Backend checks failed' }
Push-Location mobile
try {
    flutter pub get
    if ($LASTEXITCODE) { throw 'pub get failed' }
    flutter analyze
    if ($LASTEXITCODE) { throw 'Analysis failed' }
    flutter test
    if ($LASTEXITCODE) { throw 'Flutter tests failed' }
} finally { Pop-Location }
