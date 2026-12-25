@echo off
REM ============================================================
REM  scan-it-ot-network - IT/OT Network Inventory Collector
REM  Double-click to run. Asks for user/password ONCE
REM  and processes every site under .\sites\ (4 switches
REM  in parallel at a time).
REM ============================================================
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Collect-Network.ps1"
echo.
pause
