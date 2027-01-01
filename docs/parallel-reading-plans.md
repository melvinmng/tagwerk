# Parallele Lesepläne für PDF-Bücher

Jede PDF hat eine eigene Buch-ID und höchstens einen Plan. Beliebig viele verschiedene Bücher können gleichzeitig aktiv sein. Eine weitere Kopie derselben Datei ersetzt weder den Plan noch den Verlauf. Die Bibliothek sortiert nach Titel und bei gleichen Titeln nach Buch-ID.

„Pausieren“ entfernt nur die gewählte ID aus der aktiven Menge. Beim Fortsetzen rückt ein überfälliger Termin auf den heutigen Abendtag. Ein zukünftiger Termin bleibt bestehen. Ein bereits gelesener oder übersprungener Abschnitt bleibt für den laufenden Tag sichtbar. Ein beendeter Plan kann bis zum Archivieren noch korrigiert werden. „Buch überall löschen“ entfernt die Datei und ihren Plan nach Bestätigung aus der Bibliothek und beim Abgleich aus der privaten iCloud.

Der Schalter „Im Tagesabschluss zeigen“ gilt für alle Bücher gemeinsam. Bei eingeschaltetem Modul und Schalter liefert `BookLibrary.sessions(on:)` für den aktuellen Abendtag alle aktiven Bücher mit fälligem Abschnitt oder heutiger Aktion. In der Bibliothek ist auch der nächste Termin eines noch nicht fälligen Plans sichtbar.

## Speicherung und Migration

- Beim Öffnen von `library.plist` wird aus dem früheren `active` eine Menge mit null oder einer Buch-ID. Ein vorhandenes `activeIDs` hat Vorrang, auch wenn die Menge leer ist. Die nächste erfolgreiche atomare Speicherung schreibt das neue Format. Fehlen in sehr alten Kapiteln die IDs, werden sie aus Startseite und Titel reproduzierbar abgeleitet.
- Der private iCloud-Datensatz bleibt `reading-books-v1`. Das innere Feld `library/version` wechselt von Byte 1 auf Byte 2. Die alte UTF-8-Zeile `library/active` wird eingelesen. Version 2 enthält unter `library/activeIDs` eine sortierte JSON-Liste, auch bei leerer Auswahl. Die Zuordnung von `BookFile/<ID>` zu PDF-Assets bleibt bei Planänderungen erhalten.
- **Ältere App-Versionen können Version 2 nicht abgleichen.** Sie lehnen die unbekannte Bibliotheksversion vor dem Schreiben ab. Für gemeinsamen Abgleich alle Geräte aktualisieren. Die Buchbibliothek ist vom Versionswechsel des allgemeinen Cloud-Snapshots unabhängig.
- Für den Dreiwegevergleich wird der Aktivstatus je Buch separat als 0 oder 1 geführt. Eine fehlende Zeile bedeutet bei einem zuvor bekannten Buch Löschung. Der lokale Prüfstand des alten Formats enthält nur Prüfsummen. Der Abgleich vergleicht deshalb den früheren Auswahlwert mit den Prüfsummen der damals vorhandenen IDs. So bleibt eine zwischenzeitliche Offline-Pause erkennbar.
- Eine Pause und ein geänderter Lesestand können gemeinsam übernommen werden. Abweichende Bearbeitungen derselben Buchdaten und Löschen gegen Ändern erfordern eine Entscheidung. Soll eine bereits in iCloud gelöschte Fassung lokal erhalten bleiben und fehlt auch die lokale PDF, muss das identische Original erneut importiert werden. Bei Wahl der lokalen Fassung bleibt der Plan bis zum erneuten Import auf dem Gerät. Andere Bücher können währenddessen synchronisieren.

## Schnittstellen für Sicherung und Konflikte

`try library.snapshot()` liefert auf dem Main Actor einen unveränderlichen, serialisierbaren `BookLibrary.Snapshot`. Bei gesperrter oder unlesbarer Bibliothek schlägt der Aufruf fehl. Eine Sicherung darf diesen Fehler nicht als leere Bibliothek behandeln.

