@echo off
rem Debug run of the probe app (window opens immediately).
rem No pwsh required: uses the built-in Windows PowerShell 5.1+.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0run_debug.ps1" %*
