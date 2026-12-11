@echo off
rem Asset Tagging Station - 64-bit PowerShell.
rem If printing fails with a b-PAC COM error, use Run-32bit.cmd instead.
set "HERE=%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%HERE%Scan-And-Print.ps1"
rem No pause on an error: this window is hidden with PowerShell's, so a
rem pause would wait for a key no one can see. The station shows its own
rem error message instead.
