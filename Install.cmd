@echo off
rem Double-click installer: no terminal knowledge needed.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Setup.ps1"
echo.
pause
