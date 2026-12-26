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

## 0.9.0 – Klassenfreigaben (Build 52)

**Vor Web- oder App-Deployment:** Migration
`supabase/migrations/202612240001_note_shares.sql` einmalig vollständig im
Supabase SQL Editor ausführen. Die Migration ist transaktional und bricht
absichtlich ab, wenn der Bucket nicht privat ist oder der Storage-Helper
`storage.allow_only_operation(text)` fehlt. Keine lokale SQLite-Migration
und keine neuen Flutter-Abhängigkeiten.

- Mitschrift öffnen → Freigabe-Symbol → eine aktive eigene Klasse explizit
  auswählen → zu teilende Seiten auswählen → Freigabe bestätigen.
  Die ausgewählten Seiten müssen bereits in der Cloud angekommen sein.
- Menü „Klassenfreigaben“: „Aus der Klasse“ zeigt fremde Freigaben;
  „Meine Freigaben“ zeigt eigene Freigaben einschließlich Widerruf.
  Mehrere Klassen sind möglich, jede erhält eine separate Freigabe.
- Eine erneute Freigabe derselben Mitschrift an dieselbe Klasse ersetzt
  die vorherige Auswahl. Die Seiten-IDs, Reihenfolge und angezeigten
  Mitschrift-Metadaten bilden einen Schnappschuss. Neue bzw. neu bearbeitete
  Seiten werden nicht automatisch freigegeben. Gelöschte Seiten werden nach
  ihrer Cloud-Synchronisierung nicht mehr angezeigt.
- Die eigene Notebook-/Entry-/Page-RLS bleibt unverändert. Nur eng
  beschränkte RPCs und eine zusätzliche Storage-SELECT-Policy für
  authentifizierte Downloads. Die Empfänger können keine fremden
  Seiten ändern, signierte Links anlegen, oder fremde Notebook-Metadaten
  aus den privaten Tabellen lesen. Beide Beteiligten benötigen die aktive
  Zugehörigkeit zur gleichen Klasse im gleichen Jahr. Bei Sperre ist der
  Zugriff unterbunden; beim Austritt des Autors, Klassenjahrwechsel oder
  Archivieren wird seine Freigabe gelöscht. Administratorrechte allein
  erlauben keinen Zugriff. Alle aktuellen Mitglieder der gewählten Klasse
  können Freigaben sehen, auch später hinzugekommene Mitglieder.
- Geteilte Seiten sind nur online lesbar; die Ansicht speichert keine
  fremden Seiten in der persönlichen SQLite-Datenbank. Sie kontrolliert
  den Zugriff beim Öffnen, Laden, Resume und periodisch. Bereits gelesene
  Inhalte, Screenshots oder außerhalb der App aufbewahrte Kopien können
  technisch nicht zurückgerufen werden. Der Besitzer kann weiterhin seine
  eigenen Bilder über seine bestehenden Rechte verwalten.
- Anfragen und Übernahme in eigene Hefte bleiben der Version 0.9.1
  vorbehalten.
- Optionaler Live-API-Test: `test_sharing.ps1` mit ProjectUrl und
  PublishableKey, drei **Testkonten** (zwei in derselben Klasse, einer in
  einer anderen Klasse) und einer neuen, ungeteilten Testmitschrift mit
  mindestens zwei synchronisierten Bildern. Das Skript teilt nur die
  erste Seite, prüft isolierten Zugriff, den verweigerten signierten Link,
  fremde Metadaten und den Widerruf, und räumt die Testfreigabe ab.
  Keine echte Schulmitschrift dafür verwenden.

### 0.9.0 – Build 53 (Hotfix)

- Empfangene Seiten verwenden explizit den authentifizierten Storage-GET
  `/object/authenticated/notebook-pages/...` mit dem aktuellen Benutzer-JWT
  und einer neuen Cache-Nonce. Die bestehende Freigabe-RLS bleibt unverändert.
- Im Viewer werden Freigabe-/RPC-Fehler und Bild-/HTTP-Fehler separat mit
  einem unkritischen Diagnosecode angezeigt und protokolliert.
- Keine zusätzliche Supabase- oder lokale Datenbankmigration. Die korrigierte
  Migration aus Build 52 muss bereits installiert sein.

### 0.9.0 – Build 54 (Hotfix)

- Direkter authentifizierter Bildabruf nutzt die zentrale, öffentliche
  Supabase-Konfiguration derselben App-Anmeldung (nicht die SDK-Header-Map,
  aus der der intern injizierte API-Key fehlen kann). Der JWT des aktuell
  angemeldeten Empfängers bleibt erforderlich; keine RLS-Änderung.
