# Termin und Aufgabe verknüpfen oder trennen

Im Termin öffnet „Mit Aufgabe verknüpfen …“ die Aufgabenauswahl. Die Suche kombiniert Titel, Liste und Unterprojekt. Sie unterscheidet vollständige GitHub-Nummern wie #42 und Jira-Schlüssel wie ABC-7 von längeren Nummern.

Nach einem Lese- oder Speicherfehler bleibt die Auswahl mit dem Suchtext offen. Den Hinweis mit „OK“ bestätigen und die Aufgabe erneut antippen. Beim Lösen bleibt die manuelle Zuordnung im Termin sichtbar. „Verknüpfung lösen“ kann erneut ausgeführt werden.

Nach erfolgreichem Lösen kann dieselbe oder eine andere Aufgabe automatisch erscheinen, etwa bei übereinstimmendem Titel. Maßgeblich ist dann die Kennzeichnung der Zuordnung als automatisch.

## Verhalten bei Fehlern

- Änderungen setzen einen erfolgreichen Lesezugriff voraus. Die Anzeige kann bei einem Lesefehler auf den letzten bekannten Stand dieser Sitzung zurückgreifen. Vor dem ersten erfolgreichen Lesen liegt kein solcher Stand vor.
- Schlägt das Speichern fehl, nimmt der Store nur das Einfügen, Ersetzen oder Löschen der betroffenen Zuordnung zurück. Der gemeinsam genutzte Kontext bleibt für andere Änderungen und die Cloud-Synchronisierung erhalten.
- Der App-Befehl `link_event_to_task` meldet bei einem Fehler `error`. Erst ein erfolgreicher Versuch liefert `ok`.

## Abnahme

1. Einen Termin ohne automatische Zuordnung öffnen und eine Aufgabe über Liste und Titel, GitHub-Nummer oder Jira-Schlüssel suchen.
2. Beim ersten Speicherversuch einen Fehler auslösen. Suchtext und Treffer müssen erhalten bleiben. Erneut antippen und prüfen, dass das Blatt erst nach erfolgreichem Speichern schließt.
3. Beim Lösen einen Fehler auslösen. Zuordnung im Termin und Tagesplan prüfen, anschließend erneut lösen und den Termin wieder öffnen.
4. Die Fehlerfälle mit `EventLinkReliabilityTests` prüfen. Die Tests simulieren Lese- und Speicherfehler und kontrollieren die Daten nach einem späteren Speichern in einem zweiten Lesekontext. `TaskLinkSearchTests` deckt die Suche ab.
