# Küchenzauber 0.2.2
Android Flutter App mit optionalem Family Link. Build: `./build_apps.ps1`. APK im Projekt-Root. Neu: App-Icon und erweiterte Dekagramm-Erkennung. Nicht in dieser Umgebung kompiliert.

0.3.0: Kochmodus, lokale Fortsetzung, Timer, Vorlesen und einzelne Sprachbefehle. Timer alarmiert nur bei geöffneter App.

0.3.2: Sprachbefehle auch aus Zwischenergebnissen, sichtbarer Erkennungstext und Mikrofonstatus, Wiederholungsversuche bei Erkennungsfehlern. Gerätetest ausstehend.

## 0.4.0 – Rezepttransfer
Im Menü oben rechts Import oder Export wählen. Export über Android-Teilen (einzelne, mehrere oder alle Rezepte). JSON UTF-8, Formatversion 1. Import prüft die gesamte Datei vor dem Speichern; gleiche IDs oder Namen werden übersprungen. Keine Kopplungsdaten, Favoriten oder Kochfortschritte im Export. Bei Kopplung werden neue Rezepte über die bestehende Warteschlange synchronisiert. Import ist bei Family Link nicht atomar; bei einem Fehler können bereits übernommene Rezepte erhalten bleiben.

### 0.6.0 – Editor-Vorschau
Schritte erhalten beim Speichern stabile IDs, optionale Voraussetzungen, geschätzte Minuten und eine Kennzeichnung für passive Wartezeit. Der Editor prüft explizite und stranginterne Abhängigkeiten auf Zyklen. Bestehende Rezepte werden beim Bearbeiten und Speichern ergänzt. Der Kochmodus verwendet bis 0.6.1 weiterhin die bisherige Strangsteuerung; neue Voraussetzungen sind noch nicht wirksam. Nicht als produktives Release verwenden, bevor die Ablaufsteuerung getestet ist.
