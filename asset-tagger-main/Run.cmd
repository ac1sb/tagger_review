@echo off
rem Asset Tagging Station - 64-bit PowerShell.
rem If printing fails with a b-PAC COM error, use Run-32bit.cmd instead.
set "HERE=%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%HERE%Scan-And-Print.ps1"
if errorlevel 1 (
  echo.
  echo The station exited with an error. Press any key to close.
  pause >nul
)