| Feld oder Zugriff | Bedeutung |
| --- | --- |
| `books: [String: ReadingBook]` | Alle Bücher einschließlich pausierter und archivierter Pläne, Kapitel, Position, Verlauf und Rücknahmestatus. Der Schlüssel ist der SHA-256-Wert der PDF. |
| `activeIDs: Set<String>` | Gleichzeitig aktive IDs aus demselben lokalen Stand. |
| `library.stored(id)`, `library.file(id)` | Lokale Verfügbarkeit und Dateipfad. Die PDF-Bytes bleiben außerhalb der lokalen Sicherung. |
| `library.conflict` | Während einer offenen Prüfung stehen `local` und `remote` als eingefrorene Metadatenstände sowie `bookIDs` und `review` bereit. Ein fehlender Bucheintrag kennzeichnet die gelöschte Seite. |
| `library.requestSync(CloudResolution(review: conflict.review, choice: .local))` | Übernimmt bei den Konflikten die lokale Fassung. Mit `.remote` gilt die iCloud-Fassung. Geänderte Konfliktversionen verlangen eine erneute Prüfung. Unabhängige Änderungen bleiben erhalten. |

## Verschlüsselte Sicherung und Wiederherstellung

Die optionale Eigenschaft `readingLibrary` der Sicherung enthält in Version 1 eine nach PDF-Hash sortierte Buchliste und die sortierte Auswahl aktiver IDs. Nur passwortgeschützte Dateien und verschlüsselte Sicherheitskopien enthalten diese Daten. Alte Dateien und unverschlüsselte Exporte lassen die Bibliothek beim Wiederherstellen unverändert. Konten, Cloud-Dateikennungen, Prüfsummen des letzten Abgleichs und ausstehende Bereinigungen bleiben gerätegebunden.

Die Wiederherstellung prüft Version, IDs, Seitenbereiche, Termine und Verlauf vor dem ersten Schreibzugriff. Während einer laufenden Synchronisierung oder offenen Konfliktentscheidung kann die Bibliothek nicht ersetzt werden. Die Sicherung ersetzt nur die Metadaten passender Buch-IDs. Andere Bücher und lokale PDF-Dateien bleiben erhalten. Schlägt das anschließende Einspielen der Wecker fehl, stellt die Bibliothek den vorherigen Metadatenstand wieder her. Erst nach erfolgreichem Abschluss wird der private Abgleich angefordert.

Die Original-PDF ist zum Lesen weiterhin erforderlich. Ohne passende lokale oder private Cloud-Datei bleibt der wiederhergestellte Plan vorerst lokal. Andere Bücher können sich weiter abgleichen. Beim erneuten Import erkennt Tagwerk eine bytegleiche Datei am SHA-256-Wert und verbindet sie mit dem gespeicherten Fortschritt. Eine abweichende PDF erhält einen eigenen Plan.

## Prüfung mit synthetischen Daten

- `ParallelBookPlanTests` deckt Altformate, leere Auswahl, Schreibfehler, Dubletten, Rücknahme, Archivierung und verschiedene Fälligkeiten ab.
- Die Buchtests in `CloudSyncTests` verwenden eine speicherinterne Datenbank. Sie prüfen insbesondere unabhängige Änderungen auf zwei Geräten, Konfliktentscheidungen, die Migration des Prüfstands und eine Pause während der Veröffentlichung.
- `BooksUITests` öffnet die Bibliothek und den Tagesabschluss mit zwei künstlichen PDFs. Die Tests prüfen getrennte Aktionen, die Zuordnung über den VoiceOver-Wert und abgeschnittenen Text bei AX5. Auf dem Gerät zusätzlich mit VoiceOver die Überschriften und Schaltflächen beider Bücher durchgehen, den zweiten Plan pausieren und die Ansage des verbleibenden Plans kontrollieren.
