# Fälligkeiten mit Uhrzeit in der Wochenplanung

Im Schritt „Fälligkeiten der neuen Woche“ zeigt Tagwerk das Datum und die hinterlegte Uhrzeit einer Aufgabe im lokalen Zeitformat. Innerhalb eines Tages stehen Aufgaben mit Uhrzeit chronologisch zuerst. Danach folgen Aufgaben mit der Kennzeichnung „Ohne Uhrzeit“ und die Kalender-Deadlines des Tages. Bei Kalender-Deadlines zeigt die Wochenplanung das Datum.

Wenn eine Aufgabe heute fällig war und ihre Uhrzeit verstrichen ist, erscheint sie unter „Überfällig“ mit dem Hinweis „Heute überfällig“. Die Anzeige prüft die Uhrzeit bei geöffnetem Schritt minütlich. Aufgaben ohne Uhrzeit sowie Kalender-Deadlines gelten ab dem nächsten Kalendertag als überfällig.

Die Regressionstests decken die Reihenfolge über mehrere Tage, eine explizite Fälligkeit um Mitternacht und den Wechsel des Status nach Ablauf der Uhrzeit und beim Tageswechsel ab.
