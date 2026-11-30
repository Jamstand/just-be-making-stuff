@echo off
rem Double-click this file to start the Google TV debloater.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Debloat-GoogleTV.ps1" %*
rem Stop the ADB helper so this folder can be moved or deleted afterwards.
if exist "%~dp0platform-tools\adb.exe" "%~dp0platform-tools\adb.exe" kill-server >nul 2>&1
echo.
pause