- Eindeutige, nicht personenbezogene IMG-Diagnosecodes für die einzelnen
  Validierungsfehler. Der bisherige allgemeine Datenformat-Hinweis reicht
  zur Fehlersuche nicht aus.
- Optionaler lesender Test `test_shared_read.ps1` mit einem bestehenden
  Empfängerkonto und einer bestehenden Freigabe. Kein Erstellen, Ändern oder
  Widerrufen, keine Speicherung von Bildern oder Tokens.
- Keine zusätzliche SQL-Migration und keine neuen Abhängigkeiten.

### 0.9.0 – Build 55: Klassenfreigaben im Tagesplan

Vor dem Deployment in Supabase ausführen:

1. `supabase/migrations/202612252235_note_share_download_info.sql`
   (nur falls die zuvor getestete Storage-Korrektur noch nicht angewendet wurde;
   die ALTER POLICY-Anweisung ist wiederholbar).
2. `supabase/migrations/202612252236_daily_note_shares.sql` (neue Migration).

- Unter einem Fach erscheinen direkt die verfügbaren Freigaben der eigenen
  aktiven Klasse(n) für genau das Datum, Fach und Schuljahr, inklusive Name
  des Autors, Klasse und Seitenanzahl. Das gilt auch für „Fehlende Mitschriften“,
  optionale, erledigte und zusätzliche Mitschriften.
- Ein Klick öffnet den bestehenden Online-Viewer. Die eigene Mitschrift
  bleibt offen; fremde Seiten werden nicht automatisch übernommen.
- Die Zuordnung nutzt die deterministische UUID-v5-Identität der automatisch
  angelegten Schulhefte (inklusive bis zu 64 Wiederanlage-Generationen), nicht
  deren veränderlichen Namen. Auch bereits bestehende Freigaben solcher Hefte
  werden gefunden. Manuell angelegte Hefte ohne diese eindeutige Fachkennung
  bleiben wie bisher unter „Klassenfreigaben“ erreichbar.
- Überprüft beim Öffnen, Aktualisieren, Datumwechsel, Fortsetzen und
  alle 30 Sekunden bei sichtbarer Ansicht. Unveränderte Ergebnisse lösen
  bei der periodischen Prüfung keinen Neuaufbau aus. Offline und nach
  Kontowechsel werden fremde Freigabedaten verworfen. Die eigene
  Tagesübersicht bleibt unabhängig vom Abruf der Klassenfreigaben verfügbar.
- Die neue RPC nutzt dieselben Klassen-/Schuljahr-/Sperr- und
  Live-Seiten-Prüfungen wie die bestehende Freigabe. Die Storage-Policy
  wird nicht weiter geöffnet. Keine neuen Flutter-Abhängigkeiten,
  keine lokale Datenbankmigration.
- Optionaler, lesender API-Test: `test_context_shares.ps1`. Mit einem
  Empfängerkonto die vorhandene Freigabe eines automatisch angelegten
  Fachhefts auswählen. Das Skript prüft Tages-/Fach-/Schuljahr-Zuordnung
  sowie die Abgrenzung zum nächsten Datum.

**Praxistest**
- Als Klassenkamerad eine bereits freigegebene Geographie-Mitschrift
  für einen konkreten Tag direkt im Tagesplan und ggf. in den fehlenden
  Mitschriften öffnen.
- Zu benachbarten Tagen wechseln; keine Freigabe beim falschen Datum.
- Mehrere Autoren, optionale/zusätzliche Mitschrift und Umbenennung
  eines Fachs prüfen.
- Eigene Erledigt-Zähler dürfen sich durch das Lesen nicht ändern.
- Freigabe widerrufen: nach Aktualisieren oder der nächsten Abfrage
  verschwindet sie; der Viewer darf sie nicht erneut herunterladen.
- Mit einem Konto einer anderen Klasse und offline prüfen, dass fremde
  Freigaben nicht sichtbar/abrufbar sind und eigene Daten bleiben.

### 0.9.0 – Build 56: kompakte Klassenfreigaben

- „1 Klassenmitschrift“ bzw. „N Klassenmitschriften“ ist zunächst eingeklappt.
  Erst beim Antippen werden die Namen der Klassenkameraden, Klasse und
  Seitenzahl angezeigt. Ein weiterer Tipp klappt die Liste wieder ein.
- Die Aufklappzustände sind nach Datum, Schuljahr und Fach getrennt und
  bleiben bei einem Neuaufbau der Liste für denselben Kontext erhalten.
