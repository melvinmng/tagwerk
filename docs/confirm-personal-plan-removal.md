# Persönliche GitHub-Planung entfernen

Unter „Aufgaben“ → „GitHub · Ohne Projekt“ → „Persönliche Planung“ öffnet „Persönliche Planung entfernen“ einen Bestätigungsdialog. Er nennt das gespeicherte persönliche Startdatum und die gespeicherte Fälligkeit, sofern vorhanden. Entwürfe im Formular ändern diese Angaben erst beim Speichern.

Bei einem Issue ohne Projekt fällt der Eintrag aus „Aufgaben“ und der persönliche Tag aus „Planen“ weg. Der Dialog nennt diesen Tag, wenn die Aufgabe eingeplant ist. Nach der Aufnahme in ein ausgewähltes Projekt lässt sich die frühere persönliche Planung als Notiz entfernen. Projektdaten und der Tag einer weiterhin sichtbaren Projektaufgabe bleiben dabei erhalten. „Abbrechen“ schließt den Dialog und lässt das Bearbeitungsblatt geöffnet. Das Issue auf GitHub bleibt bei beiden Aktionen unverändert.

## Gezielte Prüfung auf iOS

1. Ein eigenes offenes Issue ohne Projekt mit Startdatum und Fälligkeit persönlich übernehmen und einem Tag zuweisen. Ein Datum im Formular ändern, ohne zu speichern. „Persönliche Planung entfernen“ antippen und die beiden gespeicherten Daten sowie den eingeplanten Tag im Dialog prüfen.
2. „Abbrechen“ antippen. Das Blatt und der Entwurf bleiben geöffnet. Das Blatt schließen und die gespeicherten Daten und den Tag in „Planen“ prüfen.
3. Erneut öffnen und „Entfernen“ bestätigen. Das Issue bleibt unter „GitHub · Ohne Projekt“ erreichbar, ohne persönliche Planung. Es erscheint weder als Aufgabe noch am zuvor zugewiesenen Tag. Auf GitHub den Status, die Zuweisung und die Issue-Daten prüfen.
4. Bei einem zweiten Issue nur eine Fälligkeit speichern und keinen Tag zuweisen. Der Dialog nennt die Fälligkeit ohne Startdatum und ohne Hinweis auf einen entfernten Tag. Das Issue einem ausgewählten Projekt hinzufügen, die Aufgaben aktualisieren und die persönliche Notiz entfernen. Projektdaten und eine vorhandene Einplanung des Projekt-Issues bleiben erhalten.
5. Den Dialog mit englischer App-Sprache öffnen und Texte, Datumsformat und Schaltflächen prüfen.

Die App-Tests in `PersonalIssuePlanTests` prüfen die Dialogangaben und die Behandlung einer Projektaufgabe. Die Pakettests in `GitHubTaskProviderReadTests` prüfen das lokale Entfernen mit und ohne Projekt, einschließlich der Anzahl der GitHub-Anfragen.
