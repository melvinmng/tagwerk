# Abnahme für Lernen, Planung und persönliche Auswertungen

Ausgangspunkt ist `2b276eec`. Die Korrekturen in `a5563821` bleiben separat. Beim Zusammenführen sind die Sicherung von Entwürfen im Wochenrückblick und in der Wochenplanung sowie der Schutz vor konkurrierenden Timeraktionen zu erhalten. Der Umfang von #773 bleibt unverändert.

## Abnahmematrix

„In Arbeit“ bezeichnet einen begonnenen Teilumfang. „Geprüft“ setzt die Prüfung über den tatsächlichen Einstieg, einen unabhängigen Review und die unten genannten Nachweise voraus. Ein einzelner getesteter Algorithmus genügt dafür nicht.

| ID | Prüffähige Reihenfolge und Abnahme | Stand |
| --- | --- | --- |
| VERB-01 | Getrennte Tagesziele im Bucheditor, Eingabe und Schritte, Einheiten, transparente Seitenzahl und Umgang mit zu wenig Zeit | b659dc84 und 3ea11516, iOS offen |
| VERB-02 | Restaufwand mit aktivierter Historie, Vergleich ohne Historie, Signatur und Begründung im konkreten Tagesvorschlag | 6cecb6d9, Nachprüfung offen |
| VERB-03 | Nach VERB-04 Metadaten verschlüsselt sichern, altes Archiv erhalten, ohne PDF wiederherstellen, identische PDF per Hash zuordnen und Umfang anzeigen | 0b2c9342 und a60986dc, Nachprüfung und iOS offen |
| VERB-04 | Alten Einzelplan verlustfrei übernehmen, mehrere Pläne unabhängig bearbeiten und privat synchronisieren, Titel und Kapitel global finden, Lesegewohnheit ableiten | bc86a5ce, a60986dc und 7d70ab6e, Nachprüfung und iOS offen |
| VERB-05 | Lokale Nächte einmalig und wiederholbar migrieren, Backup und privaten Abgleich prüfen, Health-Zugriffe getrennt freigeben, Dauer und Regelmäßigkeit im Rückblick | 188f83c6, Health und Rückblick in Arbeit |
| VERB-06 | Gerade Laufzeiten und 1–7 Wochentage, bestehende Versuche mit Ergebnissen sichern und abgleichen, Fokusdauer passend zur Variante vorschlagen | a0749d2b, Sicherung und Abgleich in Arbeit |
| VERB-07 | Nur freigegebene lokale Helfer für Aufgaben, Notiz, Mail und Tagesübersicht offline anbieten, Sperren und Fehler mit Testmodell und am Gerät prüfen | b3fcb491, Review, iOS und Modellprüfung am Gerät offen |
| VERB-08 | Nach VERB-02 sieben Tage im vierten Schritt zeigen, Fälligkeiten zuordnen, nach Wochenansicht zu Schritt fünf und Abschluss gelangen | Kalenderanbindung und UI in Arbeit |
| NEU-01 | Nach Lernkern, VERB-04 und NEU-07 Ziele und Stoff mit Quellen sichern, gegen freie Zeit samt Puffer rückwärts planen, Defizite, Tagesplanung, Fokusbewertung, optionale Fragen nach Freigabe prüfen | 4c19e3b7, Speicherung und Editor in Arbeit, danach Kapazitäts- und Fokusansicht |
| NEU-02 | Eindeutige lokale Serien-, Aufgaben-, Kontakt- und Wartezuordnung ohne Teilnehmeradressen, Briefing und Nachbereitung, einmaliger lokaler Abschluss und gezielter Remote-Retry | 48293b6e, Briefing und Notiz, [Nachbereitung](aufgaben-stapelerstellung.md) am Termin angebunden, Review und iOS offen |
| NEU-03 | Nach VERB-05/06 paarweise Tages- und Wochensignale mit Median, IQR, Spearman, Intervall, Stichprobe und Lücken prüfen, Kausalitätswarnung, Versuchsentwurf und lokaler CSV/JSON-Export | 2e5fc756, Datenanbindung und UI offen |
| NEU-04 | Lernkern in getrennte eigene Decks einbinden, Quellen und Fälligkeiten, Tagesstart und Widget, Markdown/CSV/JSON-Rundlauf, Sicherung und Konflikte prüfen | a2bd3e7c, Persistenz in Arbeit |
| NEU-05 | Profile mit Zeit, Quellen, Last und lokalen Ausnahmen gemeinsam umschalten, Fokusfilter und Kontrollzentrum, Entzug und Zweitgerät ohne Tokenübertragung prüfen | Lokale Profile in Arbeit |
| NEU-06 | Optionales Entscheidungsprotokoll mit Referenzen, geschütztem Review und budgetierter Erinnerung, Kalibrierung erst mit genügender Fallzahl, Sicherung und Abgleich | Modell und geschützter Einstieg in Arbeit |
| NEU-07 | Nettokapazität und kumulierte Fristen samt fehlenden Schätzungen, Wiederholungen und Zeitumstellung, dann Kalender- und Projektansicht mit Engpasstagen und Aktionen | 4a0144a3, Kalenderanbindung und Risikoansicht offen |
| NEU-08 | Nach VERB-03/04 PDF an Startseite öffnen und Position sichern, Zitat mit Seite, Aufgabe und bestätigte Zusammenfassung, Lesezeit im Fokus, Kalibrierung und QuickLook prüfen | Reader und Zitate in Arbeit |
| NEU-09 | Relative Fristen samt Wochenenden und Feiertagen prüfen, Vorschau, Abwahl, Duplikatwarnung, bestätigte Folgeaufträge mit Teilfehlern und Sammelrücknahme, Vorlagen sichern | 7960444f, Vorlagen und Vorschau, Sicherung in Arbeit, Ausführung und Rücknahme offen |
| NEU-10 | Projekt- und Wochenfakten über Positivliste als Markdown oder Text ausgeben, Blöcke abwählen, Vorschau vor Export und optionaler Verdichtung prüfen | 156070ec, Review und iOS offen |

