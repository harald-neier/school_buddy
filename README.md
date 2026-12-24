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

## Cloud-Konto (0.2.0)

Optional über das Kontosymbol. Lokale Daten bleiben unverändert und werden noch nicht synchronisiert. Supabase wird erst beim Öffnen des Kontobereichs initialisiert. Die öffentliche Projektkonfiguration ist im Client enthalten.

Im Supabase SQL Editor die Migration `supabase/migrations/202612140001_initial.sql` einmalig ausführen. E-Mail-Bestätigung aktiv lassen. Unter Authentication / Email Templates / Confirm signup den Bestätigungscode `{{ .Token }}` in die Vorlage aufnehmen (statt eines Bestätigungslinks für diesen Test). Der Standard-Maildienst kann Empfänger einschränken; zunächst ein im Dashboard manuell bestätigtes Testkonto verwenden oder eigenes SMTP konfigurieren. Passwort-Reset, automatische Profilerstellung und Synchronisierung folgen separat. Keine echten Schülerdaten für die Server-Tests verwenden. Die lokale Datenbank ist weiterhin geräteweit, nicht kontogetrennt.

## Web (0.2.1)

Run `powershell -ExecutionPolicy Bypass -File .\build_web.ps1` to fetch the
SQLite WASM and Drift worker matching pubspec.lock and build the web release.
The script requires access to the upstream GitHub releases. Deploy build/web
only after the script succeeds. Web database initialization errors are shown
in the app instead of escaping during widget construction. Browser storage
is local to the origin and is not cloud synchronization.

## 0.2.2 – Benutzerverwaltung
Registrierung mit Link oder OTP, erneutes Senden mit 60-Sekunden-Countdown,
Passwort-Wiederherstellung per OTP und Web-Callback. In Supabase muss auch die
Reset-password-Mail `{{ .Token }}` enthalten. PKCE-Links benötigen den Browser,
in dem die Anfrage gestartet wurde; geräteübergreifend den OTP verwenden.
Native Apps verwenden für Links die Webadresse. Native Deep Links sind noch
nicht eingerichtet. Lokal gespeicherte Hefte bleiben unabhängig vom Konto.

## 0.3.0 – Cloud-Datenbank (Grundlage)
Die initiale Migration aus 0.2.0 enthält bereits die drei Cloud-Tabellen und
RLS. Falls noch nicht ausgeführt, zuerst 202612140001_initial.sql ausführen.
Danach einmalig 202612150001_cloud_foundation.sql im Supabase SQL Editor
vollständig ausführen. Im angemeldeten Kontobereich Cloud-Datenbank prüfen.
Der Test ist ausschließlich lesend; lokale Hefte werden nicht übertragen.
Die lokale Datenbank bleibt geräteweit. Keine echten Schülerdaten für Tests.
Hard-Deletes durch normale Clients sind gesperrt; gelöschte Datensätze bleiben
als Tombstones erhalten. Eltern-Löschung wird bei der Statusabfrage berücksichtigt.
Die spätere Synchronisierung muss Konflikte, Eltern-Löschung, lokale Kontotrennung,
serverseitige Änderungsreihenfolge und Storage-Bereinigung gesondert behandeln.
Keine Freigaben oder automatische Synchronisierung in dieser Version.

## 0.4.0 – Cloud storage diagnostic
The existing private notebook-pages bucket and owner-prefix policy from the initial migration are reused. Account > Cloud-Bildspeicher testen selects a test image, compresses it to JPEG (long edge max 2400 px, quality 90), uploads it under the authenticated user's test prefix, downloads and compares bytes, and removes it explicitly. No notebook metadata is uploaded. Delete test objects before leaving; interrupted sessions may leave test objects in Storage. No automatic synchronization or persistent retry queue yet. The progress indicator is indeterminate. Check bucket and policies using supabase/tests/storage_check.sql; cross-account access must be tested separately via Storage API.

## 0.4.1 – Intelligente Bildkomprimierung
Geeignete JPEG-Originale (max. 2400 px, normale EXIF-Ausrichtung, max. 20 MB)
bleiben unverändert, wenn die Neukodierung keinen Größenvorteil bringt.
Andere Formate und gedrehte oder zu große Bilder werden wie bisher als JPEG
aufbereitet. Dabei kann die Datei größer werden. Die Testansicht zeigt die
prozentuale Größenänderung. Keine Änderungen an Supabase oder Synchronisierung.

## 0.4.2 – Adaptive Bildaufbereitung
Kleine JPEG/PNG/WebP-Originale bis 512 KiB ohne EXIF-Korrektur bleiben unverändert, auch oberhalb von 2400 Pixeln. Größere Bilder werden bei Bedarf verkleinert und als JPEG mit 90/85/80 Prozent kodiert. Geeignete kleinere Originale bleiben erhalten. Dateiendung und MIME folgen dem Ergebnis. Diagnose zeigt Format, Auflösung und EXIF-Ausrichtung.

