$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    flutter pub get
    if ($LASTEXITCODE -ne 0) { throw 'pub get failed' }
    $lock = Get-Content pubspec.lock -Raw
    foreach ($package in @('drift', 'sqlite3')) {
        $match = [regex]::Match($lock, "(?m)^  ${package}:\r?\n(?:    .*\r?\n)+?    version: `"([^`"]+)`"")
        if (-not $match.Success) { throw "Cannot find $package version in pubspec.lock" }
        $v = $match.Groups[1].Value
        if ($package -eq 'drift') {
            $url = "https://github.com/simolus3/drift/releases/download/drift-$v/drift_worker.js"
            $target = 'web/drift_worker.js'
        } else {
            $url = "https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-$v/sqlite3.wasm"
            $target = 'web/sqlite3.wasm'
        }
        Write-Host "Downloading $package $v web asset"
        Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile "$target.tmp"
        Move-Item -Force "$target.tmp" $target
    }
    flutter build web --release
    if ($LASTEXITCODE -ne 0) { throw 'Web build failed' }
    foreach ($asset in @('sqlite3.wasm', 'drift_worker.js')) {
        if (-not (Test-Path "build/web/$asset")) { throw "Missing build/web/$asset" }
    }
} finally { Pop-Location }
