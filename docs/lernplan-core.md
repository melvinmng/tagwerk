# Lernplan im TagwerkCore

Jedes `StudyGoal` und jede enthaltene `StudyUnit` haben eine stabile UUID. Quellen verwenden Buch-ID und optionale Kapitel-UUID, Notiz-UUID oder `TaskID`. Eine verknüpfte Prüfung verweist auf ein einzelnes Kalendervorkommen. Der Aufrufer löst `EventReference` für jeden Plan neu auf. Nur bestätigte, aktive Treffer zählen. Bei `unresolvedGoalIDs` bleibt der Bedarf offen und fehlt in der Minutensumme.

## Berechnung

- `StudyPlan` erhält den lokalen Tag, den gregorianischen Kalender und je Tag eine `DeadlineCapacity` zum selben Beobachtungszeitpunkt. Alle Ziele teilen sich deren `freeMinutes`. Fehlende Tage liefern null Minuten und zählen in `missingCapacityDays`. Die Wochen richten sich nach dem übergebenen Kalender.
- Prüfungstag und unmittelbar davor liegende Puffertage bleiben für dieses Ziel frei. Der früheste letzte Lerntag hat Vorrang, danach Prüfungstag und UUID. Innerhalb eines Ziels kommen bewertete Einheiten nach Fälligkeit vor neuen, bei Gleichstand entscheidet die UUID.
- Ohne Bewertung gilt der angegebene Erstaufwand abzüglich bestätigter Vorbereitung. Der erste Abruf gehört dazu. Der Plan projiziert ab heute beziehungsweise ab Fälligkeit mit `RecallSchedule` und der Annahme `.hard` bis zum letzten Lerntag. Der Bedarf steht damit auch ohne freie Zeit fest.
- Neue Einheiten werden mit der längsten machbaren Folge rückwärts verteilt. Vorbereitung ist teilbar, jeder Abruf benötigt sein Tagesbudget an einem Tag. Bereits bewertete Einheiten starten frühestens bei Fälligkeit und dann so bald wie möglich. Eine bestehende Fälligkeit im Puffer bleibt als Defizit sichtbar.
- `shortfallMinutes` summiert offene Vorbereitung und ganze ausgefallene Abrufe. Das ist der Fehlbetrag dieser Verteilung. Die Reihenfolge ist deterministisch, eine globale Optimierung und konkrete Uhrzeiten sind nicht enthalten.

## Fortschritt

Nur tatsächlich geleistete Vorbereitung in `preparedMinutes` übernehmen. Vor dem ersten Abruf muss dafür mindestens eine Minute übrig bleiben. Nach jeder bewussten Antwort speichert die App die Bewertung und aktualisiert den Lernstand über `StudyUnit.recordRecall(_:on:)` mit `.easy`, `.hard` oder `.again`. Auch nach `.again` gilt der Wiederholungsaufwand. Vorschläge selbst verändern den Lernstand nicht.

## Modul und Datenformat

Unter „Module verwalten“ lässt sich „Lernziele“ aktivieren. Der Einstieg liegt unter „Plugins“. Die App unterstützt manuelle oder verknüpfte Fristen, Puffertage, Einheiten mit optionalen Fragen, Zeitaufwand und Abrufverlauf. Die Anzeige berechnet den Bedarf ohne Kalenderbudgets. Bei leerer Kapazitätsliste entspricht der gesamte geschätzte Aufwand den noch nicht verteilten Minuten.

- Vor dieser Änderung gab es keine gespeicherten Lernziele. Zur bestehenden SwiftData-Version 1.0.0 kommen die Tabelle `StudyGoalRecord` und die lokale Einstellung `studyGoalsModuleEnabled` mit Standardwert `false` hinzu. Die App verwendet die automatische leichtgewichtige Migration. Erneutes Öffnen erzeugt keine Startdaten. Ausblenden lässt die Daten und die bestehenden Sicherungs- und Abgleichregeln unverändert.
- Pro Ziel enthält `payload` ein JSON-Objekt `StudyGoalArchive` der Version 1. Es umfasst das Ziel mit geordneten Einheiten und den Verlauf `answers`. Die Reihenfolge der Antworten gilt auch bei mehreren Abrufen am selben Tag. Beim Lesen wird der Zeitplan aus den Antworten erneut berechnet und mit dem gespeicherten Stand verglichen. Ziel-, Einheiten- und Antwort-IDs müssen jeweils im gesamten Bestand eindeutig sein.
- Nur verschlüsselte Sicherungen und verschlüsselte Sicherheitskopien enthalten `entities.studyGoals` mit UUID und Nutzdaten je Ziel. Fehlt das Feld wie bei älteren Dateien, bleibt der lokale Bestand erhalten. Eine leere Liste ersetzt ihn durch einen leeren Bestand. Fehler beim Wiederherstellen führen auch auf Geräten ohne eigenes Backup-Passwort zum Rücksetzversuch aus dem vorher im Speicher gehaltenen Stand.
- Im privaten iCloud-Snapshot bildet `StudyGoalRecord/<UUID>` die Konfliktgrenze. Alte Snapshots ohne diese Zeilen lassen beim ersten Abgleich neue lokale Ziele bestehen. Nach einem erfolgreichen Abgleich gelten fehlende Zeilen gemäß dem gespeicherten Vergleichsstand als Löschungen. Unterschiedliche Ziele werden unabhängig abgeglichen. Gleichzeitige Änderungen desselben Ziels erfordern eine Auswahl des gesamten Stands inklusive Bewertungen. Die unterlegene Fassung wird dabei verworfen. Ältere Clients kennen den neuen Zeilentyp nicht und müssen für den Import aktualisiert werden.

