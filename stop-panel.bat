@echo off
rem Stop all llama-manager panel instances for this project.
rem The llama-server is NOT stopped: use the "Stop" button in the panel for that.
set "TARGET=%~dp0app.py"
powershell -NoProfile -Command "$t = $env:TARGET; $p = Get-CimInstance Win32_Process | Where-Object { $_.Name -like 'python*' -and $_.CommandLine -and $_.CommandLine.IndexOf($t, [StringComparison]::OrdinalIgnoreCase) -ge 0 }; if ($p) { $p | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }; 'Panel stopped.' } else { 'Panel is already stopped.' }"
if errorlevel 1 pause