## Gemeinsame Prüfungen

- Lokale Nutzung, vorhandene Modulschalter, Deutsch und Englisch, VoiceOver und größte dynamische Schriftgröße gehören zu jedem neuen Einstieg.
- Persistente Änderungen brauchen eine Beschreibung des alten und neuen Formats sowie Tests für alte Daten, erneute Migration, Fehler, Wiederherstellung und Konflikte. Gerätespezifische Freigaben bleiben lokal.
- Nur synthetische Testdaten verwenden. Keine Inhalte in Telemetrie aufnehmen. Externe Modellaufrufe, Health-Zugriffe und externe Schreibaktionen benötigen die jeweilige ausdrückliche Freigabe in der App. Remote-Fehler mit Testdiensten prüfen und bereits erfolgreiche Schritte bei Wiederholung aussparen.
- Für jede Lieferung Quellstand, unabhängige Befunde, ausgeführte Tests und ausstehende Simulator- oder Geräteprüfungen getrennt ausweisen.

## Nachweise

- NEU-01/04, `023c9285` und `2d2b6a1d` – Nach dem Review wurden feste Obergrenzen für Intervall und Lernfaktor entfernt und die Prüfung ungültiger Archivdaten verschärft. Elf isolierte Wiederholungstests unter Linux bestanden. Beim zweiten Review keine weiteren belegten Fehler am Algorithmus. Die erste Fassung hatte keinen produktiven Speicherpfad.
- VERB-01/03/04, `b659dc84`, `3ea11516`, `bc86a5ce`, `0b2c9342` – Sechs Entwurfs-, zwei Leseplan- und drei Archivtests unter Linux bestanden. Die Zeiteingabe lebt im Entwurf. Die dauerhafte Planung verwendet weiterhin ganze Seiten. Details zur Migration von Einzelplänen und zur Wiederverknüpfung der PDF-Dateien stehen in [Parallele Lesepläne](parallel-reading-plans.md). Die neue Cloud-Version setzt aktualisierte Clients voraus.
- VERB-02, `8ce4a417`, `ff9f8efd`, `6cecb6d9` – Die Reviews fanden falsche Tagesbezüge für wiederkehrende Aufgaben und veraltete Restwerte bei manuellen und abgelehnten Vorschlägen. Zwei Korrekturen mit Regressionstests liegen vor. 85 Tests der Planungseingabe und 91 des Tagesplaners bestanden im isolierten Linux-Paket. Die Lokalisierungsfunktion wurde dort durch die Ausgabe des Ausgangstextes ersetzt. Die Korrekturen im App-Target sind damit nicht ausgeführt.
- NEU-07, `f2524fa8` – 14 isolierte Prognosetests bestanden. Nach dem Review korrigiert `4a0144a3` abgesagte Termine, tagesübergreifende Vorarbeit für Wiederholungen, Fristen mit Uhrzeit und Überlauf. 20 isolierte Prognosetests bestanden auf diesem Stand. [Lernplan und Annahmen](lernplan-core.md) beschreibt die darauf aufbauende Rückwärtsrechnung.
- VERB-05/06 – [Schlafverlauf](schlaf-verlauf.md) beschreibt die Übernahme aus den bisherigen Einstellungen. Bei älteren Nächten ist die ursprüngliche Zeitzone unbekannt. Für Versuche müssen bestehende Tageszeilen sowie der Zufallsstartwert neuer, erst bei Bedarf berechneter Paare erhalten bleiben.
- NEU-03/04/10 – Acht isolierte Statistiktests, 23 Tests zum [Kartenaustausch](lernkarten-austausch.md) und zehn Tests zur Statusvorschau unter Linux bestanden. Das Statistikintervall setzt unabhängige Beobachtungen voraus. Im Statusentwurf bleiben nicht sicher freigebbare Aufgabentitel ausgeschlossen.
- NEU-02/09, `3224f48a` – Zehn isolierte Tests des gemeinsamen Auftragsablaufs bestanden. Ein unklarer externer Schreibausgang sperrt die automatische Wiederholung. Die dauerhafte Protokollierung und die Rücknahme lokaler Aufgaben sind eigene Prüfschritte.
- Alle Linux-Prüfungen verwenden ausgewählte Quelldateien und synthetische Daten. SwiftUI, SwiftData, Apple-Dienste und VoiceOver müssen gesondert geprüft werden. Der [gezielte iOS-Lauf](https://github.com/melvinmng/tagwerk/actions/runs/53000099846) betrifft nur `f6adc56b` und die Einstiege Bücher, Tagesplanung, Versuchslaufzeit und Projektstatus.
- VERB-03/04 – Nach dem Review hält `a60986dc` bei einem späten Fehler den vorherigen Finanzstand für die Rücknahme nur im Arbeitsspeicher. Fehlende Originaldateien blockieren andere Buchübertragungen nicht mehr. Die neuen Tests für Rücknahme, erneute Verknüpfung und parallele Übertragung brauchen SwiftData und den iOS-Testhost. Für Suche und Gewohnheiten bestanden 92 isolierte Tests auf `7d70ab6e`.
- VERB-07 – Lokale Helfer verwenden eine eigene strukturierte Vorschau und einzeln bestätigte Änderungen. Eine Überlänge löst einen Modellfehler aus. Die Eingabe wird weder gekürzt noch automatisch weitergeleitet. Die Vorschau wurde unter Linux mit zehn Aufgaben und bis zu 19.680 UTF-8-Bytes geprüft.
- NEU-02/09 – Vier isolierte Tests des Briefings und sechs Tests der Datumsberechnung bestanden. Der lokale Serienindex umfasst über den Termineinstieg verknüpfte Notizen. Feiertage werden je Vorlage hinterlegt. Die Vorschau erzeugt noch keine Aufgaben.
