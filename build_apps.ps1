$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    $version = [regex]::Match((Get-Content pubspec.yaml -Raw), '(?m)^version:\s*([^\s]+)').Groups[1].Value
    if (-not $version) { throw 'Version not found' }
    flutter pub get
    if ($LASTEXITCODE -ne 0) { throw 'pub get failed' }
    flutter analyze --no-fatal-infos
    if ($LASTEXITCODE -ne 0) { throw 'analyze failed' }
    flutter test
    if ($LASTEXITCODE -ne 0) { throw 'tests failed' }
    flutter build apk --release
    if ($LASTEXITCODE -ne 0) { throw 'APK build failed' }
    $target = "school_buddy-$version.apk"
    Copy-Item 'build/app/outputs/flutter-apk/app-release.apk' $target -Force
    Write-Host "APK: $(Join-Path $PWD $target)"
} finally { Pop-Location }
