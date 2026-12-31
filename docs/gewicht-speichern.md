# Gewichtsmessungen speichern und löschen

Das Formular verwendet für eine neue Messung bis zum Schließen dieselbe ID. Schon vor dem Start des asynchronen Aufrufs sperrt es weitere Tastenaktionen und das Schließen per Wischgeste. Bei einem Fehler bleiben Datum, Gewicht und Körperfett im Formular. Ein verspäteter Vorschlag aus Health überschreibt den Entwurf nach dem ersten Versuch nicht mehr.

Beim Ändern und Löschen vergleicht der Speicher die ursprüngliche Messung mit dem lokalen Stand und mit einer frischen SwiftData-Abfrage. ID, Zeitpunkt, Gewicht und optionaler Körperfettanteil müssen übereinstimmen. Unterschiedliche lokale und gespeicherte Health-Versionen führen ebenfalls zum Abbruch. Eine fehlende Messung bleibt gelöscht. Beim Anlegen muss die ID in beiden Kontexten frei sein.

Vor der Änderung sichert der Speicher bereits ausstehende Änderungen im gemeinsamen Kontext separat. Scheitert dieser Schritt, bleibt die Messung unangetastet. Scheitert das anschließende Speichern, nimmt ein Rollback die Änderung samt Health-Markierung oder Löschauftrag zurück. Erst nach Erfolg aktualisiert das Modell die Anzeige und bietet für neue oder gelöschte Messungen „Widerrufen“ an. Bei einer neuen Messung kann das Formular schließen, bevor iOS nach dem Health-Zugriff fragt.

Der Vergleich ist eine Momentaufnahme. Er sperrt keine anderen Prozesse zwischen Abfrage und Speichern. Eine zwischenzeitliche Änderung zurück auf identische Werte ist bei gleichem Versionsstand beider Kontexte nicht erkennbar.

## Prüfung auf iOS

- In `CaptureWeightTests` Fehler bei Anlage, Änderung und Löschung, erneutes Speichern, parallele Änderungen und die Reihenfolge von lokalem Erfolg und Health prüfen. `WeightStoreTests` und `TrendModelTests` decken Versionierung und Verlauf ab.
- Mit aktiviertem Körperfett Gewicht und Uhrzeit ändern, zweimal schnell sichern und im Verlauf genau eine neue Messung prüfen. Nach einem simulierten Speicherfehler müssen alle Eingaben sichtbar bleiben.
- Eine geöffnete Messung in einem zweiten Kontext ändern oder löschen. Speichern und Löschen im alten Formular müssen eine Meldung zeigen. Den Löschbefehl im Kontextmenü ebenfalls prüfen.
