# School Buddy 0.1.1

Local prototype: notebooks, dated entries, image import, mobile camera, page order, zoom and offline SQLite storage. No cloud or sharing yet. Images are stored as SQLite BLOBs for this prototype; migrate to separate file storage before large-scale use. Web requires Drift WASM/worker setup and is not supported in this release. Native platform builds require verification. No automatic document edge detection yet.

Windows PowerShell: `flutter pub get`, `flutter analyze`, `flutter test`, `flutter run -d windows`. Android APK: `powershell -ExecutionPolicy Bypass -File .\build_apps.ps1`.

0.1.1 restores the clean School Buddy project and adds 8 logical pixels between page rows. Scanner deferred until the restored build is verified.

### Dokumentenscanner (0.1.2)
Android: Google ML Kit Document Scanner, bis zu zehn Seiten pro Scan. Die
Scan-Oberfläche bietet automatische Erkennung, Zuschnitt und Bildbearbeitung.
Google Play-Dienste können beim ersten Start Scanner-Komponenten herunterladen.
Die Bilder werden lokal als JPEG in der bestehenden Datenbank gespeichert.
Foto und Galerie bleiben als Alternativen verfügbar. Andere Plattformen behalten
vorerst ihre bisherigen Importfunktionen.

### 0.1.4
Reader: pinch zoom, double tap, pan while zoomed, horizontal swipe at base scale, and reset zoom button.
