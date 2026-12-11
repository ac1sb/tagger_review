@echo off
rem Asset Tagging Station - 32-bit PowerShell.
rem Use this if Run.cmd reports that the b-PAC COM object could not be created:
rem that means only the 32-bit b-PAC SDK is registered on this machine.
set "HERE=%~dp0"
set "PS32=%SystemRoot%\SysWOW64\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS32%" set "PS32=powershell.exe"
"%PS32%" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%HERE%Scan-And-Print.ps1"
rem No pause on an error: this window is hidden with PowerShell's, so a
rem pause would wait for a key no one can see. The station shows its own
rem error message instead.