- Gleiches Verhalten in der Tagesübersicht und bei fehlenden Mitschriften,
  auch bei optionalen, erledigten und zusätzlichen Mitschriften.
- Kein Eintrag für Fächer ohne Freigaben. Der Zähler zählt Freigaben,
  nicht Seiten. Die Zugriffskontrolle und der Online-Viewer bleiben unverändert.
- Keine neue Supabase- oder lokale Datenbankmigration; die Migrationen
  aus Build 55 müssen bereits angewendet sein. Keine neuen Abhängigkeiten.

### 0.9.1 – Build 57: freigegebene Seiten übernehmen

**Vor dem App- und Web-Update:** einmalig die neue Migration
`supabase/migrations/202612260001_note_copy.sql` im Supabase SQL Editor
ausführen. Keine Änderung der Storage-Policy oder der bisherigen
Klassenberechtigungen. Die entsprechenden Migrationen aus 0.9.0
müssen bereits angewendet sein. Lokales Schema 9 ergänzt eine
separate Herkunftstabelle; keine bestehenden Seiten werden gelöscht.
Android und Web aktualisieren, bevor erstmals kopiert wird.

- Autoren entscheiden bei jeder Freigabe mit „Übernahme in eigene Hefte
  erlauben“, ob persönliche Kopien zulässig sind. Standardmäßig aus.
  Vorhandene Freigaben zunächst weiterhin nur lesbar; durch erneutes
  Freigeben mit gesetzter Checkbox kann der Autor die Übernahme erlauben.
- Im Klassenfreigabe-Viewer öffnet „Seiten übernehmen“ die Seitenauswahl.
  Aus Tagesplan bzw. fehlenden Mitschriften ist das passende Fach, Schuljahr
  und Datum vorbelegt; aus der Freigabeliste ein eigenes Zielheft auswählen.
- Die Auswahl wird erst nach erfolgreichem vollständigem Download und
  erneuter Prüfung der Freigabe gespeichert. Pro Vorgang maximal 20
  Seiten / 80 MiB insgesamt (20 MiB je Bild).
- Persönliche Kopien sind unabhängig von der Originalfreigabe und bleiben
  offline bzw. nach deren Widerruf lesbar. Herkunft (Autor, ursprüngliches
  Datum und Quellseiten-ID) ist an der einzelnen Seite gespeichert, wird
  synchronisiert und bei Bearbeitung/Split/Undo mitgeführt. Keine fremden
  Storage-Pfade oder Zugangstokens werden in die eigene Kopie übernommen.
  Kopierte Bilder werden nicht erneut komprimiert.
- Bereits übernommene Quellseiten im selben Heft und Datum werden
  übersprungen; eine gelöschte Kopie kann erneut übernommen werden.
  Eigene Mitschrift und Erledigt-Zähler werden aktualisiert.
- Fremde Kopien können in der App nicht erneut freigegeben werden; die RPC
  weist entsprechend markierte Seiten ab. Die Zustimmung steuert die
  App-Funktion, verhindert aber keine externen Screenshots oder manuellen
  Kopien bereits lesbarer Bilder. Die Herkunft ist ein App-Herkunftshinweis,
  keine kryptografische Autorensignatur.
- Keine neuen Abhängigkeiten. Anfragen nach fehlenden Mitschriften folgen
  als separater Entwicklungsschritt.

**Praxistest**
1. Bestehende Freigabe mit beiden Konten öffnen: nur lesen.
2. Als Autor zwei Seiten erneut freigeben, diesmal mit Übernahme erlaubt.
3. Als Klassenkamerad im Tagesplan öffnen: eine Seite übernehmen und
   prüfen, ob sie beim richtigen Fach und Datum im eigenen Heft erscheint.
4. Übernommene Seite erneut auswählen: keine Dublette. Zweite Seite
   übernehmen. Auch den Weg über die Klassenfreigabeliste testen.
5. Herkunft in Übersicht und Viewer, Zuschneiden/Teilen/Undo prüfen.
   Kopie darf nicht als neue Klassenfreigabe angeboten werden.
6. Synchronisieren und am zweiten Gerät prüfen, auch offline lesen.
7. Autor widerruft: Original nicht mehr abrufbar, gespeicherte Kopien bleiben.
8. Eine Kopie löschen; Original und andere Seiten bleiben unverändert.

### 0.9.1 – Build 58: Mitschrift-Anfragen

