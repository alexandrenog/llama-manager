@echo off
rem Double-click launcher for install-llama.ps1.
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install-llama.ps1" %*
set "EXITCODE=%ERRORLEVEL%"
echo.
if not "%EXITCODE%"=="0" echo Installer exited with code %EXITCODE%.
pause
endlocal & exit /b %EXITCODE%
