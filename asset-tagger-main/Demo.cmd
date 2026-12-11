@echo off
rem Asset Tagging Station on made-up demo records (demo\data). Nothing prints,
rem and the real records and settings are not touched. Each start resets the demo.
set "HERE=%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%HERE%tools\Start-Demo.ps1"
if errorlevel 1 (
  echo.
  echo The demo exited with an error. Press any key to close.
  pause >nul
)
