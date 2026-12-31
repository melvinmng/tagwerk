# NEU-06 · Entscheidungsprotokoll

## Einstieg und Verhalten

Unter „Plugins“ → „Module verwalten“ → „Reflexion und Glaube“ lässt sich „Entscheidungen“ einschalten. Die Auswahl ist auch bei der Ersteinrichtung verfügbar. Auf neuen und bestehenden Installationen ist das Modul zunächst aus. Ausschalten schließt die Sitzung und entfernt den Einstieg. Gespeicherte Karten bleiben erhalten.

Die Karte enthält eine Frage, mindestens zwei unterschiedliche Optionen, eine gewählte Option, Annahmen, eine überprüfbare Prognose und deren Wahrscheinlichkeit. Die Eingabe beginnt bei 50 Prozent und lässt sich in Fünferschritten von 0 bis 100 ändern. Das Prüfdatum ist ein lokaler Kalendertag, voreingestellt auf heute plus 30 Tage. „Heute prüfen“ setzt es auf heute. Eine Prüfung ist auch vor dem Termin möglich.

Die Chronik zeigt alle Karten nach Erstellungszeit absteigend. Die Wiedervorlagen zeigen zusätzlich alle offenen Karten bis einschließlich heute, älteste Fälligkeit zuerst. Die ursprüngliche Prognose bleibt unverändert. Eine einmalige Prüfung erfasst ausdrücklich Ja oder Nein, das tatsächliche Ergebnis und die Lernerfahrung. Löschen erfordert Bestätigung und entfernt auch die Beobachtung aus der Kalibrierung.

Ab zehn abgeschlossenen Prüfungen gruppiert `DecisionCalibration` die Prognosen nach 0–9, 10–19 bis 90–100 Prozent. Die Schwelle gilt für die gesamte Stichprobe. Pro belegtem Bereich werden Treffer, Fallzahl, mittlere Prognose und beobachteter Anteil angezeigt. Kleine Fallzahlen begrenzen die Aussagekraft.

## Schutz und Verknüpfungen

- `DecisionLock` verwendet dieselbe Geräteprüfung wie Notizen und Finanzen mit einer eigenen Sitzung. Ein- und Ausschalten des Schutzes erfordern jeweils eine Prüfung. Bei fehlendem Gerätecode bleibt ein bereits geschützter Bereich gesperrt. Die Sperre verhindert den Zugriff über die Oberfläche und den Store. Sie bietet keine zusätzliche Verschlüsselung des SwiftData-Inhalts.
- Eine inaktive Szene entfernt die Ansicht samt Eingaben aus dem sichtbaren und zugänglichen Bereich. Hintergrund, Gerätesperre, Verlassen der Seite und „Jetzt sperren“ schließen die Sitzung. Eine verspätete Antwort öffnet sie nicht wieder. Ungespeicherte Entwürfe bleiben bei einer Unterbrechung im Speicher der Seite und gehen beim Beenden des Prozesses verloren.
- `DecisionLinks` speichert ausschließlich Referenzen auf das lokale Projekt, eine freigegebene Erinnerungsliste oder ein ausgewähltes, bereits geladenes GitHub-Projekt, eine lokale Aufgabe und eine gespeicherte Finanzrechnung. Im ersten Umfang sind Aufgaben auf lokale UUIDs begrenzt. Es erfolgt kein eigener Netzwerkabruf. Bei fehlender Quelle bleibt die Referenz erhalten. Finanzrechnungen erscheinen nur bei aktivem und freigegebenem Finanzbereich mit Rechenart und Erstellungszeit. Namen, Eingaben und Beträge werden weder übernommen noch angezeigt.
- Die Kachel enthält keine Vorschau. Geschützte Karten lösen kein Datenabzeichen in der Modulverwaltung aus. Es gibt keine Weitergabe an Suche, Telemetrie, Widgets oder andere Auswertungen.

## Speicherung und Anschlussstellen

Im lokalen Schema von `accbfbbe` fehlen die Entscheidungstabelle und beide Schalter. Die automatische additive Migration von `TagwerkSchemaV1` ergänzt `DecisionRecord` sowie `AppSettings.decisionsModuleEnabled` und `AppSettings.decisionLockEnabled` mit dem Standardwert `false`. Bestehende Tabellen bleiben erhalten. Die Sitzungsfreigabe existiert nur im Speicher.

- `DecisionRecord` enthält UUID, Formatversion 1, JSON der `DecisionCard` und den abgeleiteten optionalen Schlüssel `pendingDayKey` im Format YYYY-MM-DD. `card()` prüft Version, Identität, Daten und Konsistenz des Schlüssels. Ein Lesefehler führt zu einem Fehlerzustand der Chronik. Keine automatische Löschung oder Überschreibung.
- `DecisionStore.cards()` liefert freigegebene Werte. `create`, `complete` und `delete` speichern in eigenen kurzen Kontexten. Abschluss und Löschung prüfen den ursprünglichen Stand. `onChange` meldet erfolgreiche lokale Schreibvorgänge ohne Nutzdaten.
- Für den Scheduler liefert `pendingReviews()` aufsteigend sortierte UUIDs und Kalendertage ohne Kartentexte, auch bei geschlossener Sitzung. Bei deaktiviertem Modul ist die Liste leer. Im Folgeschnitt nach erfolgreichem Schreiben, Umschalten, Wiederherstellung und Abgleich neu planen. Das gemeinsame Budget und Ruhezeiten berücksichtigen, nur neutrale Texte verwenden und beim Öffnen Modul und Sperre erneut prüfen. Benachrichtigungen und Wochenrückblick sind hier unverändert.

