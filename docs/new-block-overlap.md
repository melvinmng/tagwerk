# Terminkollisionen beim Anlegen eines Zeitblocks

Die Tagesansicht prüft im Formular „Zeitblock“ den Zeitraum vom gewählten Beginn bis zum angezeigten Ende. Ohne Dauer gelten 60 Minuten. Bei einem Treffer erscheint der Terminname, bei mehreren die Anzahl. „In Kalender“ bleibt verfügbar.

Die Prüfung berücksichtigt alle von `PlanningModel.overlap` gelesenen Kalender. Ganztägige Termine und Termine, die nur an den Block angrenzen, zählen nicht.

## Manuelle Prüfung

1. Einen ganztägigen Termin sowie Termine von 13:30 bis 14:00 und von 15:00 bis 16:00 anlegen.
2. Einen Block um 14:00 ohne Dauer beginnen. Bis 15:00 erscheint kein Hinweis.
3. Auf 90 Minuten verlängern. Der Hinweis nennt den zweiten Termin.
4. Den Beginn auf 13:45 ändern. Der Hinweis nennt zwei Termine.
5. „In Kalender“ wählen und den gespeicherten Block von 13:45 bis 15:15 prüfen.
