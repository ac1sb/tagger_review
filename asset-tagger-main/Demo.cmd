@echo off
rem Asset Tagging Station on made-up demo records (demo\data). Nothing prints,
rem and the real records and settings are not touched. Each start resets the demo.
set "HERE=%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%HERE%tools\Start-Demo.ps1"
rem No pause on an error: this window is hidden with PowerShell's, so a
rem pause would wait for a key no one can see. The station shows its own
rem error message instead.
