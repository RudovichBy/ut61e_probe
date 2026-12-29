# Запуск probe в отладочном режиме (dll ищется в third_party автоматически).
$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot -Parent)

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw 'Flutter SDK не найден в PATH'
}
if (-not (Test-Path 'windows')) {
    flutter create --platforms=windows --project-name ut61e_probe .
}
flutter pub get
flutter run -d windows
