# Kalenderkapazität für Wochenplanung, Fristen und Lernziele

## Tageswerte für VERB-08 und NEU-01

`AppEnvironment.deadlineCapacity` verbindet den Kalender und die lokale Aufwandshistorie mit TagwerkCore. Der Aufrufer wählt das inklusive Intervall aus lokalen Kalendertagen. Die Abfrage auf dem MainActor lässt den sichtbaren Plan und seine Navigation unverändert. Sie verwendet die bereits geladenen Aufgaben und liest die Wiederholungsregeln der Erinnerungen neu ein.

```swift
let snapshot = try await environment.deadlineCapacity.snapshot(in: first...last)
let available = snapshot.days.map { ($0.id, $0.capacity.freeMinutes) }
```

- `days` enthält genau die angeforderten Tage in zeitlicher Reihenfolge, einschließlich arbeitsfreier und vergangener Tage. `asOf:` setzt optional die Beobachtungszeit. Für die gesamte Rechnung gelten `snapshot.asOf` und `snapshot.calendar`. Vergangene Minuten stehen nicht mehr zur Verfügung.
- `calendarFreeMinutes` berücksichtigt Arbeitszeiten und Tagesausnahmen, Mittagspause, belegte Termine samt Puffern, verfügbare Fahrzeiten, Zeitblöcke und lokale Reservierungen. Es gelten Kalenderauswahl, Freimarkierungen, Zusammenführungen und Fahrzeitvorgaben der Tagesplanung. Die Abfrage startet keine Routensuche. Bei fehlendem Zugriff weist `hasCalendarAccess == false` auf unvollständige Werte hin.
- `freeMinutes` zieht zusätzlich den ungedeckten Aufwand der Wiederholungen ab. `recurringByTask` enthält den Rest je Vorkommen. `recurringOverflowMinutes` meldet einen Überhang am betreffenden Tag. Tageszuordnungen ohne Uhrzeit belegen keinen Zeitraum. Wer freie Minuten für ein neues Lernziel nutzen will, muss die konkurrierenden offenen Aufgaben berücksichtigen.
- `tasks` enthält die offenen Aufgaben, `assignments` die lokalen Tageszuordnungen, auch außerhalb des Intervalls. Für die Verknüpfung gilt die vollständige `TaskID` samt Quelle. `day.blockTaskIDs` und `day.pendingBlockTaskIDs` unterscheiden vorhandene von noch laufenden oder bevorstehenden Blöcken.
- `snapshot.effort(for: task)` liefert für Einzelaufgaben den nach der historischen Korrektur noch ungedeckten Aufwand im gelesenen Zeitraum. Fehlende Schätzungen bleiben unbekannt. Für die Prüfung einer bestimmten Uhrzeit dient die kumulierte Rechnung.

Für die Lernplanung verwendet `StudyGoalStore.schedule(using:)` die Option `includeStudyEvents: true`. Bei aktiviertem Modul und Kalenderzugriff liefert derselbe Lesevorgang die Fristvorkommen in `deadlineOccurrences` und die markierten Lernblöcke in `studyBlocks`. Bei normalen Kapazitätsabfragen bleiben beide Listen leer. Die Anrechnung von Einzelaufgaben und die Übergabe an den Tagesplaner beschreibt der [Lernplan](lernplan-core.md).

## Kumulierte Fristen für NEU-07

Vom heutigen Tag bis einschließlich des letzten gewünschten Stichtags lesen. Die Aufgabenauswahl liegt beim Aufrufer, etwa für ein bestimmtes Projekt. Das folgende Beispiel berücksichtigt auch überfällige Aufgaben und alle Kalenderfristen im Intervall.

```swift
let now = environment.planning.now()
let today = PlanDay(date: now, calendar: environment.planning.calendar)
let snapshot = try await environment.deadlineCapacity.snapshot(in: today...last, asOf: now)
let selected = snapshot.tasks.filter { task in
    guard let due = snapshot.deadline(for: task) else { return false }
    return PlanDay(due) <= last
}
let forecast = try snapshot.forecast(for: selected, checkpoints: snapshot.calendarCheckpoints)
```

`deadline(for:)` wählt die früheste Aufgaben-, Epic- oder verknüpfte Kalenderfrist aus dem gelesenen Bestand. `events`, `eventLinks` und `checkpoint(for:)` erlauben eine engere Auswahl. Ein Termin mit Frist ist kein Arbeitsblock. Ein reines Datum umfasst den ganzen Tag. Zeitgebundene Fristen rechnen nur bis zur angegebenen Minute.

Bei einer Serie mit Uhrzeit reserviert jedes offene Vorkommen seinen Restaufwand bis zu dieser Ortszeit. Ein Block von 09:30 bis 10:30 Uhr deckt bis 10 Uhr höchstens 30 Minuten ab. Beginnt die Arbeit um 9 Uhr und sind eine tägliche Wiederholung und eine Einzelaufgabe mit je 60 Minuten um 10 Uhr fällig, fehlen 60 Minuten. Die Tagesbilanz zieht den Serienaufwand nur einmal ab. In der Projektansicht schränken auch persönliche Serien die verfügbare Zeit ein. Eigene Fristeneinträge erhalten dort nur Serien aus dem Projekt.

`forecast.risks` enthält kumulierte Werte. `known` stellt ursprüngliche und korrigierte Schätzungen gegenüber. `missingEstimateCount` bleibt auch bei einer ausdrücklich angeforderten Simulation mit `defaultTaskMinutes:` erhalten. Fehlende oder doppelte Tage lösen `DeadlineForecast.CoverageError` aus, unvertretbar große Minutensummen `CalculationError.minuteOverflow`. Ein rechnerisch gedeckter Bedarf garantiert keine passenden zusammenhängenden Zeitfenster.

