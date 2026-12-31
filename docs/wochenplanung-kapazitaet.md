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

`forecast.risks` enthält kumulierte Werte. `known` stellt ursprüngliche und korrigierte Schätzungen gegenüber. `missingEstimateCount` bleibt auch bei einer ausdrücklich angeforderten Simulation mit `defaultTaskMinutes:` erhalten. Fehlende oder doppelte Tage lösen `DeadlineForecast.CoverageError` aus, unvertretbar große Minutensummen `CalculationError.minuteOverflow`. Ein rechnerisch gedeckter Bedarf garantiert keine passenden zusammenhängenden Zeitfenster.

## Anrechnung der Vorarbeit

- Bei Einzelaufgaben zählt die verstrichene Zeit explizit verknüpfter Blöcke seit dem Tagesbeginn vor 60 Tagen. Tagwerk-URLs und manuelle Verknüpfungen gelten als Nachweis, ein früherer Termin mit gleichem Titel allein genügt nicht. Zeitgleiche Kopien derselben Aufgabe zählen einmal. Strittige Minuten zwischen verschiedenen Aufgaben werden keiner gutgeschrieben.
- Bei Serien gilt das Sitzungsfenster des Planers ab `sessionWindowStart`, frühestens am Tag nach dem vorigen Vorkommen. Auch erledigte und ausgesetzte Vorkommen schließen mit null Minuten ihr Fenster. Beginnt das Fenster vor einem angeforderten Zukunftsausschnitt, liest der Dienst die nötigen Vorbereitungstage zusätzlich.
- `workedMinutes` endet am Beobachtungszeitpunkt. Der Kern rechnet nutzbare künftige Blockminuten genau einmal an. `snapshot.forecast` übergibt die zum selben Lesevorgang gehörenden `recurrenceRules`. Weder `PlanningModel.blockedMinutesByTask` noch den bereits reduzierten Restaufwand als Eingabe der Prognose verwenden.

## Wochenplanung

Schritt 3 und 4 verwenden dieselben Fälligkeiten. Schritt 4 zeigt die Aufgabe einmal mit Zuordnung, Blocktagen und Frist. Die Schnellzuweisung prüft Aufgabe, frühesten Beginn, Kalenderblöcke und bestehende Planung erneut und speichert nur den lokalen Tag. Eine überholte Zuordnung darf ersetzt werden. Die Wochenansicht ist optional. Der Rückweg merkt sich die Woche während der laufenden App-Sitzung, lädt den gesicherten Rückblick und öffnet wieder Schritt 4. Über „Weiter“ bleiben Schritt 5 und der Abschluss erreichbar.
