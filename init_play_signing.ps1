param(
    [string]$Keystore = (Join-Path $env:USERPROFILE '.school-buddy\school-buddy-upload.jks'),
    [string]$KeyAlias = 'school-buddy-upload'
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'play_signing_tools.ps1')
$Keystore = [System.IO.Path]::GetFullPath($Keystore)
if (Test-Path -LiteralPath $Keystore) { throw "Keystore already exists. Do not overwrite it: $Keystore" }
$keytool = Find-JdkTool 'keytool'
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Keystore) | Out-Null
Write-Host 'Create the School Buddy upload key. Choose a strong password and keep it safe.'
& $keytool -genkeypair -v -keystore $Keystore -storetype PKCS12 -keyalg RSA -keysize 2048 -validity 10000 -alias $KeyAlias -dname 'CN=School Buddy Upload, O=School Buddy, C=AT'
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $Keystore -PathType Leaf)) { throw 'Key generation failed.' }
Write-Host "Upload keystore: $Keystore"
Write-Host 'Back up the keystore and its password separately. Never commit or upload the private key.'
