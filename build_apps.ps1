param([switch]$StudentPreview)
$ErrorActionPreference = 'Stop'
if ($env:SB_PLAY_SIGNING -eq 'true') { throw 'Play signing is enabled. Clear SB_PLAY_SIGNING before building a local APK.' }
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
    if ($StudentPreview) {
        flutter build apk --release --dart-define=SB_PLAY_STORE=true
    } else {
        flutter build apk --release --dart-define=SB_LOCAL_ADMIN=true
    }
    if ($LASTEXITCODE -ne 0) { throw 'APK build failed' }
    $suffix = if ($StudentPreview) { '-student-preview' } else { '' }
    $target = "school_buddy-$version$suffix.apk"
    Copy-Item 'build/app/outputs/flutter-apk/app-release.apk' $target -Force
    Write-Host "APK: $(Join-Path $PWD $target)"
} finally { Pop-Location }