### 0.5.1
Vor dem Deployment `supabase/migrations/202612160002_organization.sql` einmalig im SQL Editor ausführen. Schulen, Schuljahre und Klassen werden ausschließlich über geschützte Admin-RPCs verwaltet. Klassenwechsel ins nächste Schuljahr erfolgt über Bearbeiten (Name und Schuljahr ändern); ID bleibt erhalten. Archivierung statt Löschung. Mitgliedschaften und QR-Codes folgen in 0.5.2; bestehende Zugriffssperren bleiben unverändert.

### 0.5.2
Migration `202612160003_memberships.sql` ausführen. In Schulen & Klassen auf eine Klasse tippen, um Einladungen und Mitglieder zu verwalten. QR-Scanner auf unterstützten Plattformen, manuelle Eingabe überall. Schulheftzugriff bleibt bis 0.5.3 gesperrt. QR-Code ist ein vertraulicher, wiederverwendbarer Einladungsschlüssel. Widerruf verhindert neue Beitritte, entfernt keine Mitglieder.

### 0.5.3
Run migration `202612160004_notebook_access.sql`. Local notebooks use a separate database per authenticated user; legacy unassigned local data is not imported. Offline access uses a 24-hour local lease, renewed by successful RPC checks. It is not cryptographically tamper-resistant; device storage is not encrypted by this release. Session checks run every 30 seconds while notebooks are open and on resume. Cloud synchronization is not implemented. Admin storage diagnostics remain allowed; notebooks require membership even for admins. Run `test_access.ps1` with project URL and publishable key to repeat selected negative API checks.

### 0.5.4
Keine SQL-Migration. Admin-Klassenbeitritt, automatische Aktualisierung der Zugriffsansicht, SafeArea und farbige Schulhefte.

### 0.5.5
- Separate login and persistent responsive navigation.
- Central access status and larger document previews with move buttons.

### 0.5.6
- Einstellungen mit Anzeigenamen in Supabase Auth user_metadata (keine Rollen darin speichern).
- Admin-Benutzerkarten, Suche, Filter und Detaildialog; Schulorganisation als hierarchisches Raster.
- QR-PNG teilen; separater Download im Browser und auf Desktop.
- Berechtigungsprüfung vor Menü-, Heft-, Mitschrift- und Seiten-Navigation; zusätzlich bei Verbindungsänderung.
- Migration `supabase/migrations/202612170001_user_profiles.sql` vor Deployment ausführen.
- Neue Flutter-Abhängigkeiten: `flutter pub get` aktualisiert pubspec.lock. Build und Plattformtests erforderlich.

### 0.5.7
- Benutzerverwaltung: Abstände, gegliederte Details, lokale Datumsformatierung und Bestätigung vor Sperrung.
- Klasseneinladungen: lokaler QR-Bildimport über Dateiauswahl und zxing2.
- Keine SQL-Migration.

### 0.6.0
Run `supabase/migrations/202612170002_curriculum.sql` before deployment. Administrators manage school subjects and class-specific versioned weekly plans from class details, and school holidays from the school organization. Members can read their weekly plan online. No automatic notebook generation yet. Existing plans are append-only; changes after the initial plan must start in the future. Holiday entries and subject display metadata remain editable.

## 0.8.1 – Seitenbearbeitung (Build 50)

- In der Scan-Vorschau sowie bei gespeicherten Seiten: Drehen (90°),
  Zuschneiden und horizontales Aufteilen mit bis zu drei verschiebbaren
  Trennlinien (vier Teile). Weitere Teilungen sind anschließend möglich.
- Vorschau jedes Ergebnisses mit eigener Datumswahl im selben Schulheft.
  Fehlende Tagesmitschrifts-Einträge werden angelegt; schon vorhandene
  werden nach der Logik der Tagesübersicht wiederverwendet.
- Änderungen an bestehenden Seiten sowie ganze Scan-Stapel werden lokal
  in einer SQLite-Transaktion gespeichert. Abbrechen vor dem Übernehmen/Speichern
  verändert die Datenbank nicht.
- Originale bearbeiteter Seiten bleiben in der lokalen, kontospezifischen
  Bearbeitungshistorie. Über das Bearbeitungsmenü eines Teils lässt sich die
  gesamte Bearbeitung rückgängig machen, solange alle Teile noch existieren.
  Neuere Bearbeitungen eines Teils zuerst rückgängig machen. Originale und
  Undo-Historie werden bewusst nicht auf andere Geräte übertragen.
- Bearbeitete Seiten erhalten neue IDs. Alte IDs werden ausgeblendet und erst
  nach bestätigtem Upload der Ersatzseiten als Cloud-Tombstones veröffentlicht;
  die bestehende Synchronisierung übernimmt die neuen Seiten.
- Lokale SQLite-Schemaerweiterung erfolgt automatisch. Keine Supabase-Migration,
  keine neuen Flutter-Abhängigkeiten.

### Build 51
- Einzelne Teile vor dem Übernehmen über den Mistkübel entfernen oder wiederherstellen.
- Mindestens ein Teil muss erhalten bleiben. Das vollständige Original bleibt für die lokale Wiederherstellung erhalten.
- Keine Datenbankmigration.
