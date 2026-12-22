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
set "PANEL_URL=http://localhost:5000"
for /f "usebackq delims=" %%U in (`python -c "import yaml; c=yaml.safe_load(open('config.yaml', encoding='utf-8')) or {}; p=c.get('panel') or {}; h=str(p.get('host') or '127.0.0.1'); h='localhost' if h in ('0.0.0.0','::','127.0.0.1','') else h; print('http://' + h + ':' + str(int(p.get('port') or 5000)))" 2^>nul`) do set "PANEL_URL=%%U"
echo.
echo llama-manager panel: %PANEL_URL%
echo.
pause
