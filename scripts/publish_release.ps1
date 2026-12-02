param(
  [Parameter(Mandatory=$true)][string]$Version,
  [Parameter(Mandatory=$true)][int]$BuildNumber,
  [string]$Notes = "Обновление GlassPlay"
)

$ErrorActionPreference = "Stop"
$env:Path = "C:\Users\Elena\AndroidDev\flutter\bin;$env:Path"
Set-Location (Split-Path $PSScriptRoot -Parent)

$pubspec = Get-Content pubspec.yaml -Raw
$pubspec = $pubspec -replace '(?m)^version:\s*.*$', "version: $Version+$BuildNumber"
Set-Content -Path pubspec.yaml -Value $pubspec -NoNewline

flutter test
if ($LASTEXITCODE -ne 0) { throw "flutter test failed" }

flutter build apk --release --target-platform android-arm64 --split-debug-info=build/debug-info
if ($LASTEXITCODE -ne 0) { throw "APK build failed" }

git add -A
git commit -m "Release v$Version ($BuildNumber)"
git push origin main

$apkPath = "build\app\outputs\flutter-apk\app-release.apk"
gh release create "v$Version" "${apkPath}#glassplay-v${Version}-arm64.apk" `
  --title "GlassPlay v$Version" `
  --notes $Notes
