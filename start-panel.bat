@echo off
rem Inicia o painel llama-manager em segundo plano (sem janela de console).
cd /d "%~dp0"
where pythonw >nul 2>&1
if errorlevel 1 (
  echo pythonw nao encontrado no PATH.
  pause
  exit /b 1
)
start "" pythonw "%~dp0app.py"
