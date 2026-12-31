# Persönliche Experimente sichern und abgleichen

Unter **Einstellungen → Datensicherung → Mit Passwort verschlüsseln** kannst du ein Passwort für Tagwerk-Dateien festlegen. Danach enthalten manuelle und automatische Sicherungen sowie Sicherheitskopien auch deine Experimente. Das gilt unabhängig von der Sichtbarkeit des Moduls und der Auswahl für Tagebuch und Bible Study. Bewahre das Passwort für den Gerätewechsel auf.

## Bestehende Versuche

Die lokale Datenbank behält die beiden Tabellen für Versuche und Versuchstage. Beim Update ist keine Neuauslosung und kein einmaliger Kopiervorgang erforderlich.

- Versuche ohne `drawSeed` behalten alle einzelnen Tageszeilen. Die ursprüngliche Zuordnung von A und B bleibt für jedes Paar maßgeblich.
- Lange Versuche speichern die Ziehung in `drawSeed`. Nur bearbeitete Paare haben Tageszeilen. Beide Hälften eines solchen Paares werden zusammen übertragen. Auch eine Ziehung ohne bisherige Einträge bleibt erhalten. Tagwerk errechnet die übrigen Zuordnungen bei Bedarf.
- Jeder Versuch behält seine Kennung, die ursprünglichen Formulierungen und Skalen, den Zeitplan, Bewertungen, tatsächlichen Varianten, Besonderheiten, Auslassungen, Freigaben, Konfliktmerkmale, Zeitpunkte, einen möglichen Abbruch und das Fazit. Die Auswertung wird aus den gespeicherten Angaben neu berechnet.

Tagwerk prüft die Zeiträume anhand des ersten und letzten Versuchstags. Direkt aufeinanderfolgende Versuche bleiben auch dann gültig, wenn auf dem Zielgerät noch der vorherige Routinetag gilt. Beim Wechsel von Berlin nach Los Angeles kann dort zunächst noch die letzte Variante des früheren Versuchs gelten. Um 04:00 Uhr Ortszeit wechselt der Routinetag. Geplante Versuche bleiben in der Wochenreflexion erreichbar.

Schaltest du das Modul aus, entfallen der Variantenhinweis und die Vorauswahl der Fokusdauer durch das Experiment. Die Tagesplanung berücksichtigt dann keine Versuchspuffer. Die Ziehung, alle Einträge und der Abgleich bleiben erhalten.

## Wiederherstellung

Vor dem Ersetzen zeigt Tagwerk die Anzahl der Versuche und bewerteten Tage auf beiden Seiten. Die Fragen bleiben im Vergleich verborgen.

| Inhalt der Datei | Wirkung auf diesem Gerät |
| --- | --- |
| Ältere Datei ohne `entities.experiments` oder reguläre unverschlüsselte Datei | Alle vorhandenen Versuche bleiben erhalten. |
| Verschlüsselte Datei mit Versuchsliste | Die enthaltenen Versuche ersetzen den gesamten bisherigen Bestand. Eine leere Liste entfernt auch die Tageszeilen. |
| Unverschlüsselte Datei mit eingefügter Versuchsliste | Tagwerk weist die Datei zurück. |

Vor der Wiederherstellung legt Tagwerk eine Sicherheitskopie an. Ist die Verschlüsselung auf dem Zielgerät ausgeschaltet, enthält diese Kopie keine Experimente. Du kannst den Vorgang abbrechen und zuerst die Verschlüsselung einschalten. Bei einem Fehler während der Wiederherstellung versucht Tagwerk zusätzlich, die bisherigen Versuche aus dem Arbeitsspeicher zurückzuholen. Nach einem erfolgreichen Ersetzen oder dem Beenden der App steht dieser temporäre Stand nicht mehr zur Verfügung.

## Privater iCloud-Abgleich

Der Schalter **Einstellungen → Datensicherung → iCloud-Synchronisation** steuert den Abgleich unabhängig vom Passwort für Dateisicherungen. In der privaten iCloud-Datenbank steht jeder Versuch unter `ExperimentRecord/<UUID>` als Einheit mit seinen Tagespaaren. Beim ersten Abgleich mit einem älteren Stand bleiben lokale Versuche erhalten. Nach erfolgreichem Abgleich gelten Löschungen auch auf den verbundenen Geräten.

Änderungen an verschiedenen Versuchen können zusammengeführt werden. Ändern zwei Geräte denselben Versuch unterschiedlich oder löscht eines davon einen inzwischen bearbeiteten Versuch, wartet Tagwerk auf deine Auswahl. Die Konfliktliste nennt nur **Experiment**. Die Auswahl gilt für den gesamten Versuch einschließlich aller Antworten. Bei überlappenden Zeiträumen zweier unabhängig gestarteter Versuche ohne Abbruch hält der Abgleich an. Einen laufenden oder geplanten Versuch kannst du auf seinem Gerät vorzeitig beenden und erneut abgleichen. So bleiben beide Verläufe erhalten.

Fehlgeschlagene Abfragen, unlesbare Datensätze, verwaiste Tageszeilen, doppelte Kennungen und unvollständige oder widersprüchliche Paare halten die Übertragung an. Das gilt auch, wenn dieselbe Kennung für unterschiedliche Pläne oder Ziehungen verwendet wird. Prüfe den letzten erfolgreichen Abgleich vor einem Gerätewechsel.
