$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
if (!(Test-Path 'android/gradlew.bat')) {
    $source = Get-Content lib/main.dart -Raw -Encoding UTF8
    $pubspec = Get-Content pubspec.yaml -Raw -Encoding UTF8
    flutter create --platforms=android --org at.kuechenzauber --project-name kuechenzauber --no-pub .
    if ($LASTEXITCODE -ne 0) { throw 'Flutter create failed' }
    Set-Content -Encoding utf8 lib/main.dart $source
    Set-Content -Encoding utf8 pubspec.yaml $pubspec
    if (Test-Path test/widget_test.dart) { Remove-Item test/widget_test.dart }
}
$manifest = 'android/app/src/main/AndroidManifest.xml'
$m = Get-Content $manifest -Raw -Encoding UTF8
$m = $m -replace 'android:label="kuechenzauber"', 'android:label="Küchenzauber"'
foreach ($permission in @('INTERNET','RECORD_AUDIO','CAMERA','ACCESS_NETWORK_STATE','CHANGE_WIFI_MULTICAST_STATE')) {
    if (!$m.Contains("android.permission.$permission")) { $m = $m.Replace('<application', "<uses-permission android:name=`"android.permission.$permission`"/>`n    <application") }
}
Set-Content -Encoding utf8 $manifest $m
flutter pub get
if ($LASTEXITCODE -ne 0) { throw 'pub get failed' }
flutter analyze --no-fatal-infos lib
if ($LASTEXITCODE -ne 0) { throw 'Analyze failed' }
flutter build apk --debug --target-platform android-arm64
if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
Copy-Item 'build/app/outputs/flutter-apk/app-debug.apk' 'kuechenzauber-0.6.2.apk' -Force
