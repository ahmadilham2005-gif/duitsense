$ErrorActionPreference='Stop'
& "$env:LOCALAPPDATA\DuitSenseQA\venv\Scripts\python.exe" "$PSScriptRoot\runner.py"
if ($LASTEXITCODE) { throw 'Backend stopped with an error' }
