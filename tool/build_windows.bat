@echo off
rem Release build of the probe app for Windows x64.
rem No pwsh required: uses the built-in Windows PowerShell 5.1+.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0build_windows.ps1" %*