## Verschlüsselte Sicherung und privater Abgleich

Der Anschluss ab `e1ef7185` benötigt keine weitere Änderung am lokalen Schema. Die verschlüsselte Sicherung und der private iCloud-Abgleich dürfen gespeicherte Karten auch bei ausgeschaltetem Modul oder geschlossener Sitzung verarbeiten. Dieser interne Zugriff öffnet keine Sitzung. Die Oberfläche bleibt an `DecisionLock` gebunden.

- `DecisionStorage` prüft die gespeicherten Zeilen einschließlich UUID, Version und Fälligkeit. `DecisionBackup` enthält die validierte Karte in Formatversion 1. Der Import erzeugt den Fälligkeitsschlüssel neu. Doppelte UUIDs, beschädigte Daten oder unbekannte Versionen stoppen die Übernahme.
- Lokale Aufgaben, Finanzrechnungen und GitHub-Projekte behalten ihre portablen Referenzen, auch wenn die Quelle fehlt. Die gerätegebundene ID einer Erinnerungsliste entfällt bei der Übertragung einer Karte. Bei einer Prüfung derselben Prognose bleibt die vorhandene lokale Verknüpfung erhalten. Sperrschalter und Sitzungsfreigabe werden nie übertragen.
- Eine Sicherung mit Passwort enthält die Gruppe `entities.decisions` mit Karten, Prüfungen und `decisionsModuleEnabled`. Das gilt auch für verschlüsselte Sicherheitskopien. Klartextdateien lassen die gesamte Gruppe aus. Enthalten sie trotzdem eine solche Gruppe, lehnt Tagwerk den Import ab. Bei fehlender Gruppe bleibt der lokale Stand erhalten. Eine ausdrücklich leere Liste entfernt die Karten.
- Schlägt die Wiederherstellung nach dem Speichern der Karten fehl, stellt eine separate Rücknahme im Speicher die vorherigen Karten samt lokalen Verknüpfungen, Modulwahl und Sperre wieder her. Sie funktioniert auch bei einer Klartext-Sicherheitskopie. Nach erfolgreicher Wiederherstellung bietet eine solche Datei keine nachträgliche Rücknahme der Entscheidungen.
- Der gemeinsame private iCloud-Stand verwendet für jede Karte einen Schlüssel `DecisionRecord/<UUID>`. Mit Karten gilt Version 3, ohne Karten weiterhin Version 1 oder bei vorhandenen Lernstapeln Version 2. Alte Stände ohne Moduleinstellung übernehmen die lokale Wahl. Fehlen neben dem Schalter auch zuvor abgeglichene Karten, hält der Abgleich an. Löschungen werden anhand des letzten erfolgreichen Abgleichs erkannt.
- Getrennte Karten lassen sich unabhängig ändern. Gleichzeitige abweichende Prüfungen oder eine Löschung gegen eine Änderung erfordern eine Auswahl. Die Konfliktliste nennt nur den Bereich und den Änderungsstatus. Eine Auswahl gilt ausschließlich für die geprüften Fassungen. Die Sicherungsansicht zeigt weder Inhalte noch Kartenzahlen.
- Eingehende neue oder geänderte Karten erfordern einen Gerätecode und aktivieren den lokalen Schutz. Das gilt auch bei ungeschützter Quelle. Eine bestehende Sperre bleibt bei Löschungen erhalten. Nach einer Übernahme verfallen die Sitzung und ausstehende Geräteprüfungen. Vor der erneuten Anzeige einer ausgewählten Karte prüft die Seite den Stand nach der Freigabe.

## Prüfstand

Unter Linux mit Swift 6.1.3 bestanden zwölf isolierte Tests aus `DecisionCalibrationTests`, `DecisionCardTests` und `DecisionTransferTests`. Sie prüfen unter anderem portable Referenzen, Versionsgrenzen, ältere Abgleichstände, unabhängige Änderungen und konkurrierende Prüfungen oder Löschungen. Der isolierte Lauf verwendete OpenSSL für SHA-256, deutsche Quelltexte für die Lokalisierung und die Modellnamen der Lernkarten. Er prüft keine Apple-Frameworks.

Für die iOS-Prüfung stehen folgende Fälle aus.

1. `ModelStoreLocationTests`, `ModuleControllerTests` und `DecisionStoreTests` für Migration, erneutes Öffnen, Datenfehler, Modulwechsel und Geräteprüfung.
2. `BackupTests`, `DecisionBackupTests`, `CloudSyncTests` und `DecisionCloudTests` für verschlüsselte Dateien, Rücknahme, fehlenden Gerätecode, zwei synthetische Geräte, Konflikte und die Aktualisierung nach lokalen Schreibvorgängen.
3. `BackupUITests` und `DecisionReviewUITests` für die deutschen und englischen Hinweise, den geschützten Einstieg und AX5. Am Gerät mit VoiceOver die Reihenfolge und Ansagen beim Wiederherstellen und bei Konflikten prüfen. Auch bei gesperrtem Modul dürfen dort keine Fragen, Ergebnisse, Referenzen oder technischen Kennungen hörbar sein. App-Umschalter, echte Geräteprüfung und Xcode-Textextraktion bleiben zu prüfen.
