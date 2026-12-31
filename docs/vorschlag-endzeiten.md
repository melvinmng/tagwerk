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
Zeitzonenkürzel. Die Position der Blöcke im Raster und die Regeln für zulässige
Vorschläge bleiben unverändert. Grenzfälle, die der Planer nicht anbietet,
prüft die Testsuite `SuggestionEndTimeTests` direkt am Vorschlagstext.
