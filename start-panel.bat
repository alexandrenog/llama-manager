@echo off
rem Start the llama-manager panel in the background (no console window).
cd /d "%~dp0"
where pythonw >nul 2>&1
if errorlevel 1 (
  echo pythonw not found in PATH.
  pause
  exit /b 1
)
start "" pythonw "%~dp0app.py"
