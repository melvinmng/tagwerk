# Endzeiten von Planungsvorschlägen

Kurzansicht, Ergebnisliste, Detailblatt, Alternativen bei wartenden Aufgaben
und die Beschriftung im Tagesraster einschließlich VoiceOver verwenden dieselbe
Zeitspanne. Wie beim Speichern bestimmt der Planungskalender den Start aus Tag
und Ortszeit. Ab diesem Zeitpunkt zählt die tatsächliche Dauer. Bei einer Änderung
der Arbeitszeit gilt weiterhin die ausdrücklich vorgeschlagene Enduhrzeit.

## Abnahme auf iOS

In der Zeitzone Europe/Berlin auf Deutsch und Englisch die Anzeigen vor der
Annahme mit dem anschließend gespeicherten Block vergleichen.

| Tag 2026 | Beginn | Dauer | Ende |
| --- | --- | --- | --- |
| 29. März | 01:30 | 60 min | 03:30 |
| 29. März | 03:30 | 60 min | 04:30 |
| 25. Oktober | 01:30 | 120 min | 02:30 |
| 25. Oktober | 02:30 | 60 min | 02:30 |
| 29. März | 23:00 | 60 min | 00:00 am Folgetag |
| 25. Oktober | 23:45 | 30 min | 00:15 am Folgetag |

Am 25. Oktober kommt 02:30 zweimal vor. Der Block von der ersten bis zur
zweiten 02:30 dauert eine Stunde. Die Anzeige nennt nur Uhrzeiten, ohne
Zeitzonenkürzel. Die Regeln für zulässige Vorschläge bleiben unverändert.
Grenzfälle, die der Planer nicht anbietet,
prüft die Testsuite `SuggestionEndTimeTests` direkt am Vorschlagstext.

## Position im Tagesraster

Das Raster zählt die seit der lokalen Mitternacht verstrichenen Minuten. Für
einen Vorschlag und seinen gestrichelten früheren Umriss wird jeweils die
Startuhrzeit umgerechnet. Die Blockdauer läuft ab diesem Zeitpunkt weiter.
Für verlängerte Arbeitstage werden dagegen Beginn und Ende der bisherigen
und der vorgeschlagenen Arbeitszeit einzeln umgerechnet. Nur die zusätzlich
verfügbare Zeit wird markiert. Kalenderdaten bleiben unverändert.

Für die Sichtprüfung in Berlin einen Vorschlag von 09:00 auf 12:00 verschieben
lassen. Der Umriss muss bei 09:00 und der neue Block bei 12:00 stehen. Bei
einer Verlängerung von 03:30–18:00 auf 01:30–24:00 muss die zweite Markierung
am Tagesende abschließen. Die erste Markierung hat je nach Tag eine andere Höhe.

| Tag 2026 | Tageslänge | Rasterminute für 12:00 | Markierung 01:30–03:30 |
| --- | --- | --- | --- |
| 29. März | 23 h | 660 | 60 min |
| 30. März | 24 h | 720 | 120 min |
| 25. Oktober | 25 h | 780 | 180 min |

Diese Werte prüft `TimelineSuggestionLayoutTests` ebenso wie die Übereinstimmung
der Rasterzeiten mit der deutschen und englischen Vorschlagsbeschriftung.
