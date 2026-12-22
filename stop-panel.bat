@echo off
rem Stop only the llama-manager panel (the process listening on port 5000).
rem The llama-server is NOT stopped: use the "Stop" button in the panel for that.
powershell -NoProfile -Command "$c = Get-NetTCPConnection -LocalPort 5000 -State Listen -ErrorAction SilentlyContinue; if ($c) { Stop-Process -Id $c.OwningProcess -Force; 'Panel stopped.' } else { 'Panel is already stopped.' }"
if errorlevel 1 pause
