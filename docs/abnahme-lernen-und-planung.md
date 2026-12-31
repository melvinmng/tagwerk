# Abnahme für Lernen, Planung und persönliche Auswertungen

Ausgangspunkt ist `2b276eec`. Die Korrekturen in `a5563821` bleiben separat. Beim Zusammenführen sind die Sicherung von Entwürfen im Wochenrückblick und in der Wochenplanung sowie der Schutz vor konkurrierenden Timeraktionen zu erhalten. Der Umfang von #773 bleibt unverändert.

## Abnahmematrix

„In Arbeit“ bezeichnet einen begonnenen Teilumfang. „Geprüft“ setzt die Prüfung über den tatsächlichen Einstieg, einen unabhängigen Review und die unten genannten Nachweise voraus. Ein einzelner getesteter Algorithmus genügt dafür nicht.

| ID | Prüffähige Reihenfolge und Abnahme | Stand |
| --- | --- | --- |
| VERB-01 | Getrennte Tagesziele im Bucheditor, Eingabe und Schritte, Einheiten, transparente Seitenzahl und Umgang mit zu wenig Zeit | In Arbeit |
| VERB-02 | Restaufwand mit aktivierter Historie, Vergleich ohne Historie, Signatur und Begründung im konkreten Tagesvorschlag | In Arbeit |
| VERB-03 | Nach VERB-04 Metadaten verschlüsselt sichern, altes Archiv erhalten, ohne PDF wiederherstellen, identische PDF per Hash zuordnen und Umfang anzeigen | Offen |
| VERB-04 | Alten Einzelplan verlustfrei übernehmen, mehrere Pläne unabhängig bearbeiten und privat synchronisieren, Titel und Kapitel global finden, Lesegewohnheit ableiten | In Arbeit |
| VERB-05 | Lokale Nächte einmalig und wiederholbar migrieren, Backup und privaten Abgleich prüfen, Health-Zugriffe getrennt freigeben, Dauer und Regelmäßigkeit im Rückblick | In Arbeit |
| VERB-06 | Gerade Laufzeiten und 1–7 Wochentage, bestehende Versuche mit Ergebnissen sichern und abgleichen, Fokusdauer passend zur Variante vorschlagen | Offen |
| VERB-07 | Nur freigegebene lokale Helfer für Aufgaben, Notiz, Mail und Tagesübersicht offline anbieten, Sperren und Fehler mit Testmodell und am Gerät prüfen | Offen |
| VERB-08 | Nach VERB-02 sieben Tage im vierten Schritt zeigen, Fälligkeiten zuordnen, nach Wochenansicht zu Schritt fünf und Abschluss gelangen | Offen |
| NEU-01 | Nach Lernkern, VERB-04 und NEU-07 Ziele und Stoff mit Quellen sichern, gegen freie Zeit samt Puffer rückwärts planen, Defizite, Tagesplanung, Fokusbewertung, optionale Fragen nach Freigabe prüfen | Lernkern in Prüfung |
| NEU-02 | Eindeutige lokale Serien-, Aufgaben-, Kontakt- und Wartezuordnung ohne Teilnehmeradressen, Briefing und Nachbereitung, einmaliger lokaler Abschluss und gezielter Remote-Retry | Offen |
| NEU-03 | Nach VERB-05/06 paarweise Tages- und Wochensignale mit Median, IQR, Spearman, Intervall, Stichprobe und Lücken prüfen, Kausalitätswarnung, Versuchsentwurf und lokaler CSV/JSON-Export | Offen |
| NEU-04 | Lernkern in getrennte eigene Decks einbinden, Quellen und Fälligkeiten, Tagesstart und Widget, Markdown/CSV/JSON-Rundlauf, Sicherung und Konflikte prüfen | Lernkern in Prüfung |
| NEU-05 | Profile mit Zeit, Quellen, Last und lokalen Ausnahmen gemeinsam umschalten, Fokusfilter und Kontrollzentrum, Entzug und Zweitgerät ohne Tokenübertragung prüfen | Offen |
| NEU-06 | Optionales Entscheidungsprotokoll mit Referenzen, geschütztem Review und budgetierter Erinnerung, Kalibrierung erst mit genügender Fallzahl, Sicherung und Abgleich | Offen |
| NEU-07 | Nettokapazität und kumulierte Fristen samt fehlenden Schätzungen, Wiederholungen und Zeitumstellung, dann Kalender- und Projektansicht mit Engpasstagen und Aktionen | Kern in Arbeit |
| NEU-08 | Nach VERB-03/04 PDF an Startseite öffnen und Position sichern, Zitat mit Seite, Aufgabe und bestätigte Zusammenfassung, Lesezeit im Fokus, Kalibrierung und QuickLook prüfen | Offen |
| NEU-09 | Relative Fristen samt Wochenenden und Feiertagen prüfen, Vorschau, Abwahl, Duplikatwarnung, bestätigte Folgeaufträge mit Teilfehlern und Sammelrücknahme, Vorlagen sichern | Offen |
| NEU-10 | Projekt- und Wochenfakten über Positivliste als Markdown oder Text ausgeben, Blöcke abwählen, Vorschau vor Export und optionaler Verdichtung prüfen | Offen |

## Gemeinsame Prüfungen

- Lokale Nutzung, vorhandene Modulschalter, Deutsch und Englisch, VoiceOver und größte dynamische Schriftgröße gehören zu jedem neuen Einstieg.
- Persistente Änderungen brauchen eine Beschreibung des alten und neuen Formats sowie Tests für alte Daten, erneute Migration, Fehler, Wiederherstellung und Konflikte. Gerätespezifische Freigaben bleiben lokal.
- Nur synthetische Testdaten verwenden. Keine Inhalte in Telemetrie aufnehmen. Externe Modellaufrufe, Health-Zugriffe und externe Schreibaktionen benötigen die jeweilige ausdrückliche Freigabe in der App. Remote-Fehler mit Testdiensten prüfen und bereits erfolgreiche Schritte bei Wiederholung aussparen.
- Für jede Lieferung Quellstand, unabhängige Befunde, ausgeführte Tests und ausstehende Simulator- oder Geräteprüfungen getrennt ausweisen.

## Nachweise

- NEU-01/04, `023c9285` – Erste Fassung des versionierten Wiederholungszustands. Der Review fand feste Obergrenzen für Intervall und Lernfaktor sowie Lücken bei ungültigen Archivdaten. Die Korrektur und die Ausführung der Tests stehen aus.
