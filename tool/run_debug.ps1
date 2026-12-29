# Debug run of the probe app (hidapi.dll is found in third_party automatically).
# ASCII-only on purpose: Windows PowerShell 5.1 reads BOM-less files as ANSI,
# which corrupts non-ASCII text and breaks parsing. Keep this file ASCII.
# Run from the project root, any of:
#   tool\run_debug.bat
#   powershell -NoProfile -ExecutionPolicy Bypass -File tool\run_debug.ps1
#   pwsh -File tool/run_debug.ps1   (if PowerShell 7 is installed)
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw 'Flutter SDK not found in PATH'
}
if (-not (Test-Path 'windows')) {
    flutter create --platforms=windows --project-name ut61e_probe .
}
flutter pub get
flutter run -d windows
