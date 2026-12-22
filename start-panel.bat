@echo off
rem (Re)start the llama-manager panel in the background (no console window).
rem Any panel instance already running for this project is stopped first.
cd /d "%~dp0"
where pythonw >nul 2>&1
if errorlevel 1 (
  echo pythonw not found in PATH.
  pause
  exit /b 1
)
set "TARGET=%~dp0app.py"
powershell -NoProfile -Command "$t = $env:TARGET; Get-CimInstance Win32_Process | Where-Object { $_.Name -like 'python*' -and $_.CommandLine -and $_.CommandLine.IndexOf($t, [StringComparison]::OrdinalIgnoreCase) -ge 0 } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }"
start "" pythonw "%~dp0app.py"
