param(
    [string]$Keystore = (Join-Path $env:USERPROFILE '.school-buddy\school-buddy-upload.jks'),
    [string]$KeyAlias = 'school-buddy-upload',
    [switch]$VerifyExisting
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'play_signing_tools.ps1')
$Keystore = (Resolve-Path -LiteralPath $Keystore).Path
if (-not (Test-Path -LiteralPath $Keystore -PathType Leaf)) { throw 'Upload keystore not found.' }
$keytool = Find-JdkTool 'keytool'
$jarsigner = Find-JdkTool 'jarsigner'
$envNames = @('SB_PLAY_SIGNING','SB_PLAY_KEYSTORE','SB_PLAY_KEY_ALIAS','SB_PLAY_STORE_PASSWORD','SB_PLAY_KEY_PASSWORD')
foreach ($name in $envNames) {
    if ($null -ne [Environment]::GetEnvironmentVariable($name, 'Process')) { throw "Clear existing $name before using this script." }
}
Push-Location $PSScriptRoot
try {
    $version = [regex]::Match((Get-Content pubspec.yaml -Raw), '(?m)^version:\s*([^\s]+)').Groups[1].Value
    if ($version -notmatch '^\d+\.\d+\.\d+\+\d+$') { throw 'Version/build number not found.' }
    $target = Join-Path $PSScriptRoot "school_buddy-$version.aab"
    $source = Join-Path $PSScriptRoot 'build/app/outputs/bundle/release/app-release.aab'
    if ($VerifyExisting) {
        # Only for a successfully built bundle from this exact project/version.
        if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw 'Existing AAB not found. Run a normal build first.' }
        if ((Get-Item -LiteralPath $source).LastWriteTimeUtc -lt (Get-Item pubspec.yaml).LastWriteTimeUtc) {
            throw 'The existing AAB is older than pubspec.yaml. Build the current version first.'
        }
        Write-Host "Verifying existing AAB for $version (no rebuild)."
    } else {
        # Remove stale output before building, so a failed run cannot appear successful.
        foreach ($path in @($source, $target)) {
            if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
        }
        flutter pub get
        if ($LASTEXITCODE -ne 0) { throw 'pub get failed' }
        flutter analyze --no-fatal-infos
        if ($LASTEXITCODE -ne 0) { throw 'analyze failed' }
        flutter test
        if ($LASTEXITCODE -ne 0) { throw 'tests failed' }
    }
    $secret = Read-Host 'Upload keystore password' -AsSecureString
    if ($secret.Length -eq 0) { throw 'Password cannot be empty.' }
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secret)
    try {
        $env:SB_PLAY_STORE_PASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
        $env:SB_PLAY_KEY_PASSWORD = $env:SB_PLAY_STORE_PASSWORD
    } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr); $secret.Dispose() }
    $env:SB_PLAY_KEYSTORE = $Keystore
    $env:SB_PLAY_KEY_ALIAS = $KeyAlias
    $env:SB_PLAY_SIGNING = 'true'
    $expectedPem = & $keytool -exportcert -rfc -keystore $Keystore -storetype PKCS12 -alias $KeyAlias -storepass:env SB_PLAY_STORE_PASSWORD
    if ($LASTEXITCODE -ne 0) { throw 'Cannot read upload key. Check keystore, alias and password.' }
    $expected = Get-CertFingerprint ($expectedPem -join "`n")
    if (-not $VerifyExisting) {
        flutter build appbundle --release --dart-define=SB_PLAY_STORE=true
        if ($LASTEXITCODE -ne 0) { throw 'AAB build failed' }
    }
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { throw 'AAB output missing.' }
    # Quote JVM options explicitly for Windows PowerShell.
    # An upload certificate is self-signed; do not require a public CA or timestamp.
    $verification = & $jarsigner '-J-Duser.language=en' '-J-Duser.country=US' -verify $source
    $verifyExitCode = $LASTEXITCODE
    $verifyText = $verification -join "`n"
    $verifyLog = Join-Path $PSScriptRoot 'build/play-signature-verification.log'
    $verification | Set-Content -LiteralPath $verifyLog -Encoding UTF8
    if ($verifyExitCode -ne 0 -or $verifyText -notmatch '(?im)^\s*jar verified\.\s*$' -or
        $verifyText -match '(?im)^This jar contains unsigned entries') {
        Write-Host $verifyText
        throw "AAB signature verification failed (exit code $verifyExitCode). See $verifyLog."
    }
    Write-Host "PASS: JAR signature verified (exit code $verifyExitCode)."
    if ($verifyText -match '(?i)Warning:|internal inconsistencies') {
        Write-Host "JDK warnings recorded in $verifyLog. Play Console must still validate the bundle."
    }
    $actualPem = & $keytool -printcert -rfc -jarfile $source
    if ($LASTEXITCODE -ne 0) { throw 'Cannot read AAB signing certificate.' }
    $actual = Get-CertFingerprint ($actualPem -join "`n")
    if ($actual -ne $expected) { throw 'AAB was signed with an unexpected key.' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $bundle = [System.IO.Compression.ZipFile]::OpenRead($source)
    try {
        if (-not $bundle.GetEntry('BundleConfig.pb') -or -not $bundle.GetEntry('base/manifest/AndroidManifest.xml')) { throw 'Invalid AAB structure.' }
    } finally { $bundle.Dispose() }
    Copy-Item -LiteralPath $source -Destination $target -Force
    Write-Host "PASS: AAB signature matches upload certificate."
    Write-Host "Upload certificate SHA-256: $actual"
    Write-Host "AAB: $target"
    Write-Host "File SHA-256: $((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash)"
} finally {
    foreach ($name in $envNames) { [Environment]::SetEnvironmentVariable($name, $null, 'Process') }
    Pop-Location
}
