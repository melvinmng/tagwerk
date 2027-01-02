# Chatverlauf löschen

Beim Bestätigen von „Verlauf löschen“ prüft der Assistent zuerst, ob der Chat gerade eine Anfrage bearbeitet. Währenddessen bleibt das Löschen gesperrt.

Der Speicher entfernt alle Datensätze mit dem Schlüssel des geöffneten Chats. Falls ein früherer Schreibversuch für diesen Chat noch aussteht, speichert er zuerst den gemeinsamen Kontext. Dadurch kann ein späteres automatisches Speichern den Verlauf nicht wiederherstellen. Dieser Schritt kann auch andere ausstehende Änderungen im gemeinsamen Kontext speichern.

Das Löschen selbst läuft in einem eigenen SwiftData-Kontext ohne automatisches Speichern. Bei einem Fehler beim Lesen oder Speichern verwirft der Speicher nur den Löschversuch. Nachrichten, Aktionszeiten, Sprachmarkierungen und die laufende Sitzung bleiben erhalten. Die Fehlermeldung im Chat bietet „Verlauf löschen“ erneut an. Auch der zweite Versuch erfordert eine Bestätigung.

Erst nach erfolgreichem Speichern leert der Assistent den sichtbaren Verlauf und setzt die Sitzung zurück. Beim Wechsel in einen anderen Chat verschwindet die Fehlermeldung. Der allgemeine Chat teilt sich einen Verlauf über mehrere Einstiege hinweg. Aufgaben haben jeweils eigene Schlüssel.

## Gezielte Prüfung auf iOS

- In `AssistantModelTests` prüfen `clear_failedSavePreservesChatAndRetryClearsOnlyThatChat`, `clear_failureDoesNotFollowTheUserToAnotherChat` und `clear_removesPendingAndDuplicateRecordsBeforeAnotherSave` den Fehlerfall, das erneute Öffnen, den Chatwechsel und mehrere Datensätze mit demselben Schlüssel.
- In der Oberfläche bei einem simulierten Speicherfehler den Hinweis auf Deutsch und Englisch prüfen. Den zweiten Löschversuch abbrechen und kontrollieren, dass die Nachrichten sichtbar bleiben. Danach erneut bestätigen und nach einem Neustart den leeren Chat sowie einen unveränderten zweiten Chat prüfen.
