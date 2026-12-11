@echo off
rem Checks config, the asset ID pool, the assignments log, serial validation and
rem a dry-run print, without opening the window. Nothing is printed.
set "HERE=%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%HERE%Scan-And-Print.ps1" -SelfTest
echo.
pause
