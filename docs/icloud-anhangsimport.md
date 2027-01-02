# R10-02 · Automatischer iCloud-Import mit Anhängen

Beim reinen Import veröffentlicht Tagwerk keinen eigenen Snapshot. Ändert ein zweites Gerät während eines Downloads den Cloud-Stand, kann daher kein bedingter Schreibzugriff den veralteten Import erkennen.

Nach dem letzten Download liest CloudSync den Stand einmal erneut und vergleicht Version, Datensätze und Datei-IDs. Bei einer Abweichung oder Löschung verwirft der Abgleich die temporären Dateien. Lokale Daten, der Zeitpunkt des letzten erfolgreichen Abgleichs, die gespeicherten Prüfsummen und der zuletzt erfolgreich synchronisierte Snapshot bleiben unverändert. Der nächste automatische Versuch liest die Cloud erneut. Fehlt bei vorhandenen Prüfsummen weiterhin der Snapshot, meldet Tagwerk den fehlenden Stand und legt keine Ersatzkopie an.

Bei unverändertem Stand folgen wie bisher die Konto- und lokalen Prüfungen vor der Übernahme. Automatische Importe ohne Downloads benötigen keine zusätzliche Cloud-Abfrage. Manuelle Entscheidungen zugunsten der Cloud werden auch ohne Download erneut geprüft. Bei zwischenzeitlichen Änderungen wird die alte Entscheidung nicht wiederholt.

Die Prüfung erkennt Änderungen bis zum letzten Lesen. CloudKit und der lokale Speicher bilden keine gemeinsame Transaktion.

## Abnahme

- `CloudSyncTests.automaticAttachmentImportRechecksCloudBeforeApplying` simuliert eine geänderte Einstellung, eine neue Datei-ID bei gleichen Nutzdaten, Löschung und einen unveränderten Stand nach dem Download. Der Test stößt den Folgeabgleich direkt an und vergleicht bei verworfenen Importen die gespeicherte Checkpoint-Datei byteweise.
- `CloudSyncTests.remoteChangeDuringResolutionTriggersReviewBeforeLocalReplacement` prüft weiterhin die erneute Konfliktvorlage bei einer manuellen Entscheidung ohne Anhang.
