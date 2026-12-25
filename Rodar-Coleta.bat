@echo off
REM ============================================================
REM  scan-redes - Coletor de Inventario de Rede (IT/OT)
REM  Duplo-clique para executar. Pede usuario/senha UMA vez
REM  e processa todas as filiais em .\filiais\ (4 switches
REM  em paralelo por vez).
REM ============================================================
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Coletar-Rede.ps1"
echo.
pause