Vor dem App-/Web-Update einmalig in Supabase ausführen:
`supabase/migrations/202612260002_note_requests.sql`. Die Migration aus
Build 57 muss zuvor installiert sein. Keine neue lokale DB-Migration, keine
geänderten Storage-Berechtigungen und keine zusätzlichen Flutter-Abhängigkeiten.

- Im Tagesplan und in „Fehlende Mitschriften“ erscheint bei offenen
  Pflicht-Mitschriften „Mitschrift anfragen“. Fach, Datum und Schuljahr sind
  fest vorgegeben. Nur passende, eigene aktive Klassen sind auswählbar.
  Der Server prüft auch den gültigen Wochenplan, den Unterrichtstag und die
  Mitgliedschaft am betreffenden Tag (maximal 366 Tage zurück).
- Klassenfreigaben → Anfragen: „Aus der Klasse“ und „Meine Anfragen“.
  Die rote Zahl beim Freigabemenü zählt die offenen Anfragen anderer
  Klassenmitglieder; Aktualisierung im üblichen 30-Sekunden-Abgleich.
- Eine Anfrage zeigt Name, Fach, Datum und Klasse, aber niemals private
  Schulhefte oder Seiten. Empfänger können ihre eigene Mitschrift zum
  passenden Datum öffnen; beim anschließenden Freigeben ist die betreffende
  Klasse vorbelegt. Seitenwahl und Zustimmung zur Übernahme bleiben freiwillig.
- Eigene Anfragen öffnen den passenden Tagesplan. Nach Erhalt kann der
  Anfragende die Anfrage selbst schließen oder zurückziehen. Eine Freigabe
  allein schließt die Anfrage nicht automatisch. Bereits vorhandene
  Freigaben/Kopien bleiben unverändert.
- Pro Person und Klasse/Fach/Datum/Schuljahr nur eine offene Anfrage.
  Wiederholte Sendungen sind idempotent. Maximal 100 offene Anfragen pro
  Person; Anfragen älter als 366 Tage werden nicht mehr angezeigt.
- Nur online. Keine Push-Benachrichtigungen oder E-Mails. Kein Freitext.
  Nur aktuelle aktive Klassenmitglieder sehen Anfragen; bei Austritt,
  Archivierung oder Schuljahrwechsel werden ausgehende Anfragen entfernt.

**Praxistest**
1. Als Konto A eine offene Pflicht-Mitschrift an einem vergangenen/aktuellen
   Unterrichtstag seit Klasseneintritt anfragen. Nochmals öffnen: „Bereits
   angefragt“. Kein zweiter Eintrag.
2. Konto B derselben Klasse: Badge bei Klassenfreigaben (spätestens nach
   30 Sekunden), Anfragen öffnen; identisches Fach/Datum/Schuljahr.
3. B öffnet die eigene Mitschrift; Freigabedialog wählt richtige Klasse.
   Seiten und Übernahme-Erlaubnis ausdrücklich auswählen, freigeben.
4. A: „Meine Anfragen“ → Tagesplan; neue Klassenfreigabe öffnen und ggf.
   übernehmen. Danach Anfrage schließen. Bei B verschwindet sie beim
   Aktualisieren. Bereits gespeicherte Seiten bleiben.
5. Mit Konto C einer anderen Klasse prüfen, dass Anfrage und Badge nicht
   sichtbar sind. Offline und nach Kontowechsel keine Anfrageliste.
6. Optionale, erledigte und zukünftige Mitschriften haben keinen Anfragebutton.
   Bestehende Freigaben, Scan, Übernahme und Synchronisierung wie bisher.

Optionaler transaktionaler SQL-Integrationstest im SQL Editor:
`supabase/tests/note_requests_check.sql` (erzeugt ausschließlich zufällige
Testdatensätze innerhalb einer zurückgerollten Transaktion).

### 0.9.1 – Build 59: optionale Mitschrift-Anfragen

Nach der Migration aus Build 58 einmalig zusätzlich in Supabase ausführen:
`supabase/migrations/202612260003_optional_note_requests.sql`.

- „Mitschrift anfragen“ erscheint nun auch bei offenen optionalen
  Mitschriften im Tagesplan. Pflicht-Mitschriften funktionieren unverändert.
- Es gelten weiterhin die Klassenzugehörigkeit, der historische Wochenplan,
  der Unterrichtstag und die bisherige Datumsgrenze. Nicht eingeplante
  zusätzliche, erledigte und explizit übersprungene Mitschriften erhalten
  keinen Anfragebutton.
- Optionale Mitschriften werden nicht zu Pflicht-Mitschriften und ändern
  weder den Erledigt-Zähler noch die Liste fehlender Pflicht-Mitschriften.
