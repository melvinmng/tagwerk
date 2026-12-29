# Vorschau eigener Kalenderhinweise

Bei einem konkreten Termin zeigt „Eigene Erinnerung“ unter „Vorschau“ das Datum und die Uhrzeit des geplanten Kalenderhinweises. Das gilt sowohl für „Vorher“ als auch für „Zu einer Uhrzeit“. Liegt der berechnete Zeitpunkt bereits in der Vergangenheit, erscheint ein entsprechender Hinweis. „Hinzufügen“ bleibt in diesem Fall verfügbar.

Die Vorschau verwendet `ReminderOffset.fireDate`, dieselbe Berechnung, aus der `AlarmMapping.relativeOffset` den in EventKit gespeicherten Abstand ableitet. Maßgeblich sind der Kalender und seine Zeitzone. Bei ganztägigen Terminen zählt der Tagesbeginn. Für Terminserien bezieht sich die Vorschau auf das ausgewählte Vorkommen.

Ohne konkreten Startzeitpunkt bleibt die Vorschau relativ, etwa „1 Stunde vorher“. Bei einem Termin mit Uhrzeit bleibt eine Auswahl nach Terminbeginn gesperrt. Der bestehende Text erklärt in diesem Fall, warum sich der Hinweis nicht hinzufügen lässt.

Die Regressionstests prüfen den Jahreswechsel vom 1. Januar zurück zum 31. Dezember, den Hinweis auf einen vergangenen Zeitpunkt und die relative Vorschau in den Standardeinstellungen.
