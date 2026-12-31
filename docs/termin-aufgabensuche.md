# Aufgaben beim Verknüpfen eines Termins finden

Öffne im Termin **Mit Aufgabe verknüpfen …**. Die Suchbegriffe können aus dem Aufgabentitel, der angezeigten Liste und den angezeigten Unterprojekten stammen. Der Eintrag zeigt den Pfad unter dem Titel. So lässt sich zum Beispiel **Angebot prüfen** mit der Suche `angebot studium übungen` in der Liste **Studium** und im Unterprojekt **Übungen** finden.

Für GitHub gib die vollständige Nummer mit Raute ein, für Jira den Vorgangsschlüssel. `#42` findet keine `#420`, und `abc-7` findet `ABC-7`, aber keine `ABC-70`. Solche Suchbegriffe prüft Tagwerk direkt an der Kennung. Steht dieselbe Nummer in mehreren Repositories, grenze die Auswahl etwa mit `#42 demo/app` ein. Die Zeile zeigt die Kennung vor dem Titel und das Repository oder Projekt darunter. VoiceOver liest beides vor.

Tagwerk durchsucht nur die bereits geladenen offenen Aufgaben. Die Suche fragt GitHub und Jira nicht ab.

Jeder Begriff muss in mindestens einem der angezeigten Felder vorkommen. Die Reihenfolge der Begriffe, Groß- und Kleinschreibung sowie Akzente spielen keine Rolle. Auch ein kopierter Pfad mit Mittelpunkten zwischen den Namen funktioniert. Bei leerer Suche erscheinen die offenen Aufgaben in der üblichen Reihenfolge. Erledigte Aufgaben sind von der Auswahl ausgeschlossen.