## Anrechnung der Vorarbeit

- Bei Einzelaufgaben zählt die verstrichene Zeit explizit verknüpfter Blöcke seit dem Tagesbeginn vor 60 Tagen. Tagwerk-URLs und manuelle Verknüpfungen gelten als Nachweis, ein früherer Termin mit gleichem Titel allein genügt nicht. Zeitgleiche Kopien derselben Aufgabe zählen einmal. Strittige Minuten zwischen verschiedenen Aufgaben werden keiner gutgeschrieben.
- Bei Serien gilt das Sitzungsfenster des Planers ab `sessionWindowStart`, frühestens am Tag nach dem vorigen Vorkommen. Auch erledigte und ausgesetzte Vorkommen schließen mit null Minuten ihr Fenster. Beginnt das Fenster vor einem angeforderten Zukunftsausschnitt, liest der Dienst die nötigen Vorbereitungstage zusätzlich.
- Tagesvorschlag und Wochenübersicht verwenden bei lokalen Serien das gespeicherte Fälligkeitsdatum des letzten abgeschlossenen Vorkommens. Bei einer Serie am Montag und Mittwoch zählt nach Abschluss des Montags die Vorarbeit vom Dienstag für Mittwoch. Bei der ersten Fälligkeit bleibt das gesamte reguläre Vorbereitungsfenster verfügbar.
- `workedMinutes` endet am Beobachtungszeitpunkt. Der Kern rechnet nutzbare künftige Blockminuten genau einmal an. `snapshot.forecast` übergibt die zum selben Lesevorgang gehörenden `recurrenceRules`. Weder `PlanningModel.blockedMinutesByTask` noch den bereits reduzierten Restaufwand als Eingabe der Prognose verwenden.

## Wochenplanung

Schritt 3 und 4 verwenden dieselben Fälligkeiten. Schritt 4 zeigt die Aufgabe einmal mit Zuordnung, Blocktagen und Frist. Die Schnellzuweisung prüft Aufgabe, frühesten Beginn, Kalenderblöcke und bestehende Planung erneut und speichert nur den lokalen Tag. Eine überholte Zuordnung darf ersetzt werden. Die Wochenansicht ist optional. Der Rückweg merkt sich die Woche während der laufenden App-Sitzung, lädt den gesicherten Rückblick und öffnet wieder Schritt 4. Über „Weiter“ bleiben Schritt 5 und der Abschluss erreichbar.

## Fristenprognose

„Einstellungen → Planung und Zeiten → Fristenprognose“ aktiviert die Einträge in Woche, Monat und Projektfortschritt. Die Option ist anfangs ausgeschaltet. Die Prognose benötigt vollen Kalenderzugriff und liest die ausgewählten Kalender. Die Simulation gilt bis zum Schließen des Blatts. Der Schalter für Erfahrungswerte gilt wie bisher für die gesamte Planung.

```swift
let scope = DeadlineForecastScope.month(containing: anchor, calendar: environment.planning.calendar)
let report = try await environment.deadlineCapacity.report(for: scope, simulate: false)
```

- `calendar(range)` erfasst die offenen persönlichen Aufgaben bis zum Ende der Seite. Der Kalender enthält alle Tage zwischen heute und einer späteren Seite. Die Monatsansicht verwendet den tatsächlichen Monatsletzten. Die nutzbare Zeit beginnt immer am Beobachtungszeitpunkt.
- `project(reference, facts: load.facts, incomplete: …)` vergleicht den Bedarf aller offenen, nicht archivierten Projektvorgänge einschließlich anderer Bearbeiter mit der eigenen freien Zeit. Die Ansicht zeigt veraltete oder unvollständige Projektdaten an. Für GitHub-Boards gelten Aufwand und Frist der jeweiligen Karte. Kalendertermine beeinflussen die freie Zeit projektübergreifend. Nur verknüpfte Kalenderfristen der Projektaufgaben werden im Projekt aufgelistet.
- Der Projektzeitraum reicht mindestens bis Monatsende und darüber hinaus bis zur letzten bekannten Aufgaben- oder Epic-Frist. Dadurch werden auch verknüpfte Termine für undatierte Aufgaben innerhalb dieses Zeitraums erkannt. Kalenderabfragen erfolgen je Kalenderjahr. Der Saldo und die Anrechnung von Blöcken laufen durchgehend über die Jahresgrenzen.
- `limits` enthält den kumulierten Bedarf je Zeitpunkt. Die früheste einschlägige Frist löst den Bedarf genau einmal aus. Spätere P1-, Epic-, Kalender- und Boardfristen bleiben als Prüfpunkte sichtbar. Die Spanne umfasst den geschätzten und den anhand der Messwerte korrigierten Rest. Fehlende Schätzungen sind separat ausgewiesen. Nur `simulate: true` setzt dafür die eingestellte Standarddauer ein.
- `tightDays` meldet Unterdeckung an Fristen, überzählige Minuten aus Wiederholungen und überbuchte Tageszuordnungen. Eine Zuordnung reserviert keine Uhrzeit. `advance(_:to:in:)` prüft die Aufgabe, Zuordnung und Blocklage vor dem Speichern erneut und ändert ausschließlich den lokalen Planungstag. Für Aufgaben mit Zeitblöcken öffnet sich die Aufgabenbearbeitung. Terminprobe und Arbeitszeitausnahme verwenden die bestehenden Dialoge.
