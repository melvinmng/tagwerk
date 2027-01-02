# Kontakte im Abendabschluss zurückholen

Ein Tipp auf eine markierte Person entfernt für den gewählten Routinetag alle Treffen, Anrufe und Nachrichten ohne Notiz. Einträge mit Notiz bleiben stehen. Deshalb kann die Person nach dem Entfernen weiter markiert sein. Sind ausschließlich Einträge mit Notiz vorhanden, bleibt auch ein bestehendes Rückgängig-Angebot erhalten.

Ein einziges „Rückgängig“ stellt die entfernten Kontakte mit ursprünglicher ID, Herkunft, Kalenderbezug und Erstellungszeit wieder her. Die Wiederherstellung verändert keine spätere Erinnerung. Sie überspringt inzwischen belegte IDs, Kontaktarten am selben Tag und Kalenderereignisse derselben Person. Wurde die Person gelöscht oder ersetzt, erhält sie keine alten Kontakte. Bei Konflikten meldet die App die unvollständige Wiederherstellung.

## Speichern und Fehler

Der Abendabschluss speichert jede Änderung als Gruppe im von der Synchronisation beobachteten Kontext. Bei ausstehenden Änderungen im Kontext bricht er vor dem Schreiben ab und meldet den Fehler. Schlägt das Speichern im zuvor unveränderten Kontext fehl, wird die gesamte Gruppe zurückgesetzt. Nach einer fehlgeschlagenen Wiederherstellung bietet die Meldung „Erneut versuchen“ an. Dabei prüft die App die Konflikte erneut.

## Abnahme

1. Für dieselbe Person am selben Tag ein Treffen, einen Anruf und eine Nachricht eintragen. Im Abendabschluss einmal tippen und alle drei Einträge mit einem „Rückgängig“ zurückholen.
2. Mit einer Notiz am Anruf wiederholen. Die Notiz muss durchgehend vorhanden sein. Vor dem Rückgängigmachen eine neue Nachricht eintragen. Nur das Treffen darf zurückkehren.
3. In den Tests der Abendroutine zusätzlich einen verschobenen Kalendertermin, eine wiederverwendete ID, eine ersetzte Person, Speicherfehler und ausstehende Änderungen prüfen.

Die Regressionstests liegen in `FriendEveningTests`. `FriendsEveningUITests.testUndoRestoresTheMarkedChipInTheEveningSheet` prüft die Bedienung im geöffneten Tagesabschluss.
