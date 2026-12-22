@echo off
rem Desliga apenas o painel llama-manager (processo que escuta na porta 5000).
rem O llama-server NAO e desligado: para isso use o botao "Desligar" no painel.
powershell -NoProfile -Command "$c = Get-NetTCPConnection -LocalPort 5000 -State Listen -ErrorAction SilentlyContinue; if ($c) { Stop-Process -Id $c.OwningProcess -Force; 'Painel desligado.' } else { 'Painel ja esta parado.' }"
if errorlevel 1 pause
