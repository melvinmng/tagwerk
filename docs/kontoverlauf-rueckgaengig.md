# Gelöschten Kontostand wiederherstellen

„Rückgängig“ erscheint erst, wenn der Kontostand erfolgreich gelöscht und die Änderung gespeichert wurde. Die Aktion stellt Betrag, Datum, Kennung und Erstellungszeit wieder her. Ein Stand auf einem anderen Konto am selben Tag oder auf demselben Konto an einem anderen Tag bleibt unberührt.

Ist der Tag auf diesem Konto inzwischen belegt, bleibt der aktuelle Betrag erhalten. Bei einem fehlenden Konto, einem Konflikt oder einem Speicherfehler zeigt die App einen Hinweis ohne Aktion. Offene Änderungen im gemeinsam genutzten Datenkontext verhindern den Schreibvorgang, damit ein Zurücksetzen nach einem Fehler keine fremden Änderungen verwirft.

## Prüfung auf iOS

- Einen älteren Stand löschen und zurückholen. Die Differenzen zu den benachbarten Tagen müssen wieder stimmen.
- Den einzigen Stand per vollständiger Wischgeste löschen und über „Rückgängig“ wiederherstellen. Auch die VoiceOver-Aktion prüfen.
- In den Modelltests den Tag neu belegen, das Konto entfernen und Speicherfehler auslösen. In keinem Fall darf ein vorhandener Betrag ersetzt werden.