## Quellen, Fristen und Kontrollfragen

„Einheit aus Quelle“ legt mit jedem Tipp auf ein Kapitel, eine freie Notiz oder eine offene Übungsaufgabe eine eigene Einheit an. Die Vorgaben von 30 Minuten für das erste Lernen und 5 Minuten je Abruf lassen sich bearbeiten. „Quellen bearbeiten“ ergänzt oder entfernt Verknüpfungen einer bestehenden Einheit. Das Entfernen lässt den eigenen Titel, die Fragen und den Abrufverlauf bestehen.

- Die App speichert bei Notizen und Aufgaben nur die Referenz und einen allgemeinen Einheitentitel. Sie ermittelt den Quelltitel bei der Anzeige erneut. Gesperrte Notizen bleiben auch bei vorübergehender Entsperrung ausgeschlossen. Private Ordner, unklare Ordnerketten, gelöschte Notizen und Hinweise auf Zugangsdaten schließen die Übernahme ebenfalls aus. Die Aufgabenauswahl verwendet die aktuell geladenen Listen ohne weitere Netzabfrage.
- „Fristtermin auswählen“ zeigt im gewählten Monat Vorkommen aus Fristenkalendern und als Frist markierte Termine. Beim Speichern muss das gewählte Vorkommen weiterhin unverändert zugänglich sein. „Manuelles Datum verwenden“ löst die Verknüpfung beim Speichern.
- Die direkte Kapitelwahl übernimmt den Kapiteltitel und die Referenz. Für Kontrollfragen ist ein gesonderter Start mit aktiviertem, verfügbarem Apple-Sprachmodell erforderlich. Die App prüft die Identität und den Kopierschutz des lokalen PDFs und liest nur den Text der ausgewählten Seiten. Sie verarbeitet lange Kapitel abschnittsweise auf dem Gerät. Es gibt keinen externen Ersatzdienst.
- Die Prüfung auf Zugangsdaten und private Angaben erfasst Kapiteltext, Zwischenergebnisse und Ausgabe. Sie erkennt nicht alle privaten Angaben. Deshalb nur geeignete Kapitel auswählen und die Vorschau am Original prüfen. Erst nach Bestätigung werden drei bis fünf Fragen zusammen im bearbeitbaren Feld `StudyUnit.prompt` gespeichert. Sie ersetzen gegebenenfalls die bisherige Frage und erhalten pro Abruf eine gemeinsame Bewertung. Für diesen Fragenblock gelten dieselben Sicherungs- und Abgleichregeln wie für eigene Fragen. Das Archivformat bleibt bei Version 1.

## Schnittstellen für weitere Einstiege

`StudyGoalStore(context:settings:)` arbeitet auf dem Hauptkontext. `load()` liefert den aktuellen Stand. `save(_:replacing:deadline:isAvailableDeadline:)` übernimmt bei neuen Zielen `nil`, sonst den ursprünglich gelesenen Stand. Bei `.changed` den Stand neu laden und die Entscheidung wiederholen. Keine veralteten Entwürfe automatisch erneut speichern.

- `add(_:in:books:taskAvailable:questions:)` legt eine Einheit an. `link(_:to:in:books:taskAvailable:questions:)` verknüpft eine Quelle mit einer bestehenden Einheit. Für Bücher die lokale `BookLibrary` übergeben, für Aufgaben die aktuelle Zugriffsprüfung anhand der `TaskID`. Nur bestätigte Kapitelfragen übergeben. Vor einem späteren Öffnen der Quelle muss der aktuelle Zugriff erneut geprüft werden. `unlink(_:from:in:)` entfernt eine Referenz auch bei entzogenem Zugriff.
- `linkDeadline(_:in:isAvailableDeadline:)` erwartet das bestätigte Kalendervorkommen und eine aktuelle Prüfung der Frist und ihrer Zugänglichkeit. Der Termintitel bleibt leer. Für `preview(today:capacities:calendar:resolveEvent:)` die Nettokapazitäten aller Tage und die Auflösung über denselben Kalenderstand übergeben. Die Vorschau verändert die Daten nicht.
- Für Fokus die Zuordnung `goalID` und `unitID` aus `StudyPlan.Allocation` und den ursprünglichen Zielstand behalten. Erst nach bewusster Bewertung `record(_:in:)` mit einer `StudyGoalArchive.Answer` aufrufen. Bei Wiederholung desselben Schreibversuchs alle vier Werte einschließlich Antwort-UUID wiederverwenden. Eine neue bewusste Antwort braucht eine eigene UUID.

Die Anbindung an die laufende Kalenderplanung und der Fokusabschluss sind noch offen. Die SwiftData-Migration, Wiederherstellung, der Abgleich über zwei Installationen, die PDF- und Kalenderauswahl, die lokale Fragenerstellung sowie die Bedienung mit VoiceOver und größter Schrift erfordern iOS-Prüfungen.
