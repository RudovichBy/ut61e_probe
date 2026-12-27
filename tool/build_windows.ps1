# Сборка probe-приложения под Windows x64.
# Запуск: pwsh -File tool/build_windows.ps1  (из корня проекта)
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw 'Flutter SDK не найден в PATH. Установите: https://docs.flutter.dev/get-started/install/windows'
}

# Windows-раннер генерируется Flutter SDK (в репозитории его нет).
if (-not (Test-Path 'windows')) {
    flutter create --platforms=windows --project-name ut61e_probe .
}

flutter pub get
flutter build windows --release

# Flutter 3.29+ кладёт exe в build\windows\x64, старые версии — в build\windows.
$release = 'build\windows\x64\runner\Release'
if (-not (Test-Path $release)) { $release = 'build\windows\runner\Release' }
if (-not (Test-Path $release)) { throw 'Не найден каталог Release после сборки' }

Copy-Item 'third_party\hidapi\x64\hidapi.dll' $release -Force
New-Item -ItemType Directory -Force -Path 'dist' | Out-Null
$zip = 'dist\ut61e_probe_win64.zip'
if (Test-Path $zip) { Remove-Item $zip }
Compress-Archive -Path "$release\*" -DestinationPath $zip
Write-Host "Готово: $zip"
Write-Host "Запуск: $release\ut61e_probe.exe"
