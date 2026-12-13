# School Buddy 0.1.1

Local prototype: notebooks, dated entries, image import, mobile camera, page order, zoom and offline SQLite storage. No cloud or sharing yet. Images are stored as SQLite BLOBs for this prototype; migrate to separate file storage before large-scale use. Web requires Drift WASM/worker setup and is not supported in this release. Native platform builds require verification. No automatic document edge detection yet.

Windows PowerShell: `flutter pub get`, `flutter analyze`, `flutter test`, `flutter run -d windows`. Android APK: `powershell -ExecutionPolicy Bypass -File .\build_apps.ps1`.

0.1.1 restores the clean School Buddy project and adds 8 logical pixels between page rows. Scanner deferred until the restored build is verified.
