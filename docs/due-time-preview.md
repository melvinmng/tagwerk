# Fälligkeit vor dem Verschieben prüfen

Bei „Fälligkeit ändern“ zeigt die Bestätigung den gewählten Tag und die von
`rescheduled` übernommene Uhrzeit. Mitternacht zählt als Uhrzeit. Bei ganztägigen
Aufgaben und Aufgaben ohne bisherige Fälligkeit steht dort nur das Datum.

Der Picker und die Ermittlung des Zieltags verwenden die Zeitzone des übergebenen
Kalenders. Erst danach werden die lokalen Felder für die Anzeige in einer festen
Zeitzone formatiert. So bleibt auch eine gespeicherte Uhrzeit wie 02:30 am Tag
der Berliner Zeitumstellung sichtbar. Wie ein Anbieter diese Zeit beim Speichern
auflöst, kann abweichen. Die Plantagswahl und der Speicherpfad bleiben unverändert.

## Abnahme auf iOS

In Deutsch und Englisch eine Aufgabe mit 14:30 auf einen anderen Tag verschieben.
Vor dem Bestätigen Datum und Uhrzeit prüfen, danach die Aufgabe erneut öffnen.
Mit ganztägiger Aufgabe und ohne Fälligkeit wiederholen. Bei „Einplanen“ muss
die Bestätigung auch für eine Aufgabe mit Uhrzeit nur den Plantag nennen.
