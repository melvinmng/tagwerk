# Private iCloud und Zähler

Vor dem ersten Zähler Tagwerk auf allen Geräten aktualisieren. Der Hinweis steht im Formular vor dem Speichern. Bei abgeschaltetem Abgleich bleiben die Daten lokal, bis der Abgleich wieder eingeschaltet wird.

## Kompatibilität

Der gemeinsame Datensatz bleibt ein privater `TagwerkSnapshot` mit einem versionierten Payload. Es gibt keinen neuen CloudKit-Recordtyp und keine neuen Berechtigungen. Die Versionswahl berücksichtigt Lernkarten (v2), weitere geschützte Tabellen (v3), Fokusprofile (v4) und Kombinationen oder Entscheidungen (v5). Sobald Zählerzeilen vorhanden sind, gilt v6. Ohne Zählerzeilen bestimmen die verbleibenden Tabellen und Katalogmarker die erforderliche Version.

Build 23 (`4a5229a4`) akzeptiert nur v1. Sein Decoder bricht bei v2 bis v6 vor dem Zusammenführen und Veröffentlichen ab. Das betrifft auch andere Daten im gemeinsamen Snapshot. Bei einem neu erstellten lokalen Speicher konnte Build 23 zuvor bereits die lokale Löschhistorie zurücksetzen. Die neue Fassung merkt den erforderlichen Neustart des Abgleichs separat vor und setzt die Historie erst nach erfolgreichem Lesen der kompatiblen Version zurück. Vorhandene Installationen erhalten diese Änderung erst durch ein Update.

Ein separater Kopf wie für die Buchbibliothek könnte den Versionswechsel vom übrigen Abgleich entkoppeln. Er bräuchte eine eigene Löschhistorie, Konfliktbehandlung und Wiederherstellung. Zwei unabhängige Veröffentlichungen könnten nach einem Abbruch auseinanderlaufen. Für Zähler bleibt es deshalb beim gemeinsamen Versions- und Konfliktschutz.

## Abnahme vor Auslieferung

- In der gemeinsamen CI die Tests in CloudSyncTests zu Versionsgrenzen, ausstehendem Zurücksetzen nach einem Neustart, unveränderten Anhängen und parallelen Offline-Ereignissen prüfen. Die simulierten Leser verwenden eine Versionsobergrenze und sind keine installierten Altversionen.
- CounterTests, BackupTests und ModelStoreLocationTests für Wiederöffnung, verschlüsselte Wiederherstellung und Migration prüfen. CounterUITests prüft den Hinweis auf Deutsch und Englisch. Der englische Test verwendet AX3 im Dunkelmodus.
- Auf zwei Geräten mit privatem Testkonto und synthetischen Daten den Austausch, Offline-Zählungen, einen konkurrierenden Reset und die Rückkehr nach einem Update prüfen. Zusätzlich VoiceOver, Haptik, größte Schrift, Kaltstart und CSV-Export im Systemdialog prüfen. Diese Geräteprüfungen stehen aus.
