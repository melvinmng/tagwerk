# NEU-09 · Playbooks sichern und abgleichen

## Daten und Migration

Die bestehende SwiftData-Tabelle `PlaybookRecord` behält ihre UUID und ihre lokale JSON-Nutzlast. Beim Öffnen eines älteren Stores ohne diese Tabelle ergänzt die automatische Migration eine leere Tabelle. Vorhandene Vorlagen brauchen keine Umschreibung.

Version 1 des Austauschformats überträgt je Vorlage UUID, Titel, geordnete Schritte und Feiertage. Die Schritte enthalten eigene UUIDs, vorzeichenbehaftete Tagesabstände, die Regel für den vorherigen Arbeitstag, Aufwand, Belastung, Priorität, Quelltyp, Checkliste und Notiz. Es gibt keine feste Anzahlgrenze. Gleiche Titel bleiben getrennt. Feiertage werden für den Abgleich sortiert, damit ihre Reihenfolge im lokalen Set keinen Konflikt auslöst.

Der Quelltyp bezeichnet nur das Zielsystem. Die Übertragung liest keine Zugangsdaten, Geräte-Tokens, Konten oder Kalenderereignisse aus. Zieltermin, Vorschauauswahl und Ausführungszustand gehören zu einem einzelnen Vorgang und fehlen im Vorlagenformat. Titel, Checklisten und Notizen werden als eingegebener Freitext übernommen.

## Wiederherstellung

| Zustand von `entities.playbooks` | Wirkung |
| --- | --- |
| Feld fehlt, etwa in einer älteren Sicherung oder einer unverschlüsselten Datei | Lokale Vorlagen bleiben erhalten. |
| Verschlüsselte Datei mit leerer Liste | Die bestätigte Wiederherstellung entfernt alle lokalen Vorlagen. |
| Verschlüsselte Datei mit gültiger Liste | Die bestätigte Wiederherstellung ersetzt die Bibliothek. |
| Feld in einer unverschlüsselten Datei, Nullwert, unbekannte Vorlagenversion, ungültige Daten oder doppelte Vorlagen-UUID | Der Import wird vor dem Ersetzen abgewiesen. |

Nur verschlüsselte Sicherungen und verschlüsselte Sicherheitskopien enthalten Vorlagen. Die Vergleichsansicht zeigt die Anzahl und warnt vor dem Ersetzen, wenn die lokale Sicherheitskopie keine Playbooks enthalten kann. Bei einem Fehler etwa beim Speichern der Wecker stellt Tagwerk die vorherigen Vorlagen separat aus dem Arbeitsspeicher wieder her. Das gilt auch bei einmaliger Passworteingabe für den Import. Dieser Schutz endet mit dem Prozess. Für eine spätere manuelle Rückkehr zum alten Stand muss die Sicherheitskopie verschlüsselt sein.

## Privater iCloud-Abgleich

Jede Vorlage erhält einen Schlüssel `PlaybookRecord/<UUID>` im bestehenden privaten Snapshot. Der erste Abgleich einer Vorlage setzt `playbooksVersion` auf 1. Die Kennzeichnung bleibt nach dem letzten Löschen erhalten. Ein alter Snapshot ohne Kennzeichnung und ohne Vorlagen kann dadurch keine lokalen Vorlagen löschen. Unbekannte Versionen oder fehlerhafte Zeilen stoppen den Abgleich vor einer Veröffentlichung.

Der Abgleich führt unabhängige Änderungen anhand der UUID zusammen. Abweichende Änderungen derselben Vorlage, auch Bearbeiten gegen Löschen, erfordern eine Entscheidung für die ganze Vorlage. Die Konfliktliste zeigt den Typ und den Änderungszustand. Titel und Schrittinhalte bleiben verborgen. Zwischenzeitliche Änderungen machen die alte Entscheidung ungültig. Ältere App-Versionen können beim Empfang unbekannter Modellzeilen ein Update verlangen.

## Offene Prüfungen und Abgrenzung

- Die Tests in `PlaybookStoreTests`, `BackupTests` und `CloudSyncTests` mit dem Apple-SDK ausführen. Insbesondere das Öffnen des älteren Stores, echte SwiftData-Kontextwechsel, verschlüsselte Dateien und den späten Weckerfehler prüfen.
- Vor der Freigabe den Vergleich und die Warnung in Deutsch und Englisch sowie den Abgleich zwischen zwei Testinstallationen mit synthetischen Vorlagen prüfen.
- Aufgabenanlage, Auftragsjournal, Duplikatwarnungen, Teilfehler und Sammelrücknahme gehören zum separaten Ausführungsschritt.