- Bestehende Anfragen/Freigaben bleiben erhalten. Nur die interne
  Berechtigungsprüfung für Anfrageziele wird ersetzt.
- Der SQL-Integrationstest unter `supabase/tests/note_requests_check.sql`
  prüft nun auch optionale Anfragen und weist nicht eingeplante Fächer ab.

**Praxistest:** Eine optionale Mitschrift aus einem bisherigen Unterrichtstag
anfragen, beim Klassenkameraden öffnen und freigeben, übernehmen und schließen.
Andere Pflicht-Anfragen bleiben funktionsfähig.

### 0.9.1 – Build 60: Freigabe mit sinnvollen Vorauswahlen

- Beim Teilen aus dem Tagesplan (auch aus „Fehlende Mitschriften“) wird der
  Kontext aus Fach-ID und Schuljahr-ID an den Freigabedialog übergeben.
  Bei einer einzigen aktiven Klasse im passenden Schuljahr wird sie
  vorausgewählt. Bei mehreren Klassen wird die eindeutige Fach-/Datum-
  Zuordnung im bestehenden Wochenplan gesucht; bei Mehrdeutigkeit oder
  fehlender Zuordnung bleibt die Auswahl offen. Andere aktive Klassen
  können wie bisher bewusst gewählt werden.
- Die Antwort auf eine Mitschrift-Anfrage bleibt auf die angefragte Klasse
  begrenzt. Beim sonstigen Teilen aus einem Heft bleibt die Klassenauswahl
  unverändert.
- „Übernahme in eigene Hefte erlauben“ ist beim Öffnen des Freigabedialogs
  standardmäßig aktiv. Sie kann deaktiviert werden; Aktualisieren setzt
  eine abgewählte Checkbox nicht zurück. Die Freigabe benötigt weiterhin
  die ausdrückliche Bestätigung inkl. Hinweis zu dauerhaften Kopien.
- Keine neue Supabase- oder lokale Datenbankmigration. Bereits bestehende
  Freigaben ändern ihre Kopiererlaubnis nicht durch das Update.

**Praxistest:** Vom Tagesplan aus eine Mitschrift öffnen und teilen,
Klassen-Vorauswahl und Checkbox prüfen. Checkbox deaktivieren,
aktualisieren und freigeben: Die Übernahme bleibt gesperrt. Mit mehreren
Klassen im selben Schuljahr muss nur eine eindeutig passende Klasse
automatisch gewählt werden. Freigaben aus Anfragen weiterhin prüfen.

### 0.9.1 – Build 61: eigene Freigaben in der Tagesübersicht

Vor dem App-/Web-Update einmalig in Supabase ausführen:
`supabase/migrations/202612260004_daily_own_share_status.sql`.

- Neben dem Erledigt-Haken erscheint ein farbiges Freigabe-Icon mit dem
  Hinweis „Mitschrift wird geteilt“, wenn mindestens eine eigene aktive
  Freigabe für dasselbe Heft und Datum existiert und noch sichtbare Seiten hat.
- Eigene Freigaben werden anhand der unveränderlichen lokalen Heft-ID und
  des Mitschriftdatums erkannt, nicht anhand des Fachnamens oder der
  Empfängerklasse. Andere Klassenfreigaben bleiben getrennt.
- Die neue RPC ergänzt den bisherigen Tages-Abgleich um eigene
  Freigabestatus. Keine weiteren periodischen Abfragen oder lokale
  Datenbankmigration. Bei unveränderter Antwort kein zusätzlicher Neuaufbau.
- Nach Freigeben und Rückkehr in die Tagesliste wird aktualisiert; bei
  Änderungen vom zweiten Gerät spätestens beim nächsten erfolgreichen
  30-Sekunden-Abgleich. Widerruf, fehlende aktive Seiten oder fehlende
  Berechtigung entfernen das Symbol. Offline keine unbestätigten Symbole.
- Bestehende Freigaben, Storage-Berechtigungen und Kopiererlaubnisse werden
  nicht geändert. Die bisherige Eingangs-RPC bleibt kompatibel.

**Praxistest:** Mitschrift freigeben, zur Tagesübersicht zurückkehren,
Freigabe-Icon neben Haken prüfen. Anderes Fach/Datum darf kein Icon erhalten.
Bei Widerruf (auch vom zweiten Gerät) muss es verschwinden; bei mehreren
eigenen Freigaben erst wenn die letzte aktive Freigabe weg ist. Eingehende
Klassenmitschriften bleiben wie gewohnt aufklappbar.
