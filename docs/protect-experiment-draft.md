# Entwurf beim Anlegen eines Experiments schützen

Unter **Erfassen → Wochenrückblick → Experiment anlegen** fragt Tagwerk bei ungespeicherten Eingaben nach, wenn du **Abbrechen** tippst oder das Formular nach unten wischst. **Weiterbearbeiten** lässt das Formular mit allen Eingaben offen. **Entwurf verwerfen** schließt es und entfernt die Eingaben.

Frage, Varianten und weitere Texte bleiben beim Wechsel zwischen Vorlagen für jede Vorlage erhalten. Startdatum, Wochentage und Dauer gelten für alle Vorlagen. Änderungen in einer anderen Vorlage lösen die Nachfrage ebenfalls aus. Ein reiner Vorlagenwechsel und das Zurücksetzen aller Felder auf ihre Vorgaben erlauben direktes Schließen.

Beim erfolgreichen Start wird das Experiment gespeichert und das Formular geschlossen. Die Nachfrage betrifft nur das Anlegen.

`PersonalExperimentsUITests` prüft Abbrechen mit Änderungen in einer anderen Vorlage, Wegwischen nach einer Zeitplanänderung und direktes Schließen nach dem Wiederherstellen der Vorgaben.
