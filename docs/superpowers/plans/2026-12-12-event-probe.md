# Terminprobe (Was-wäre-wenn) – Implementation Plan

> **For agentic workers:** Strang für Strang, Task für Task, jeweils mit TDD (erst der Test, dann der Code). Schritte als Checkbox (`- [ ]`). Review durch die Hauptsitzung. Höchstens zwei Umsetzungsagenten gleichzeitig; laufende Stränge anderer Runden zählen mit.

> **Status:** Stand 12.12.2026. Die Entscheidungen des Besitzers liegen vor (Abschnitt „Entscheidungen“), nichts ist gebaut, nichts im Simulator oder am Gerät geprüft. Code-Stand der Befunde: `79eaaee1` (`main` nach PR #443). Alle Pfade und Zeilenangaben wurden für diesen Plan am 12.12.2026 erneut im Quelltext nachgelesen. Andere Runden laufen parallel und können Zeilen verschieben: Vor jedem Strang `main` holen und die genannten Stellen am Namen wiederfinden, nicht an der Zeilennummer.

**Goal:** Die Person gibt einen gedachten Termin ein und sieht, bevor irgendetwas im Kalender steht, was er kostet: gefährdete Fristen, verdrängte Zeitblöcke und Aufgaben, die freie Zeit vorher und nachher und bis zu zwei bessere Zeitpunkte. Verwerfen hinterlässt keine Spur; erst das bestätigte Übernehmen trägt den Termin über den vorhandenen Schreibweg ein und bietet „Rückgängig“ an.

**Architecture:** Der Entwurf ist ein `EventDraft`. Die App bildet daraus einen gedachten `CalendarEvent` mit eigener Probe-ID, hängt ihn nur im Speicher an die gelesenen Termine an und lässt die vorhandene Pipeline `PlanningModel.dayPlan(...)` zweimal laufen: ohne und mit ihm. Die neue Kerndatei `EventProbe.swift` in `TagwerkCore` vergleicht beide Ergebnisse als reine Funktion (`probeImpact`) und ruft dafür nur `capacity(_:)`, `freeGaps` und `nextFreeSlot`; es gibt keine zweite Kapazitäts- oder Fristenrechnung. `EventProbeModel` (`@Observable`, gehört dem Blatt) hält Zustand und Übergänge; nichts wird gespeichert. Alternativen entstehen aus den freien Strecken ohne den Entwurf und werden wie der Entwurf selbst durch die Pipeline geprüft.

**Tech Stack:** Swift 6, SwiftUI (iOS 27), EventKit über `RemindersKit`, Swift Testing, XCUITest (`performAccessibilityAudit`), String Catalogs (Deutsch als Quellsprache, Englisch).

**Spec:** `docs/superpowers/specs/2026-12-12-event-probe-design.md` (Abschnitt „Entscheidungen des Besitzers“ ist verbindlich; Regeln der Rechnung in Abschnitt 6, Signaturen in 7.2, Abnahmekriterien AK1–AK30 in Abschnitt 11). Mockups: `docs/superpowers/mockups/2026-12-12-terminprobe/` (`index.html`, `mockup-TP1.html`, `mockup-TP2.html`, `mockup-TP3.html`). Formvorlagen: `2026-12-12-finance-module.md`, `2026-12-12-contact-visit-reminders.md`.

**Nicht in diesem Plan:** Probe für das Verschieben oder Löschen vorhandener Termine, Serientermine, mehrere Entwürfe oder gespeicherte Szenarien, automatisches Umplanen verdrängter Blöcke (auch kein Knopf „Blöcke neu planen“), Ziehen des Entwurfs in der Tagesansicht, langes Drücken auf eine Lücke (EP3), Assistent und Siri (EP4), Widget, Apple Watch, neue Abfragen bei Apple Maps, die 4-Stunden-Regel je Aufgabe und Tag und eine Warnstufe „knapp“ in der Fristenprüfung, Wochen- und Monatsansicht der Folgen, KI in der Probe.

## Entscheidungen (vom Besitzer, 12.12.2026, nicht neu verhandeln)

| Kürzel | Entscheidung | Wo im Plan |
|---|---|---|
| A2 | Entwurf als gedachter Termin durch die `dayPlan`-Pipeline; Vergleich als reine Kernfunktion | S1 (Kern), S2 (Pipeline) |
| TP-E1a | Einstiege: „＋“-Menü im Planen-Tab und „Folgen prüfen“ im Formular „Neuer Termin“ | S3 Task 3.3, 3.4 |
| TP-E2a | „Frei nachher“ aus `capacity(_:)`, darunter „davon X für verdrängte Blöcke nötig“ | S1 Task 1.3, S3 Task 3.2 |
| TP-E3a | Aufgaben ohne Block: Summe aus `capacity(_:)` plus die Aufgaben vom Ende der Tagesliste | S1 Task 1.4 |
| TP-E4a | G3 nur als sichere Aussage, mit Hilfetext | S1 Task 1.4, S3 Task 3.2 |
| TP-E5a | Ohne Folgen keine Alternativen | S4 Task 4.2, 4.3 |
| TP-E6a | Zeigen, was es gibt; 7 Tage, auf Wunsch 14; nie auffüllen | S4 Task 4.1–4.4 |
| TP-E7a | Fahrzeit nur aus bekannten Wegen (gelesen) und Handeingabe | S2 Task 2.2 |
| TP-E8a | Nichts wird automatisch umgeplant; Ausweichplätze werden genannt | S1 Task 1.3 |
| TP-E9a | Blaugrün, gestrichelt, schraffiert, Marke „Entwurf“ | S3 Task 3.2 |
| TP-E10a | „Rückgängig“ als Kapsel nach dem Übernehmen | S2 Task 2.4, S3 Task 3.4 |
| TP-E11a | Entwurf wird nicht gemerkt | S2 Task 2.3 (AK3), S3 Task 3.3 (AK4) |
| TP-E12a | Feld „Ort“ im Formular „Neuer Termin“ | S3 Task 3.1 |
| Zeitraum | heute bis 13 Tage nach dem Tag des Entwurfs, höchstens 21 Tage; weiter entfernt gilt die Hinweisregel | S1 Task 1.2 (`probeCoverage`), S3 Task 3.5 (Hinweise) |
| Rangzahl | lexikographisch nach Spec Abschnitt 6 | S1 Task 1.5 |
| Stränge | S1 Kern, S2 Modell, S3 Oberfläche, S4 Alternativen; S3 und S4 parallel nach S2 | Abschnitt „Stränge“ |

## Annahmen (gesetzt, gekennzeichnet)

| Nr. | Annahme | Begründung |
|---|---|---|
| A1 | Die ID des gedachten Termins ist `tagwerk-probe:<UUID>`, je Blatt einmal erzeugt; `externalID` ist `nil`, `version` ist `"probe"`, `isBusy` ist `true`, `url` ist `nil`. | Sie darf keine gespeicherte Marke treffen und nicht als Vorkommen einer Serie gelesen werden (`CalendarBlockRules.parseOccurrenceID`, `Packages/RemindersKit/Sources/RemindersKit/CalendarStore.swift:178`). Test in Task 2.2. |
| A2 | Die Probe rechnet 250 ms nach der letzten Eingabe; eine neuere Rechnung bricht die ältere ab. Die Eingabe bleibt währenddessen bedienbar. | Sonst rechnet jeder Tastendruck im Titel die Pipeline zweimal (der Titel entscheidet über die Verknüpfung). |
| A3 | `EventProbeModel` bekommt den Kalenderzugriff als Closure (`() -> AccessState`) und den Schreibweg als Closure (Vorgabe: `planning.createEventReportingErrors`). | `PlanningModel` kennt den Zugriffsstatus nicht (`environment.gateway.calendarAccessState`, `Settings/SettingsView.swift:135`); der Schreibfehler muss im UI-Test erzwingbar sein. |
| A4 | Die Handeingabe der Fahrzeit läuft in 5-Minuten-Schritten und wird als `TravelOverride` mit `.fixed(minutes:)` nur im Speicher an die Pipeline gegeben; „keine Fahrzeit“ ist `.none`. | So rechnet dieselbe Regel wie bei echten Terminen (`TravelOverride.swift:4–10, 64`, `PlanningModel+Travel.swift:18–32`); `TravelOverrideStore` wird nicht berührt. |
| A5 | Vorbelegung über EP1: wie „Neuer Termin“ (`suggestedBlockStart`, 60 Minuten, Plan-Kalender, `EventEditSheet.swift:38–42`). Der Entwurf trägt die Standard-Hinweise für Termine (`defaultEventReminders(isAllDay:)`), damit ein Termin aus der Probe dieselben Erinnerungen hat wie einer aus dem Formular. | Gleicher Termin, egal auf welchem Weg er entsteht. Über EP2 kommen die Hinweise aus dem Formular (`alarmsToWrite()`). |
| A6 | Aus EP2 heißt der Knopf oben links weiter „Verwerfen“. Er schließt die Probe und zeigt das Formular mit dem Stand, den es vor „Folgen prüfen“ hatte; in der Probe geänderte Zeiten wandern nicht zurück. Nach „Termin eintragen“ schließen beide Blätter. | „Verwerfen“ bleibt überall spurlos. Ob ein Rückweg mit Übernahme der Zeiten gewünscht ist, zeigt G6 (Offener Punkt O1). |
| A7 | Der offene Aufwand je Frist kommt aus `makePlanInput(...)` mit `only:` = alle offenen, nicht wiederkehrenden Aufgaben (`AIPlanning.swift:273`; „exactly these tasks, without rules and limits“), mit den Ankern des Probe-Zeitraums. Gezählt werden Aufgaben mit `important == true` und einer Grenze. | Keine eigene Regel dafür, was „wichtig“ ist und wie viel offen ist (`AIPlanning.swift:283–295`). |
| A8 | Welche Frist zu einer Grenze gehört: zuerst die Frist mit derselben `taskID`, sonst die Frist des Termins, aus dem der Anker stammt, sonst die Frist mit demselben Zeitpunkt (Epic). Findet sich keine im Zeitraum, zählt der Aufwand zum Bedarf, aber keine Frist wird dafür gemeldet (`ProbeDemand.deadlineID == nil`). | `PlanInputTask` trägt nur den Zeitpunkt des Ankers, nicht seine Herkunft (`AIPlanning.swift:171–193`). |
| A9 | Ändert sich `planning.days` (der Kalender hat sich geändert, die App hat neu geladen), rechnet ein offenes Blatt neu und zeigt den Hinweis aus Spec 9.2. | `DayPlan` ist `Equatable`; ein eigenes Signal für Kalenderänderungen gibt es nicht. |
| A10 | Zustände, die der Simulator nicht herstellen kann, und feste Entwürfe für UI-Tests kommen über das Startargument `-TagwerkUITestProbe <name>` (nur Debug und Simulator, Muster `UITestMode`/`UITestScreen`). Es öffnet das Blatt mit einem vorbelegten Entwurf. | Datumswähler sind im UI-Test unzuverlässig; „kein Zugriff“ und „Schreibfehler“ lassen sich mit dem echten `EKEventStore` des Simulators nicht erzwingen. |
| A11 | Für jede Rechnung mit dem Entwurf (und jeden Kandidaten) werden nur die Tage neu gerechnet, die der Termin berührt, und je ein Nachbartag; die übrigen Tage stammen aus dem Lauf ohne Entwurf. | Spec 8.4; zugleich der erste Hebel für AK30. Abgesichert durch AK6 und den Test `subrangePlans_equalTheSliceOfTheFullRange` (Task 2.2). Trägt die Abkürzung nicht, rechnet die Probe den ganzen Zeitraum zweimal. |
| A12 | Der Kalender wird im Bestätigungsschritt gewählt (Vorgabe: Plan-Kalender). Ein Wechsel rechnet neu, weil ein Fristkalender die Bedeutung ändert; das Bestätigungsblatt bleibt offen und zeigt die neuen Folgen. | Mockup TP2b; `ImportantDeadline.swift:96–97`. |

## Abweichungen vom Entwurf und Korrekturen

Gegenüber dem ersten Entwurf (Vorrunde) geändert; die Spec enthält alle Punkte schon:

1. **Zeitraum 21 statt 42 Tage** (Entscheidung). Die Obergrenze greift damit schon bei einem Entwurf, der mehr als 7 Tage entfernt liegt. Die Spec unterscheidet drei Fälle (A nah, B Obergrenze greift, C weiter weg); in Fall C wird G3 nicht ausgewertet. Der erste Entwurf ließ G3 für den abgeschnittenen Zeitraum offen.
2. **E3 (`isLate`) wandert von S2 nach S1** und ist mehr als eine Sichtbarkeitsänderung: Die Funktion nimmt ein ganzes `PlanInput` (`AIPlanning.swift:909`); der Kern bekommt eine Fassung mit den drei gelesenen Werten.
3. **E2 braucht zwei Eingaben:** die Fristen und die Zuordnung Termin → Aufgabe. `AIPlanner.deadlineAnchors()` liest heute `planning.linkedTask(eventID:)`, also die Verknüpfungen der gezeigten Tage (`PlanningModel.swift:877`); die Probe gibt die ihres Zeitraums (`DayPlan.links`, `PlanningModel.swift:72–73`).
4. **`FakeCalendarStore` zählt keine Schreibaufrufe** (nur `updateSpans`, `FakeCalendarStore.swift:16`). S2 ergänzt ein Schreibprotokoll und einen einstellbaren Fehler.
5. **Kalenderzugriff und Schreibweg werden dem Modell übergeben** (A3).
6. **`EventProbeModel.TravelChoice` heißt `TravelInput`:** `TravelChoice` gibt es schon in `TagwerkCore` (`TravelOverride.swift:46`).
7. **`ProbeCoverage` und `probeCoverage(...)` sind neu im Kern**; `ProbeContext` und `ProbeImpact` tragen sie, damit die Oberfläche sagen kann, was nicht geprüft wurde.
8. **Die Farben liegen in `app/Design/Colors.xcassets`**, nicht in einem Ordner unter `Tagwerk/`.

Zeilenverweise haben sich gegenüber der Vorrunde nicht verschoben (derselbe Code-Stand).

## Global Constraints

- **Texte:** Deutsch im Quelltext, Englisch im Katalog. Jeder Task trägt seine Zeichenketten selbst ein: `scripts/sync-strings.sh`, Englisch in `scripts/translations/en.json`, `scripts/apply-translations.py`; prüfen mit `scripts/sync-strings.sh --check` und `scripts/check-strings.py --require-english`. Alle Texte der Probe stehen in `app/Tagwerk/Localizable.xcstrings`; der Kern enthält keine Texte der Oberfläche. Kataloge nie von Hand zusammenführen (`scripts/merge-xcstrings.py` ist der Merge-Treiber).
- **Mehrzahl:** zwei Texte und `count == 1 ? … : …`, keine Pluralvarianten im Katalog.
- **Keine Parallel-Logik:** `EventProbe.swift` rechnet keine Kapazität, keine belegten Minuten und keine Fristenmenge selbst. Kapazität nur über `capacity(_:)`, freie Strecken nur über `freeGaps`/`nextFreeSlot`, Fristen nur aus `importantDeadlines`, „zu spät“ nur über `isLate`. `Capacity.swift`, `ImportantDeadline.swift`, `LinkResolver.swift` und `TimeGrid.swift` bleiben unverändert.
- **Kein Schreiben vor der Bestätigung:** Bis `confirmAccept()` gibt es keinen Aufruf einer schreibenden Methode von `CalendarStore`, keinen Schreibzugriff auf SwiftData, `UserDefaults`, `TravelTimeCache`, `TravelOverrideStore` oder `SuggestionStore` und keinen Aufruf von `TravelTimeEstimating`. `planning.days` und alles, was die Tagesansicht zeigt, bleibt unverändert.
- **Nichts wird gespeichert:** kein Modell, kein Feld in `AppSettings`, keine Datei. Schema und Sicherung bleiben unberührt.
- **Nie nur Farbe:** Entwurf, Gefährdung und Verdrängung tragen immer Text und Symbol. Textfarben nur die benannten Töne aus `Common/TextTones.swift` (dazu der neue Ton `.probeText`); `scripts/check-colors.py` bleibt grün.
- **Zeiten:** Arbeitszeit und Pause sind Wanduhr-Minuten, alle anderen Intervalle verstrichene Minuten (`AIPlanning.swift:32–35`). Der Kern rechnet nie selbst zwischen beiden um, sondern nutzt `PlanInputDay` und `PlanDay.date(wallMinutes:calendar:)`.
- **UI-Tests und CI:** Jede neue UI-Testklasse bekommt eine Zeile in `app/TagwerkUITests/ui-test-durations.txt` (Schätzwert, im letzten Task des Strangs nachmessen). Jeder Audit ist eine eigene Testmethode mit frischem Start und festem Takt (`AuditAllowlist.fixedClockArguments`, `AuditAllowlist.audit(_:screen:for:)`). UI-Tests prüfen Kennungen und Textanfänge, keine ganzen Sätze mit Datum. Kein neuer Eintrag in `AuditAllowlist.swift` ohne Messung (`MESSEN`).
- **Tests nur über `scripts/ci-remote-test.py`** (`AGENTS.md`): kein lokales `xcodebuild`, kein Aufruf von `app/test-all.sh`, kein eigener Simulator, keine fremden Prozesse beenden. Getestet wird der gepushte Commit.
- Code-Bezeichner, Kommentare, Log- und Testmeldungen englisch. Keine Titel, Orte oder Zeiten von Terminen in `Logger`- oder `print`-Aufrufen. Commits im Stil `feat: …`/`fix: …`/`test: …`, ohne Hinweis auf Werkzeuge, ohne Co-Authored-By. Branches heißen wie in der Tabelle „Stränge“.
- Auffällige Fehler werden behoben, auch wenn sie schon vorher bestanden; ein Wackeltest wird mit `--repeat` gemessen und an der Ursache behoben.

## Review Focus

Eingaben und Zustände, die am ehesten leise falsche Ergebnisse oder ungewollte Schreibzugriffe erzeugen; jede hat ihren Test im genannten Task.

1. **Die Probe zeigt etwas anderes als der Tagesplan nach dem Übernehmen** (Entwurf mit Ort zwischen zwei Terminen mit Ort, Entwurf mit dem Titel einer Aufgabe, Entwurf im Fristkalender, Zusammenführungsregel greift): AK6 in Task 2.2.
2. **Ein Schreibzugriff vor der Bestätigung** (Neuberechnung, Wahl einer Alternative, Öffnen und Schließen des Bestätigungsblatts, Fahrzeit mit unbekanntem Weg): AK1, AK3 in Task 2.3, erweitert in Task 4.3.
3. **Doppelt oder auf veraltetem Stand geschrieben** (Doppeltipp, Kalender ändert sich zwischen Vorschau und Bestätigung, Schreibfehler): AK18–AK20 in Task 2.4.
4. **Eine Frist wird als geprüft ausgegeben, die es nicht ist** (Fall B und C, Frist ohne Uhrzeit, Frist schon vorher gefährdet, Frist vor heute): Task 1.2 und 1.4.
5. **Verstrichene gegen Wanduhr-Minuten** (28.03.2027, 31.10.2027, Entwurf über Mitternacht, Kandidat „gleiche Uhrzeit“ an einem Umstellungstag): AK23, AK24 in Task 1.3, 1.5 und 4.1.
6. **Die Probe-ID trifft etwas Gespeichertes** (Fristmarke, Vorbereitungsziel, Fahrzeit-Wahl, Verknüpfung von Hand) oder wird als Serie gelesen: Task 2.2.
7. **Eine Alternative mit eigenen Folgen** (freie Strecke, aber G3 kippt; Wege der Nachbartermine ändern sich; Kandidat außerhalb des Zeitraums): AK13, AK15 in Task 4.2, 4.3.

## Ausgangslage (Befund, mit Datei:Zeile)

Pfade unter `app/`, Stand `79eaaee1`.

| Stelle | Ist |
|---|---|
| `Packages/TagwerkCore/Sources/TagwerkCore/Capacity.swift:4, 50, 68, 85, 89–92, 97–104, 110–145, 152–160, 163–176` | `CapacityInput`, `CapacityBreakdown`, `DayCapacity`, `remainingMinutes`, `untimedOverflowMinutes`, `bufferedEventIntervals`, `capacity(_:)` (freier Tag `:112–117`, Beschneiden auf die Arbeitszeit `:122`, Blockanteil `:125–129`, `nowMinutes` `:136–143`), `freedMinutes` (Vorbild für „kopieren, ändern, zweimal rechnen“), `busyIntervals` (ganztägig, frei und verknüpft zählen nicht, `:169`). |
| `…/AIPlanning.swift:32–35, 36–147, 258, 273, 283–295, 524–529, 613, 657, 791–834, 909–918, 1107–1143` | Einheiten; `PlanInputDay`; `maximumDailyMinutesPerTask`; `makePlanInput` mit `anchor(of:)`, `isImportant`, `remaining`, `deadline(_:)`; `WorkdayLimits` (7:00, 21:00); `.overlapsEvent`; `validate(_:input:)` (öffentlich); `validateBlocks` (privat; belegte Zeit `:801`, Ablehnung `:820`, freie Zeit `:834`); `isLate` (privat, nimmt `PlanInput`, liest `today`, `earliestWorkDay`, `nowMinutes`); `freeGaps(_:fromMinutes:)` (leer am freien Tag, `:1109`), `largestFreeSlot`, `nextFreeSlot`. |
| `…/TimeGrid.swift:4–6, 17–34, 37–52` | `snapped`, `freeGaps(hours:busy:lunch:buffer:from:minimum:)`, `columns(for:)`. |
| `…/ImportantDeadline.swift:21–24, 27–63, 68–114` | `DeadlineKind`, `ImportantDeadline` (`taskID`, `eventID`, `time`), `importantDeadlines(...)` (Fristkalender `:96–97`). |
| `…/LinkResolver.swift:25–50`, `…/PlanDay.swift:52–58`, `…/TravelOverride.swift:4–10, 46, 64` | Verknüpfung über URL, Hand, `#Nummer`, Titel (`:42–47`); `date(wallMinutes:calendar:)`; `TravelOverrideMode`, `TravelChoice`, `TravelOverride`. |
| `Packages/TagwerkCore/Tests/TagwerkCoreTests/` | `CapacityRulesTests.swift`, `AIPlanningTests.swift`, `TimeGridTests.swift`, `ImportantDeadlineTests.swift`: Muster für Helfer und Aufbau. |
| `test-all.sh:119–126` | `TagwerkCore` läuft in der Paket-Stufe auf macOS (kein Simulator). |
| `Tagwerk/Planning/PlanningModel.swift:56–86` | `DayPlan` (`Equatable`): `capacity`, `capacityInput`, `deadlines`, `events`, `blocks`, `assigned`, `openToday`, `links` (`:72–73`), `planInput` (optional), `travel`. |
| `…/PlanningModel.swift:458–460, 464–504` | `dayPlans(in:withDeadlines:)` (intern) ruft `dayPlansAndState` (privat). Dort: Termine lesen `:472`, `markedIDs` `:473`, `markedEvents` `:474`, Verknüpfungen `:476`, Fristen `:478–481`, Fahrzeit-Overrides `:488`, Schleife über die Tage `:494–502`. |
| `…/PlanningModel.swift:877, 1137, 1230, 1429–1432, 1932, 1939–1963, 1974, 2012–2016, 2024–2027, 2081–2166, 2199` | `linkedTask(eventID:)` (gezeigte Verknüpfungen), `mergeRules`, `markedEvents`, `showsHourGrid`, `writableCalendars`, `fitText`/`overlap`, `defaultEventCalendarID`, `createEventReportingErrors`, `deleteEventReportingErrors`, `dayPlan(...)` (privat; Minuten der Aufgaben ohne Block `:2117–2129`, Reihenfolge `:2121`), Fenster der Fristenkarte (13 Tage). |
| `Tagwerk/Planning/PlanningModel+Travel.swift:18–32` | `travelSegments(for:events:overrides:includeTravel:)`: Handwerte zuerst, sonst nur gelesene Zeiten (`resolvedTimes`) und vorläufige Schätzungen; leer, wenn „Fahrzeit berücksichtigen“ aus ist. |
| `Tagwerk/Planning/TravelTimeService.swift:8, 158, 180`, `TravelTimeCache.swift:96–118` | `TravelTimeEstimating`, `resolvedTimes` (liest), `fetchMissing` (fragt Apple Maps und schreibt). |
| `Tagwerk/AI/AIPlanner.swift:253–273, 286, 716–752, 755–766` | `accept` (Sperre `:255`, `reload` `:258`), `isAccepting`, `makeInput`, `deadlineAnchors()` (privat). |
| `Tagwerk/Planning/EventEditSheet.swift:26–43, 49–59, 96–98, 150–166` | Vorbelegung neuer Termine, Formular ohne Feld „Ort“, Fußtext mit `fitText`, Fehlermeldung, Sichern über `createEventReportingErrors`. |
| `Tagwerk/Planning/PlanView.swift:37–47, 134–136, 169` | `UndoCenter.Notice` für „Vorschläge verworfen“, Knopf „Neuer Termin“ (`plus`), Blatt `EventEditSheet`. |
| `Tagwerk/Tasks/UndoCenter.swift:15–41` | `Notice(title:action:)` mit `caption`, `symbol`, `actionHint`, `onExpire`; gezeigt mit `environment.undo.show`. |
| `Tagwerk/Planning/SuggestionViews.swift:98–138`, `TimelineCanvas.swift:211–221`, `CapacityBar.swift:22, 26–105` | Lila gestrichelte Vorschläge (Abgrenzung), `CapacityText` (Sätze der Kapazitätskarte), Balken für VoiceOver verborgen. |
| `Packages/RemindersKit/Sources/RemindersKit/CalendarStore.swift:28–69, 151, 178`, `ReminderRecord.swift:67–69` | `EventDraft` (`hasValidRange` `:60`), `occurrenceID`, `parseOccurrenceID`, `AccessState`. |
| `Design/Colors.xcassets`, `Tagwerk/Common/TextTones.swift:6–18`, `scripts/check-colors.py` | Benannte Farben (`TextPurple`, `NowMarkerFill` …), Töne für Text, Prüfung der Textfarben. |
| `Tagwerk/Common/AccessibilityID.swift:4` | Kennungen als verschachtelte Enums. |
| `TagwerkTests/Fakes/FakeCalendarStore.swift:7–60`, `Fakes/FakeTravelEstimator.swift:7`, `PlanningModelTests.swift:1–50` | Kalender-Fake ohne Schreibzähler; Fake für Apple Maps; Aufbau eines `PlanningModel` im Test (`ModelContainerFactory.make(inMemory: true)`, `testCalendar()`, `testNow`). |
| `Tagwerk/App/UITestMode.swift:21–51`, `App/UITestScreen.swift:8–15`, `App/DemoData.swift:115, 210 ff.` | Startargumente, Bildschirme zum direkten Öffnen, Demo-Daten (heute und morgen 9:00–18:00 Arbeitszeit; heute „Seminar“ 10:00–12:30, „Sprechstunde“ 15:00–16:00; morgen „Teamtreffen“ 9:30–11:00, Zeitblock „Pretest vorbereiten“ 14:00–15:00, „Sport“ 17:00–18:00; in drei Tagen „Klausur Statistik“ 10:00–12:00 im Fristkalender). |
| `TagwerkUITests/UITestCase.swift:12, 17, 41`, `AuditAllowlist.swift:12, 658`, `BibleReadingPlanUITests.swift:10, 250–262` | `timeout`, `morningClockArguments` (9:30), `extraLaunchArguments`, fester Takt, `audit`, Muster der AX5/dunkel-Klasse. |
| `TagwerkUITests/ui-test-durations.txt`, `nightly-only.txt` | Gewichte der Shards (`PlanUITests` 260, `PlanOverlapUITests` 50, `UndoCapsuleUITests` 330), Klassen nur für die Nacht. Kein UI-Test sucht heute den Text „Neuer Termin“. |

## Kern (`Packages/TagwerkCore/Sources/TagwerkCore/`)

Die Signaturen stehen in Spec 7.2 und gelten unverändert. Aufteilung:

- **`EventProbe.swift` (S1):** alle Typen (`ProbeDay`, `ProbeBlock`, `ProbeEvent`, `ProbeUntimedTask`, `ProbePlacement`, `ProbeDemand`, `ProbeCoverage`, `ProbeContext`, `ProbeImpact`, `ProbeNote`, `ProbeScore`, `ProbeSlot`, `ProbeCandidate`), `probeCoverage(...)` und `probeImpact(before:after:context:)`. `ProbeCandidate` wird schon hier erklärt, damit S2 und S3 den Typ kennen.
- **`EventProbeAlternatives.swift` (S4):** `probeCandidates(...)` und `probeAlternatives(_:original:)`.
- **`AIPlanning.swift` (S1):** die interne Fassung von `isLate` mit `today`, `earliestWorkDay`, `nowMinutes`; die vorhandene private Funktion ruft sie auf.

Festlegungen, die über die Spec hinaus für den Code gelten:

```swift
public enum ProbeNote: Sendable, Hashable {
    case dayOff, outsideWorkHours, insideLunch, allDay, inThePast, becameBlock, isDeadline
}

/// Lexicographic: smaller is better (spec section 6).
public struct ProbeScore: Sendable, Hashable, Comparable {
    public var newDeadlineRisks: Int
    public var displacedBlockMinutes: Int
    public var overlappedEvents: Int
    public var addedOverflowMinutes: Int
    public var lostFreeMinutes: Int
}
```

- `probeImpact` verlangt `before.map(\.day) == after.map(\.day)`; bei ungleichen Listen ist das Ergebnis leer (kein Absturz), und ein Test hält das fest.
- Der Kollisionsbereich eines Tages ist `bufferedEventIntervals` für das Intervall des Entwurfs, vereinigt mit `draft.travel`. Er wird aus `after[d].capacityInput` und `after[d].draft` gebildet, nicht neu aus Uhrzeiten.
- Ausweichplatz: `nextFreeSlot` auf dem `planInput` des Tages „nachher“ ohne den verdrängten Block, ab jetzt; reicht der Tag nicht, die folgenden Tage des Zeitraums in Reihenfolge. Ein Platz gilt nur, wenn `isLate(day:endMinutes:limit:…)` für `block.limit` `false` liefert.
- Freie Zeit bis zu einer Grenze: Summe der `freeGaps`-Längen der Tage von heute (ab `nowMinutes`) bis zum Tag der Grenze; am Tag der Grenze nur der Teil vor ihrer Uhrzeit. Ohne Uhrzeit zählt der ganze Tag.
- `coverage.checksRemainingTime == false` (Fall C): Es entsteht kein Grund `.notEnoughTime`, und `alreadyAtRisk` enthält nur Fristen, die schon vorher nach G1 oder G2 betroffen waren. Fristen vor `deadlinesUncheckedBefore` und nach `deadlinesUncheckedAfter` werden nie gemeldet.
- `hasConsequences` ist `score.newDeadlineRisks + score.displacedBlockMinutes + score.overlappedEvents + score.addedOverflowMinutes > 0`.

## App-Modell (`Tagwerk/Planning/`)

**`PlanningModel.swift` (S2, E1 und E2).**

```swift
func dayPlans(in range: ClosedRange<PlanDay>, withDeadlines: Bool = true,
              hypothetical: [CalendarEvent] = [], extraTravelOverrides: [TravelOverride] = []) async -> [DayPlan]

/// Deadline events linked to a task are that task's anchor; `taskID` maps an event ID to its task.
func deadlineAnchors(for deadlines: [ImportantDeadline], taskID: (String) -> TaskID?) -> [TaskID: DueDate]
```

`dayPlansAndState` bekommt dieselben zwei Parameter: `hypothetical` wird nach dem Lesen an `raw` angehängt (vor `markedIDs`, `:473`), `extraTravelOverrides` an die gelesenen Overrides (`:488`). Mit leeren Vorgaben ist das Verhalten aller heutigen Aufrufer unverändert. `AIPlanner.deadlineAnchors()` ruft die neue Funktion mit `planning.days.flatMap(\.deadlines)` und `{ planning.linkedTask(eventID: $0)?.id }` auf.

**`PlanningModel+Probe.swift` (S2).**

```swift
extension PlanningModel {
    /// The event a draft would become; lives in memory only (assumption A1).
    func probeEvent(for draft: EventDraft, id: String) -> CalendarEvent

    /// The day plans of `coverage.range` without and with `event`. With `reusing`, only the days `event` touches
    /// (and one neighbour on each side) are computed again. Reads only; changes nothing that is shown.
    func probeDays(coverage: ProbeCoverage, adding event: CalendarEvent, travelOverride: TravelOverride?,
                   reusing before: [DayPlan]? = nil) async -> ProbeDays
}

struct ProbeDays {
    var beforePlans: [DayPlan]
    var afterPlans: [DayPlan]
    var before: [ProbeDay]
    var after: [ProbeDay]
    var context: ProbeContext
    var travel: ProbeTravelNote            // known(minutes), unknown, manual(minutes), none, off
}
```

Ablauf von `probeDays`: (1) `beforePlans` = `reusing` oder `dayPlans(in: coverage.range)`; (2) `afterPlans` = `dayPlans(in: berührte Tage, hypothetical: [event], extraTravelOverrides: …)`, in `beforePlans` eingesetzt (A11); (3) Abbildung `DayPlan → ProbeDay`: `blocks` aus `DayPlan.blocks` und `links` (Grenze je Aufgabe aus Fälligkeit und Anker), `events` aus `DayPlan.events` ohne die Probe-ID, `untimed` aus `assigned + openToday` in dieser Reihenfolge mit den Minuten wie in `dayPlan` (`:2117–2129`), `draft` aus dem Termin mit der Probe-ID (in `events` oder, wenn verknüpft, in `blocks`) und seinen Fahrzeitblöcken aus `DayPlan.travel`; Tage ohne `planInput` werden nicht abgebildet; (4) `context`: Fristen aus `afterPlans.flatMap(\.deadlines)`, Anker über `deadlineAnchors(for:taskID:)` mit den `links` des Zeitraums, Bedarf nach A7 und A8.

**`EventProbeModel.swift` (S2).** Wie Spec 7.2, mit `TravelInput` statt `TravelChoice` und:

```swift
struct ProbeResult: Equatable {
    var impact: ProbeImpact
    var draftDays: [DayPlan]                // the "after" plans of the days the draft touches, for the timeline
    var travel: ProbeTravelNote
    var alternatives: ProbeAlternativesState // .notSearched until strand S4
    var computedAt: Date
}
enum ProbeAlternativesState: Equatable {
    case notSearched
    case searching
    case found([ProbeAlternative], rejected: [ProbeAlternative], canExtend: Bool)
    case none(rejected: [ProbeAlternative], canExtend: Bool)
}
struct ProbeAlternative: Equatable, Identifiable {
    var candidate: ProbeCandidate
    var impact: ProbeImpact
    var start: Date
    var end: Date
    var id: ProbeCandidate { candidate }
}
```

`init(planning:draft:calendarAccess:write:now:)`. `recompute()`: Zugriff prüfen (`!= .fullAccess` → `.unavailable`, nichts lesen), `draft.hasValidRange` und nicht leerer Titel (sonst `.editing`), Entwurf ganz vor heute (nur Hinweis), `probeCoverage`, `probeDays`, `probeImpact`, `.preview`. `confirmAccept()`: Sperre gegen Doppeltipp, `await planning.reload()`, neu rechnen; weicht `impact` vom gezeigten ab → `.preview(neu)` mit `calendarChangedNotice`, kein Schreiben; sonst `write(draft)`; Fehler → `.failed(message:result)`, Eingaben bleiben. `undoAccept(_:)` ruft `deleteEventReportingErrors(_:span: .thisEvent)`.

## Oberfläche

Neue Dateien in `Tagwerk/Planning/`:

| Datei | Inhalt | Strang |
|---|---|---|
| `EventProbeText.swift` | alle Sätze der Probe als reine Funktionen (Ergebnis-Satz, VoiceOver-Texte, Hinweise, Gründe der Gefährdung, Begründung einer Alternative); nutzt `CapacityText` für die Kapazität | S3 (Alternativen-Texte S4) |
| `EventProbeSheet.swift` | Blatt mit Leiste („Verwerfen“ oben links), Marke „ENTWURF · nicht im Kalender“, Eingabe, Ergebnis, feste Leiste „Übernehmen …“; Zustände `editing`, `computing`, `preview`, `failed`, `unavailable` | S3 |
| `ProbeTimeline.swift` | nicht bedienbarer Ausschnitt der Zeitleiste aus `ProbeResult.draftDays` mit `columns(for:)`; „ganzer Tag“ klappt auf; bei `showsHourGrid == false` und in Bedienungshilfen-Größen eine Liste | S3 |
| `ProbeResultViews.swift` | „Freie Zeit“ (vorher, mit Entwurf, Zeile „davon … nötig“), „Gefährdete Fristen“ mit Hilfetext und „War schon gefährdet“, „Verdrängt“ (Blöcke mit Ausweichplatz, Aufgaben ohne Uhrzeit), Hinweiszeilen (Fall B und C, Randfälle aus Spec 10) | S3 |
| `ProbeConfirmSheet.swift` | Bestätigung TP2b: Termin, Kalender (Auswahl), Folgen in Worten, „Termin eintragen“ oder „Trotzdem eintragen“, „Zurück zur Probe“ | S3 |
| `ProbeAlternativesViews.swift` | Abschnitt „Alternativen“ (Kurzform, „Vergleichen“), Vergleichsblatt TP2a, Zustand „Keine Alternative gefunden“ (TP3b) mit „Suche auf 14 Tage erweitern“ und „Dauer oder Fahrzeit ändern“, Fußzeile „Geprüft und verworfen“ | S4 |

Geändert: `PlanView.swift` (Knopf „＋“ wird `Menu` mit „Neuer Termin“ und „Termin probieren …“; Kapsel „Termin eingetragen“ mit „Rückgängig“ über `environment.undo.show`; nach dem Übernehmen `model.anchor` auf den Tag des Termins), `EventEditSheet.swift` (Feld „Ort“ unter dem Titel für neue und vorhandene Termine; Knopf „Folgen prüfen“ im Fußbereich des ersten Abschnitts, nur bei `existing == nil` und nicht ganztägig gesperrt), `Common/AccessibilityID.swift` (`enum EventProbe` und zwei Kennungen des Menüs), `Common/TextTones.swift` (`.probeText`), `Design/Colors.xcassets` (`ProbeDraft`, `TextProbe`, je hell und dunkel).

Feste Texte (Deutsch, Quelle der Katalogeinträge): „Termin probieren …“, „Terminprobe“, „Verwerfen“, „ENTWURF · nicht im Kalender“, „Folgen prüfen“, „Übernehmen …“, „Trägt erst nach deiner Bestätigung ein“, „Passt ohne Folgen.“, „Freie Zeit“, „Vorher“, „Mit Entwurf“, „davon … für verdrängte Blöcke nötig“, „Gefährdete Fristen“, „War schon gefährdet“, „Zeit reicht nicht mehr: … fehlen“, „Gerechnet wird, ob der offene Aufwand in die freie Zeit bis zur Frist passt. Reicht sie, ist das noch keine Zusage.“, „Verdrängt“, „Platz für den ganzen Block: … Die Probe verschiebt ihn nicht.“, „Kein Platz vor der Frist.“, „passt nicht mehr in die freie Zeit“, „Fristen nach dem … nicht geprüft.“, „Fristen vor dem … nicht geprüft. Ob die Zeit bis zu späteren Fristen reicht, ist bei einem so fernen Termin nicht geprüft.“, „Termin eintragen?“, „Termin eintragen“, „Trotzdem eintragen“, „Zurück zur Probe“, „Danach kannst du den Termin mit ‚Rückgängig‘ wieder entfernen.“, „Termin eingetragen“, „Termin nicht gesichert“, „Der Kalender hat sich geändert. Die Probe wurde neu gerechnet.“, „Ohne Zugriff auf den Kalender kann Tagwerk die Folgen nicht rechnen.“, „Einstellungen öffnen“, die Sätze der Randfälle aus Spec 10 und, in S4, „Alternativen“, „Vergleichen“, „Keine Alternative gefunden“, „Suche auf 14 Tage erweitern“, „Dauer oder Fahrzeit ändern“, „Geprüft und verworfen: …“.

## Barrierefreiheit

Nach Spec 9.4. Für die Umsetzung heißt das: Nach jeder Rechnung `AccessibilityNotification.Announcement` mit dem Ergebnis-Satz; jede Abschnittsüberschrift mit `.accessibilityAddTraits(.isHeader)`; der Entwurfsblock und „Freie Zeit“ sind je ein Element mit vollständigem Satz aus `EventProbeText`, die Balken sind verborgen; jede Alternative ist ein Knopf mit dem Hinweis „Setzt den Entwurf auf diese Zeit. Trägt nichts ein.“; „Übernehmen …“ trägt den Hinweis „Fragt vor dem Eintragen nach.“ „Vorher“ und „Mit Entwurf“ stehen über `ViewThatFits` neben- oder untereinander. Keine festen Höhen; Tippziele mindestens 44 × 44 Punkt. „Bewegung reduzieren“ lässt das Einblenden weg.

## Demo-Daten und Startargumente für UI-Tests

Neues Startargument `-TagwerkUITestProbe <name>` in `UITestMode.swift` (A10). Es öffnet beim Start das Blatt „Terminprobe“ über dem Planen-Tab. Alle Zeiten beziehen sich auf die vorhandenen Demo-Daten und die feste Uhr 9:30.

| Name | Entwurf oder Zustand | Erwartetes Bild |
|---|---|---|
| `displaced` | „Zahnarzt“, morgen 14:00, 60 Minuten | verdrängt den Zeitblock „Pretest vorbereiten“ (60 Minuten); Ausweichplatz wird genannt |
| `deadline` | „Zahnarzt“, in drei Tagen 10:30, 60 Minuten | überschneidet „Klausur Statistik“; Frist gefährdet (G1) |
| `free` | „Zahnarzt“, morgen, 30 Minuten in einer freien Strecke | „Passt ohne Folgen.“ (TP3a); die Uhrzeit wird in Task 3.5 am Demo-Stand festgelegt (Pause und Puffer der Demo-Einstellungen bestimmen sie) |
| `dayOff` | „Zahnarzt“, am nächsten Tag ohne Arbeitszeit, der nicht heute oder morgen ist | „Kein Arbeitstag …“ (TP3e) |
| `capped` | „Zahnarzt“, in zehn Tagen 10:00 | Hinweis „Fristen nach dem … nicht geprüft.“ (Fall B) |
| `far` | „Zahnarzt“, in dreißig Tagen 10:00 | Hinweis „Fristen vor dem … nicht geprüft. …“ (Fall C) |
| `unavailable` | Zugriffs-Closure liefert `.denied` | „Ohne Zugriff auf den Kalender …“ mit „Einstellungen öffnen“ (TP3c) |
| `writeFailure` | wie `displaced`, der Schreibweg wirft | nach „Trotzdem eintragen“: „Termin nicht gesichert“, Eingaben bleiben (TP3d) |

`DemoData.swift` bleibt unverändert, solange `dayOff` einen freien Tag in den Demo-Einstellungen findet; sonst bekommt `uiTestWorkdayOverrides` (`:115`) unter diesem Argument einen freien Tag. Bestehende Tests sehen das Argument nicht und damit keine Änderung außer dem Menü am „＋“.

## Tests und CI

Getestet wird der gepushte Commit. `--where auto` ist Standard; `--repeat` nur zum Messen.

| Kürzel | Befehl | Wann |
|---|---|---|
| `FAST` | `scripts/ci-remote-test.py PlanOverlapUITests --fast yes` | S1 und S2 nach jedem Task: Paket-Tests (TagwerkCore auf macOS), App-Unit-Tests, Katalogprüfung, dazu `PlanOverlapUITests` (50 s) als kurze UI-Auswahl. |
| `S2-BESTAND` | `scripts/ci-remote-test.py PlanUITests EventReminderUITests` | S2 am Ende (`dayPlans` und `AIPlanner` angefasst). |
| `S3-NEU` | `scripts/ci-remote-test.py EventProbeUITests --fast yes` | S3 nach jedem Task mit Oberfläche. |
| `S3-BESTAND` | `scripts/ci-remote-test.py PlanUITests PlanOverlapUITests EventReminderUITests EventReminderMarkUITests UndoCapsuleUITests DayGridDragUITests AccessibilityAuditUITests AccessibilityAuditLargeTextUITests` | S3 nach Task 3.1 (Formular geändert), nach Task 3.3 („＋“ wird Menü) und am Ende. |
| `S4-NEU` | `scripts/ci-remote-test.py EventProbeAlternativesUITests --fast yes` | S4 ab Task 4.5; davor `FAST`. |
| `S4-BESTAND` | `scripts/ci-remote-test.py EventProbeUITests PlanUITests` | S4 am Ende. |
| `AX5` | `scripts/ci-remote-test.py EventProbeLargeTextUITests` | S3 Task 3.6, S4 Task 4.5; die Klasse steht in `nightly-only.txt`. |
| `MESSEN` | `scripts/ci-remote-test.py <Klasse> --repeat 4 --collect-all` | Vor jedem Eintrag in `AuditAllowlist.swift` und bei einem Wackeltest. |

Exit-Codes: 0 grün, 1 rot, 3 abgelehnt (Branch nicht gepusht), 4 Wartezeit abgelaufen (`--attach RUN_ID`), 5 Lauf nicht gefunden, 6 abgebrochen. Pull Requests testet die CI vollständig (`Tests (fast)`, `Tests (ui)`); ein eigener voller Lauf davor ist nicht nötig.

**Wo welcher Test läuft:**

| Ebene | Dateien | Läuft |
|---|---|---|
| Kern | `Packages/TagwerkCore/Tests/TagwerkCoreTests/EventProbeCoverageTests.swift`, `EventProbeTests.swift`, `EventProbeDeadlineTests.swift`, `EventProbeAlternativesTests.swift`; Ergänzung in `AIPlanningTests.swift` | Paket-Stufe auf macOS, ohne Simulator (`FAST`) |
| App | `TagwerkTests/EventProbePipelineTests.swift`, `EventProbeModelTests.swift`, `EventProbeTextTests.swift`, `EventProbeAlternativesModelTests.swift` | App-Unit-Tests im Simulator der CI (`FAST`) |
| UI | `TagwerkUITests/EventProbeUITests.swift` (`EventProbeUITests`, `EventProbeLargeTextUITests`), `EventProbeAlternativesUITests.swift` | UI-Stufe der CI (`S3-NEU`, `S4-NEU`, `AX5`) |

**Gewichte und Budget:** Schätzwerte für `ui-test-durations.txt` beim Anlegen: `EventProbeUITests` 400, `EventProbeLargeTextUITests` 300, `EventProbeAlternativesUITests` 200. Nach dem letzten Task des Strangs aus dem Lauf nachtragen. Wächst der schwerste Shard (`scripts/ui-test-shards.py plan 4 --set pr` und `--set full`) über das Budget, werden die Budgets nach der Formel im Kopf von `.github/workflows/tests.yml` neu gerechnet.

## Stränge

Jeder Strang ist ein eigener Branch von `main` und ein eigener Pull Request gegen `main`. Voraussetzung: Der Dokumenten-Branch `docs/event-probe-plan` (Spec, Mockups, dieser Plan) ist vorher gemergt.

| Strang | Branch | Hängt ab von | Parallel erlaubt mit |
|---|---|---|---|
| S1 Kern | `feat/event-probe-core` | – | jedem Strang, der `AIPlanning.swift` nicht ändert |
| S2 Modell | `feat/event-probe-model` | S1 gemergt | nicht mit einem Strang, der `PlanningModel.swift:458–504` oder `AIPlanner.swift:755–766` ändert |
| S3 Oberfläche | `feat/event-probe-ui` | S2 gemergt | S4 |
| S4 Alternativen | `feat/event-probe-alternatives` | S2 gemergt; Task 4.5 zusätzlich S3 gemergt | S3 (Task 4.1 bis 4.4) |

Gemeinsam berührte Dateien von S3 und S4: `Localizable.xcstrings`, `scripts/translations/en.json` (Merge-Treiber), `EventProbeModel.swift` (S3 ändert sie nur, wenn ein Zustand fehlt; S4 füllt die Alternativen), `EventProbeText.swift` (S4 ergänzt am Ende der Datei), `EventProbeSheet.swift` (S4 fügt in Task 4.5 genau einen Abschnitt ein), `UITestMode.swift`, `Common/AccessibilityID.swift`, `ui-test-durations.txt`. Wer als Zweiter merged, holt `main` vorher in seinen Branch.

Vor dem Pull Request jedes Strangs: `TODO.md` gegen die Änderungen prüfen, `t3gh ctx` und bei verknüpftem Projekt `t3gh sync --json`; nur mit aktuellem `TODO.md` synchronisieren.

---

### S1 Kern (`feat/event-probe-core`)

**Dateien.** Neu: `Packages/TagwerkCore/Sources/TagwerkCore/EventProbe.swift`; `Packages/TagwerkCore/Tests/TagwerkCoreTests/EventProbeCoverageTests.swift`, `EventProbeTests.swift`, `EventProbeDeadlineTests.swift`, `EventProbeFixtures.swift` (Helfer, die `ProbeDay` mit zueinander passendem `CapacityInput` und `PlanInputDay` bauen; Muster `CapacityRulesTests.swift`, `AIPlanningTests.swift`). Geändert: `AIPlanning.swift` (`:909–918`), `AIPlanningTests.swift`. Nichts in der App.

**Abnahmekriterien:** AK5, AK8, AK9, AK10, AK11, AK12, AK22, AK23, AK24 (Teil Folgen).

**Fixture `tp1`** (Zahlen des Mockups TP1, für diese Runde nachgerechnet): heute Sa., 12.12.2026, 9:00, Zeitzone Europe/Berlin; Sa. und So. frei; Mo. und Di. Arbeitszeit 9:00–18:00 mit einem Termin 9:00–18:00; Mi. Termin 9:00–16:30; Do., 17.12.: Arbeitszeit 9:00–18:00, Pause 12:00–13:00, Puffer 10 Minuten, „Jour fixe“ 9:00–9:45, Zeitblöcke „Kapitel 3 überarbeiten“ 14:00–16:00 und „Mail an Prüfungsamt“ 16:30–17:00, vier Aufgaben ohne Uhrzeit (75, 60, 60, 45 Minuten; die letzte „Bewerbungsfoto aussuchen“); Fr., 18.12.: Arbeitszeit 9:00–18:00, Pause 12:00–13:00, sonst leer; Mo., 21.12. bis Mi., 30.12.: Arbeitszeit 9:00–18:00, Pause 12:00–13:00, sonst leer (Wochenenden frei). Frist „Abgabe Seminararbeit“ Fr. 12:00 (markierter Termin), Bedarf 7 h 30 bis zu ihr, „Kapitel 3 überarbeiten“ gehört zu ihr. Entwurf „Zahnarzt“ Do. 13:30–14:30, Fahrzeit 13:10–13:30 und 14:30–14:50.

#### Task 1.1: `isLate` mit drei Werten (E3)

- [ ] Test in `AIPlanningTests.swift` schreiben (`@testable import`), rot sehen.
- [ ] Interne Funktion `isLate(day:endMinutes:limit:today:earliestWorkDay:nowMinutes:)` anlegen; die private Fassung mit `PlanInput` ruft sie auf. Kein anderer Aufrufer ändert sich.
- [ ] `FAST`; die vorhandenen Tests von `validate` bleiben grün. Commit `refactor: expose the late rule of the planner with plain values`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `isLate_dayAfterTheLimit` | Grenze Fr., Tag Sa. | `true` |
| `isLate_sameDay_endAfterTheTime` | Grenze Fr. 12:00, Ende 12:15 und 12:00 | `true`; `false` |
| `isLate_limitWithoutTime_includesItsDay` | Grenze Fr. ohne Uhrzeit, Ende 17:00 | `false` |
| `isLate_limitAlreadyPassed_isNotEnforced` | Grenze gestern; Grenze heute 9:00 bei `nowMinutes` 600 | `false`; `false` |
| `isLate_limitBeforeTheEarliestWorkDay` | heute Fr., `earliestWorkDay` Mo., Grenze Sa. | `false` |
| `isLate_noLimit` | `limit == nil` | `false` |

#### Task 1.2: Typen und `probeCoverage` (Zeitraum, Fall A bis C)

- [ ] Tests in `EventProbeCoverageTests.swift`, rot sehen.
- [ ] Alle Typen aus Spec 7.2 und Abschnitt „Kern“ anlegen (`public`, `Sendable`, `Hashable`); `probeCoverage` umsetzen. `t` = heute.
- [ ] `FAST`; Commit `feat: add the event probe types and the days a probe covers`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `near_draftToday` | Entwurf heute | Fall `near`, `t … t+13` (14 Tage), nichts ungeprüft, `checksRemainingTime` |
| `near_upperEdge` | Entwurf `t+7` | `near`, `t … t+20` (21 Tage) |
| `capped_lowerEdge` | Entwurf `t+8` | `capped`, `t … t+20`, `deadlinesUncheckedAfter == t+20`, `checksRemainingTime` |
| `capped_upperEdge` | Entwurf `t+20` | `capped`, `t … t+20` |
| `far_lowerEdge` | Entwurf `t+21` | `far`, `t+21 … t+34`, `deadlinesUncheckedBefore == t+21`, `checksRemainingTime == false` |
| `far_overMidnight` | Entwurf `t+30` 23:00 bis `t+31` 1:00 | `far`, `t+30 … t+44` |
| `overMidnight_usesTheLastDay` | Entwurf `t+7` 23:00 bis `t+8` 1:00 | `capped` (letzter Tag `t+8`) |
| `range_neverLongerThan21Days_whenItStartsToday` | Entwurf `t+0 … t+20` | Länge ≤ 21 |
| `range_crossesTheYearAndDST` | heute 20.12.2026; heute 20.03.2027 | Tage lückenlos, richtige Anzahl |

#### Task 1.3: `probeImpact`: Kapazität, Überschneidungen, verdrängte Blöcke

- [ ] `EventProbeFixtures.swift` und Tests in `EventProbeTests.swift`, rot sehen.
- [ ] `probeImpact` für `days` umsetzen: `before`/`after` aus `capacity(_:)`, `overlappedEvents`, `displacedBlocks` mit Ausweichplatz, `notes`.
- [ ] `FAST`; Commit `feat: compare the day plans without and with a draft event`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `capacity_isTheResultOfCapacity` (AK5) | zwölf Fälle: freier Tag, außerhalb der Arbeitszeit, teilweise außerhalb, in der Pause, auf einem Block, auf einem Termin, über Mitternacht, mit Fahrzeit, heute mit `nowMinutes`, ganztägig, als Zeitblock erkannt, leerer Tag | je Tag `before == capacity(before.capacityInput)` und `after == capacity(after.capacityInput)` |
| `tp1_freeTimeBeforeAndAfter` | Fixture `tp1` | Do.: frei 275 von 425, mit Entwurf 225 von 325 |
| `tp1_displacedBlock` | Fixture `tp1` | „Kapitel 3 überarbeiten“, 50 Minuten, Ausweichplatz Do. 9:55–11:55; „Mail an Prüfungsamt“ nicht verdrängt |
| `displaced_matchesTheValidatorRule` (AK9) | acht Lagen eines Blocks zum Entwurf (davor, im Puffer, berührt die Fahrzeit, darin, danach, genau angrenzend) | „in `displacedBlocks`“ ⇔ `validate(_:input:)` lehnt einen `PlanBlock` mit denselben Zeiten mit `.overlapsEvent` ab |
| `replacement_onALaterDay` | Tag nachher ohne Strecke für den Block, Folgetag frei | Ausweichplatz am Folgetag |
| `replacement_missingBeforeTheLimit` | Block mit Grenze heute 16:00, einzige Strecke ab 16:30 | `replacement == nil` |
| `replacement_notInThePast` | heute, `nowMinutes` 14:00, Strecke 9:00–11:00 und 15:00–17:00 | Platz ab 15:00 |
| `overlappedEvents_ignoreTheBuffer` | Termin endet 13:25, Entwurf 13:30 | keine Überschneidung (nur der Puffer berührt) |
| `allDayDraft_changesNothing` (AK22) | ganztägiger Entwurf | `before == after` je Tag, Vermerk `.allDay`, keine Folgen |
| `overMidnight_twoDays` (AK23) | 23:00–1:00 | zwei Tage; Minuten des Entwurfs zusammen 120 |
| `notes_dayOff_outside_insideLunch_inThePast` | je ein Fall | passender Vermerk; am freien Tag trotzdem Überschneidungen |
| `becameBlock_countsAsLoad` | `draft.linkedTaskKey != nil` | Vermerk `.becameBlock`; keine verdrängten Blöcke durch sich selbst |
| `mismatchedDayLists_giveAnEmptyImpact` | `before` und `after` mit verschiedenen Tagen | leeres Ergebnis, kein Absturz |

#### Task 1.4: Aufgaben ohne Block und Fristen (G1 bis G3)

- [ ] Tests in `EventProbeTests.swift` (Aufgaben) und `EventProbeDeadlineTests.swift` (Fristen), rot sehen.
- [ ] `newlyUnfitting`, `deadlineRisks`, `alreadyAtRisk` umsetzen (Spec Abschnitt 6, Festlegungen im Abschnitt „Kern“).
- [ ] `FAST`; Commit `feat: report unfitting tasks and endangered deadlines of a draft event`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `tp1_unfittingTask` | Fixture `tp1` | Überhang 15 Minuten; `newlyUnfitting` = „Bewerbungsfoto aussuchen“ (45 Minuten) |
| `unfitting_sumCoversTheOverflow` (AK8) | zehn Tageslisten mit wachsendem Entwurf | Summe ≥ Zuwachs des Überhangs; leer, wenn `after.untimedOverflowMinutes == 0` |
| `unfitting_onlyTasksThatFitBefore` | Aufgabe, die schon vorher nicht passte | nicht in `newlyUnfitting` |
| `tp1_deadlineAtRisk` (AK10) | Fixture `tp1` | „Abgabe Seminararbeit“: Grund `.notEnoughTime(45)`, Bedarf 500, frei vorher 495, nachher 455 |
| `draftAfterTheDeadline_endangersNothing` (AK11) | Entwurf Fr. 13:30 | keine Frist |
| `alreadyAtRisk_isNotAConsequence` (AK12) | Bedarf 600 bei 495 frei, Entwurf wie `tp1` | Frist in `alreadyAtRisk`, nicht in `deadlineRisks` |
| `g1_draftCoversTheDeadlineTime` | Frist Do. 14:00 mit Uhrzeit, Entwurf 13:30–14:30 | Grund `.collides` |
| `g1_bufferOrTravelCoversTheDeadline` | Frist 14:35 (im Puffer), 14:45 (im Rückweg) | je `.collides` |
| `g1_deadlineWithoutTime_neverCollides` | Frist Do. ohne Uhrzeit | kein `.collides` |
| `g2_blockWithoutSlot` | verdrängter Block einer Frist ohne Platz davor | Grund `.blockWithoutSlot(taskKey:)` |
| `g3_deadlineWithoutTime_includesItsDay` | Frist Fr. ohne Uhrzeit | freie Zeit schließt den ganzen Freitag ein |
| `g3_earlierLimitsCountTowardsLaterOnes` | zwei Fristen (Mi., Fr.), Bedarf 120 und 300 | Bedarf(Fr.) = 420 |
| `g3_demandWithoutADeadline_countsButIsNotReported` | `deadlineID == nil` | zählt im Bedarf späterer Fristen, erzeugt keine eigene Meldung |
| `capped_deadlineBeyondTheRange_isNotReported` | Fall B, Frist `t+25` | nicht in `deadlineRisks`, nicht in `alreadyAtRisk` |
| `far_noRemainingTimeReason` | Fall C, Entwurf nimmt alle freie Zeit vor einer Frist | kein `.notEnoughTime`; `.collides` und `.blockWithoutSlot` weiterhin |
| `far_deadlineBeforeTheDraft_isNotReported` | Fall C, Frist vor `e₁` | nie gemeldet |

#### Task 1.5: Rangzahl, Sommerzeit, Abschluss

- [ ] Tests, rot sehen; `ProbeScore`, `hasConsequences`, `score` umsetzen.
- [ ] `FAST`; im Lauf prüfen, dass `TagwerkCore` in der Paket-Stufe auf macOS lief. Commit `feat: rank the consequences of a draft event`. Pull Request.

| Test | Eingabe | Erwartung |
|---|---|---|
| `score_isLexicographic` | (1,0,0,0,0) gegen (0,500,9,500,500); (0,50,0,0,0) gegen (0,49,3,0,0) | zweites je kleiner |
| `tp1_score` | Fixture `tp1` | (1, 50, 0, 15, 50) |
| `noConsequences_whenOnlyFreeTimeIsLost` | Entwurf in freier Strecke, 30 Minuten | (0,0,0,0,30), `hasConsequences == false` |
| `dst_springForward` (AK24) | 28.03.2027, Entwurf 10:00–11:00 auf einem Block | AK5 und AK9 gelten; überschnittene Minuten wie an einem normalen Tag |
| `dst_fallBack` (AK24) | 31.10.2027, Entwurf 1:30–3:30 | Minuten des Entwurfs = verstrichene Minuten; AK5 gilt |
| `impact_isDeterministic` | dieselbe Eingabe zweimal, Tage in anderer Reihenfolge der Listen | gleiches Ergebnis |

**Abnahme S1:** `FAST` grün; `EventProbe.swift` ruft `capacity(_:)`, `freeGaps`, `nextFreeSlot` und `isLate` und enthält keine eigene Minutenrechnung für Arbeitszeit, Pause oder Puffer; `Capacity.swift`, `ImportantDeadline.swift`, `LinkResolver.swift`, `TimeGrid.swift` unverändert; die Zahlen von `tp1` stimmen mit Mockup TP1 überein (weicht eine ab, wird das Mockup berichtigt und die Abweichung im Pull Request genannt).

---

### S2 Modell (`feat/event-probe-model`)

**Dateien.** Neu: `Tagwerk/Planning/PlanningModel+Probe.swift`, `Tagwerk/Planning/EventProbeModel.swift`; `TagwerkTests/EventProbePipelineTests.swift`, `EventProbeModelTests.swift`. Geändert: `Tagwerk/Planning/PlanningModel.swift` (`:458–504`, neue Funktion `deadlineAnchors(for:taskID:)`), `Tagwerk/AI/AIPlanner.swift` (`:755–766`), `TagwerkTests/Fakes/FakeCalendarStore.swift`. Nichts Sichtbares.

**Abnahmekriterien:** AK1, AK2, AK3, AK6, AK7, AK18, AK19, AK20, AK21, AK25, AK26, AK30 (Messung).

#### Task 2.1: Schreibprotokoll im Fake, Parameter der Pipeline (E1)

- [ ] `FakeCalendarStore`: `private(set) var writes: [Write]` (`enum Write { case createEvent, createBlock, updateEvent, deleteEvent, replaceAlarms }`), dazu `var createEventError: Error?`; eigene Umsetzung von `replaceAlarms`, damit auch sie zählt. Bestehende Tests bleiben grün.
- [ ] Tests in `EventProbePipelineTests.swift`, rot sehen; Parameter `hypothetical` und `extraTravelOverrides` an `dayPlans` und `dayPlansAndState`.
- [ ] `FAST`; Commit `feat: let the day plan pipeline take events that exist in memory only`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `emptyParameters_changeNothing` | 14 Tage mit Terminen, Blöcken, Aufgaben | `dayPlans(in:)` gleicht `dayPlans(in:hypothetical: [], extraTravelOverrides: [])` |
| `hypotheticalEvent_appearsInItsDay` | gedachter Termin morgen 14:00 | steht in `events` dieses Tages; `capacity` sinkt wie bei einem echten Termin |
| `hypotheticalEvent_isNotStored` | danach `calendarStore.storedEvents`, `planning.days`, `fake.writes` | unverändert, leer |
| `hypotheticalEvent_withTheTitleOfATask_becomesABlock` | Titel einer lokalen Aufgabe | steht in `blocks`, `links` nennt die Aufgabe |
| `hypotheticalEvent_inADeadlineCalendar_isADeadline` | Kalender aus `deadlineCalendarIDs` | steht in `deadlines` des Tages |
| `extraTravelOverride_addsATravelBlock` | Termin mit Ort, Override `.fixed(minutes: 20)` | Fahrzeitblock von 20 Minuten in `capacityInput.travelIntervals`; `TravelOverrideStore` leer |
| `subrangePlans_equalTheSliceOfTheFullRange` (A11) | 21 Tage, Teilbereich von drei Tagen | Pläne gleich dem Ausschnitt |

#### Task 2.2: Anker (E2), `probeDays`, Abbildung, Bedarf

- [ ] Tests, rot sehen. `deadlineAnchors(for:taskID:)` in `PlanningModel`; `AIPlanner` ruft sie auf (`AIPlannerTests` bleiben grün).
- [ ] `PlanningModel+Probe.swift`: `probeEvent(for:id:)`, `probeDays(...)`, Abbildung `DayPlan → ProbeDay`, Bedarf nach A7 und A8, `ProbeTravelNote`.
- [ ] Nachlesen und im Pull Request festhalten: liefert `resolvedTimes` für einen unbekannten Weg eine vorläufige Schätzung, ohne zu fragen und ohne zu schreiben (`PlanningModel+Travel.swift:18–32`)? Wenn ja, zählt sie als „unbekannt“ und wird nicht gerechnet (TP-E7a: nur bekannte Wege); der Test `unknownRoute_countsNoTravel` hält es fest.
- [ ] Nachlesen: Für welchen Zeitraum gilt `blockedMinutesByTask` (`PlanningModel.swift:196`)? Deckt es den Probe-Zeitraum nicht, werden die Blockminuten aus `beforePlans` gezählt.
- [ ] `FAST`; Commit `feat: compute the day plans of an event probe from the planning pipeline`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `anchors_matchTheFormerPlannerFunction` | gezeigte Tage mit verknüpftem Fristtermin | gleiches Ergebnis wie vor dem Umzug (Zeitpunkt, früherer Anker gewinnt) |
| `probe_afterEqualsTheRealPlan` (AK6) | fünf Entwürfe: einfach; mit Ort zwischen zwei Terminen mit Ort; Titel einer lokalen Aufgabe; über Mitternacht; im Fristkalender. Je: Probe rechnen, dann denselben Entwurf wirklich anlegen | für jeden Tag des Zeitraums gleichen `capacity` und `capacityInput` der Probe „nachher“ denen aus `dayPlans(in:)` |
| `probe_beforeEqualsTheShownPlan` | Zeitraum = gezeigte Tage | `beforePlans` gleicht `planning.days` für diese Tage |
| `deadlines_areTheImportantDeadlines` (AK7) | Aufgaben P1, Epic, Fristkalender, markierter Termin | `context.deadlines` gleich `importantDeadlines(...)` für die Termine „nachher“ und denselben Zeitraum |
| `probeID_touchesNoStoredMark` (A1) | Fristmarke, Vorbereitungsziel, Handverknüpfung, Fahrzeit-Wahl für echte Termine | der gedachte Termin trägt keine davon; `parseOccurrenceID` liefert kein Datum |
| `mergeRule_treatsTheDraftLikeARealEvent` | Regel „künftig immer zusammenführen“, Entwurf gleicht einer Kopie | Ergebnis wie nach dem Anlegen (AK6 für diesen Fall) |
| `mapping_untimedOrderIsTheDayList` | Tag mit `assigned` und `openToday` | Reihenfolge `assigned`, dann `openToday`; Minuten wie in `planInput.countedTaskMinutes` |
| `mapping_blockLimit_isTheEarlierOfDueAndAnchor` | Block einer Aufgabe mit Fälligkeit Sa. und Anker Fr. 12:00 | Grenze Fr. 12:00 |
| `demands_onlyImportantOpenTasksWithALimit` | P1 mit Datum, P1 ohne Datum, P3 mit Datum, wiederkehrende Aufgabe, erledigte Aufgabe | nur die erste |
| `demands_deadlineIDFollowsA8` | Aufgabe mit eigener Frist; mit Anker aus Termin; unter einem Epic; Grenze außerhalb des Zeitraums | passende ID; `nil` im letzten Fall |
| `knownRoute_isRead_notAsked` (AK26, AK3) | Weg im Speicher der bekannten Wege | Fahrzeit gerechnet; `FakeTravelEstimator` ohne Aufruf |
| `unknownRoute_countsNoTravel` (AK26) | Ort gesetzt, Weg unbekannt | `travel == .unknown`, kein Fahrzeitblock |
| `manualTravel_addsTheBlock` (AK26) | Handeingabe 20 Minuten | 20 Minuten vor dem Entwurf in `after…travelIntervals` |
| `travelOff_orOnlineLocation_hasNoTravelRow` | „Fahrzeit berücksichtigen“ aus; Ort ist ein Link | `travel == .off` |

#### Task 2.3: `EventProbeModel`: Eingabe, Rechnung, Zustände

- [ ] Tests in `EventProbeModelTests.swift`, rot sehen; Modell mit `editing`, `computing`, `preview`, `unavailable`, Verzögerung und Abbruch (A2), Neuberechnung bei Kalenderänderung (A9).
- [ ] `FAST`; Commit `feat: add the model of the event probe sheet`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `noWriteBeforeConfirmation` (AK1) | öffnen, ausfüllen, fünfmal ändern, `requestAccept`, `cancelAccept` | `fake.writes` leer |
| `discard_leavesNoTrace` (AK3) | Stand S0 (`planning.days`, `suggestionBatches`, Anzahl der Datensätze je Modell, `TravelTimeCache`, `UserDefaults` der App); Probe mit Ort und Fahrzeit rechnen, Modell freigeben | Stand gleich S0; `modelContext.hasChanges == false`; kein Aufruf von `TravelTimeEstimating` |
| `unavailable_withoutFullAccess` (AK25) | Closure liefert `.denied`, `.writeOnly`, `.notDetermined`, `.restricted` | `.unavailable`; `calendarStore.events` nicht aufgerufen (Zähler im Fake), nichts geschrieben |
| `incompleteInput_staysInEditing` | leerer Titel; Ende vor Beginn; Dauer 0 | `.editing`, keine Rechnung |
| `draftEntirelyInThePast_computesNothing` | Entwurf gestern | Vorschau nur mit Vermerk, keine Folgen |
| `newerInput_cancelsTheOlderComputation` | zwei Änderungen im Abstand von 50 ms | eine Rechnung, Ergebnis der zweiten |
| `calendarChange_recomputesAndSetsTheNotice` | Vorschau; neuer Termin im Fake, `planning.reload()` | neues Ergebnis, `calendarChangedNotice == true` |
| `changingTheCalendarOfTheDraft_recomputes` (A12) | Wechsel in einen Fristkalender | Vermerk `.isDeadline` |
| `allDayToggle_usesTheAllDayReminders` (A5) | Ganztägig an | `draft.alarms` = Standard für ganztägige Termine |

#### Task 2.4: Bestätigen, Schreiben, Fehler, Rückgängig

- [ ] Tests, rot sehen; `requestAccept`, `cancelAccept`, `confirmAccept`, `undoAccept`.
- [ ] `FAST`; Commit `feat: write a probed event only after a confirmed re-check`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `confirm_writesExactlyOnce` (AK2) | Vorschau, bestätigen | `fake.writes == [.createEvent]`; der Termin gleicht dem Entwurf in Titel, Beginn, Ende, Ganztägig, Kalender, Ort |
| `confirm_afterACalendarChange_doesNotWrite` (AK18) | zwischen Vorschau und Bestätigung kommt ein Termin dazu, der `impact` ändert | kein Schreibaufruf; `.preview(neu)`, Hinweis gesetzt |
| `confirm_afterAnIrrelevantChange_writes` | neuer Termin außerhalb des Zeitraums | wird geschrieben |
| `writeFailure_keepsTheInput` (AK19) | `createEventError` gesetzt | `.failed(message:…)` mit dem Text des Fehlers; `draft` und `travel` unverändert; danach `cancel` → `.preview` |
| `doubleConfirm_writesOnce` (AK20) | zwei Aufrufe von `confirmAccept()` ohne `await` dazwischen | ein `createEvent` |
| `undo_removesExactlyTheCreatedEvent` (AK21) | übernehmen, `undoAccept` | `fake.writes == [.createEvent, .deleteEvent]`; `planning.days` gleicht dem Stand vor dem Übernehmen |
| `noWritableCalendar_blocksTheConfirmation` | `fake.calendars` leer | Bestätigung meldet „kein Kalender“, kein Schreibaufruf |
| `manualTravel_isNotStoredOnAccept` | Handeingabe 20 Minuten, übernehmen | `TravelOverrideStore` leer (die Fahrzeit des echten Termins rechnet die App danach wie bei jedem Termin) |

#### Task 2.5: Laufzeit messen (AK30), Abschluss

- [ ] Test `probe_over21Days_staysInsideTheBudget`: 21 Tage, je Tag acht Termine und zwei Blöcke, 60 offene Aufgaben, fünf Fristen; misst `recompute()` mit `ContinuousClock`, schreibt die Dauer in die Testausgabe und verlangt weniger als 1.000 ms (Schranke für die CI; die 300 ms aus AK30 gelten für das Gerät).
- [ ] Liegt der Wert in der CI über 300 ms: erst A11 für den Hauptlauf einschalten (falls noch nicht), dann `beforePlans` behalten, solange sich `planning.days` nicht ändert. Den gemessenen Wert in den Pull Request schreiben.
- [ ] `Logger`-Eintrag „probe computed“ mit Dauer und Anzahl der Tage, ohne Titel, Ort oder Zeiten.
- [ ] `FAST`, `S2-BESTAND`; Commit `test: measure the event probe over its longest period`. Pull Request.

**Abnahme S2:** `FAST` und `S2-BESTAND` grün; AK6 gilt für alle fünf Entwürfe; kein Schreibaufruf vor `confirmAccept()`; `dayPlans(in:)` mit leeren Vorgaben liefert dasselbe wie vorher; der gemessene Wert für 21 Tage steht im Pull Request; die App sieht aus wie vorher.

---

### S3 Oberfläche (`feat/event-probe-ui`)

**Dateien.** Neu: in `Tagwerk/Planning/` `EventProbeText.swift`, `EventProbeSheet.swift`, `ProbeTimeline.swift`, `ProbeResultViews.swift`, `ProbeConfirmSheet.swift`; `TagwerkTests/EventProbeTextTests.swift`; `TagwerkUITests/EventProbeUITests.swift` (`EventProbeUITests`, `EventProbeLargeTextUITests`). Geändert: `Planning/PlanView.swift`, `Planning/EventEditSheet.swift`, `App/UITestMode.swift`, `Common/AccessibilityID.swift`, `Common/TextTones.swift`, `Design/Colors.xcassets`, Kataloge, `en.json`, `ui-test-durations.txt`, `nightly-only.txt`; `EventProbeModel.swift` nur, wenn ein Zustand fehlt.

**Abnahmekriterien:** AK4, AK27, AK28 (TP1, TP2b, TP3a, TP3c, TP3d, TP3e), AK29.

#### Task 3.1: Feld „Ort“ im Termin-Formular (TP-E12a)

- [ ] UI-Test `testNewEventKeepsItsLocation` in `EventProbeUITests` schreiben, rot sehen: „＋“ → „Neuer Termin“ (in diesem Task noch der Knopf), Titel und Ort tippen, sichern, Termin öffnen: Ort steht im Feld.
- [ ] `TextField("Ort", text:)` unter dem Titel, gebunden an `draft.location` (leer = `nil`), Kennung `eventEdit.location`; für neue und vorhandene Termine.
- [ ] Prüfen: Setzt der Ort einen Fahrzeitblock, wenn „Fahrzeit berücksichtigen“ an ist (vorhandenes Verhalten, kein neuer Code)? Ergebnis im Pull Request nennen.
- [ ] `S3-NEU`, `S3-BESTAND`; Commit `feat: add the location field to the event form`.

#### Task 3.2: Farbe, Texte, Zeitleiste, Ergebnisansichten

- [ ] `ProbeDraft.colorset` (Fläche und Strich) und `TextProbe.colorset` (hell und dunkel), `.probeText` in `TextTones.swift`; `scripts/check-colors.py` grün.
- [ ] Tests `EventProbeTextTests`, rot sehen; `EventProbeText` umsetzen.
- [ ] `ProbeTimeline` und `ProbeResultViews` nach Mockup TP1; Entwurf gestrichelt, schraffiert, mit „Entwurf“ im Block; überschnittene Minuten schraffiert und beschriftet.
- [ ] `FAST`; Commit `feat: add the texts and result views of the event probe`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `summary_namesEveryConsequence` | Ergebnis `tp1` | „1 Frist gefährdet · 1 Block verdrängt · 50 min weniger frei“ |
| `summary_withoutConsequences` | (0,0,0,0,30) | „Passt ohne Folgen.“ |
| `summary_singularAndPlural` | 1 und 2 Fristen, 1 und 3 Blöcke | „Frist“/„Fristen“, „Block“/„Blöcke“ |
| `spokenSummary_isAFullSentence` | Ergebnis `tp1` | „Probe gerechnet: 1 Frist gefährdet, 1 Zeitblock verdrängt, 50 Minuten weniger frei.“ |
| `draftBlockLabel_saysDraftAndNotInTheCalendar` (AK29) | Entwurf `tp1` | beginnt mit „Entwurf, Zahnarzt, 13:30 bis 14:30, nicht im Kalender“ und nennt die Überschneidung |
| `freeTime_usesTheCapacityTexts` | Tag `tp1` | dieselben Sätze wie `CapacityText` für `before` und `after`; Zeile „davon 50 min für verdrängte Blöcke nötig“ |
| `deadlineReason_texts` | `.collides`, `.blockWithoutSlot`, `.notEnoughTime(45)` | je ein eigener Satz; der dritte „Zeit reicht nicht mehr: 45 min fehlen“ |
| `coverageNote_cappedAndFar` | Fall B (`t+20` = 1.1.2027), Fall C (`e₁` = 11.1.2027) | „Fristen nach dem 1. Jan. nicht geprüft.“; „Fristen vor dem 11. Jan. nicht geprüft. Ob die Zeit …“ |
| `coverageNote_nearHasNone` | Fall A | `nil` |
| `edgeNotes_everyCaseOfTheSpec` | je Vermerk aus `ProbeNote`, dazu Fahrzeit unbekannt | die Sätze aus Spec Abschnitt 10 |
| `replacement_text` | Platz Do. 9:55–11:55; kein Platz | „Platz für den ganzen Block: …“; „Kein Platz vor der Frist.“ |

#### Task 3.3: Blatt, Einstieg „＋“, Verwerfen

- [ ] `-TagwerkUITestProbe` in `UITestMode` (alle Namen der Tabelle „Demo-Daten und Startargumente“), Kennungen in `AccessibilityID.EventProbe`.
- [ ] UI-Tests schreiben, rot sehen: `testPlusMenuOffersNewEventAndProbe`, `testProbeFromThePlusMenuStartsEmpty`, `testDiscardClosesWithoutAskingAndLeavesNoEvent` (AK4: nach „Verwerfen“ kein Eintrag „Zahnarzt“ im Tag; erneut geöffnet ist der Titel leer), `testSwipeDownDiscards`, `testDisplacedBlockIsNamed` (Argument `displaced`: Text beginnt mit „Pretest vorbereiten“ unter „Verdrängt“), `testDeadlineAtRiskIsNamed` (Argument `deadline`), `testDiscardAndAcceptSitInDifferentBars` (AK27, erster Teil: „Verwerfen“ in der Navigationsleiste, „Übernehmen …“ in der unteren Leiste), `testFirstHeadingAfterTheInputIsTheSummary` (AK29), `testInputChangeRecomputes` (Dauer ändern: Ergebnis-Satz ändert sich).
- [ ] `EventProbeSheet` (Eingabe: Titel, Tag mit „Ganztägig“, Beginn, Dauer in 15-Minuten-Schritten, Ort, Fahrzeit), Menü am „＋“ in `PlanView`, Ansage des Ergebnisses.
- [ ] `S3-NEU`, `S3-BESTAND`; Commit `feat: open the event probe from the plan tab`.

#### Task 3.4: Bestätigung, Schreiben, Kapsel, „Folgen prüfen“

- [ ] UI-Tests, rot sehen: `testAcceptAsksBeforeWriting` (AK27, zweiter Teil: eigenes Blatt mit „Trotzdem eintragen“ und „Zurück zur Probe“; ohne Folgen „Termin eintragen“), `testBackToTheProbeWritesNothing`, `testConfirmedEventAppearsOnItsDayWithUndo` (Blatt zu, Tagesansicht zeigt den Tag des Termins, Kapsel „Termin eingetragen“), `testUndoRemovesTheEvent`, `testProbeFromTheEventFormKeepsCalendarAndLocation` (EP2: Kalender und Ort aus dem Formular stehen im Bestätigungsblatt), `testDiscardFromTheFormReturnsToTheForm` (A6), `testWriteFailureKeepsTheInput` (Argument `writeFailure`).
- [ ] `ProbeConfirmSheet` mit Kalenderauswahl (A12); Kapsel über `UndoCenter.Notice` (`symbol` „calendar.badge.plus“, `action` ruft `undoAccept`); Knopf „Folgen prüfen“ in `EventEditSheet` (übergibt den Entwurf mit `alarmsToWrite()`); Fehlermeldung „Termin nicht gesichert“.
- [ ] `S3-NEU`, `S3-BESTAND`; Commit `feat: confirm, write and undo a probed event`.

#### Task 3.5: Zustände aus TP3, Hinweise, Audits

- [ ] Uhrzeit des Arguments `free` am Demo-Stand festlegen (eine Strecke morgen, in der 30 Minuten weder Block noch Termin noch Überhang berühren) und im Test festhalten.
- [ ] UI-Tests: `testFitsWithoutConsequences` (TP3a), `testDayOffSaysItCostsNoWorkingTime` (TP3e), `testNoCalendarAccessOffersTheSettings` (TP3c; „Übernehmen …“ fehlt), `testCappedRangeNamesTheUncheckedDeadlines` (Fall B), `testFarDraftNamesTheUncheckedDeadlines` (Fall C), `testAllDayHidesDurationAndTravel`.
- [ ] Audits, je eine Methode mit frischem Start und festem Takt, hell und dunkel (AK28): `testProbePreviewAudit` (`displaced`), `testProbeDeadlineAudit` (`deadline`), `testProbeConfirmAudit` (TP2b), `testProbeFitsAudit` (TP3a), `testProbeUnavailableAudit` (TP3c), `testProbeWriteFailureAudit` (TP3d), `testProbeDayOffAudit` (TP3e), `testEventFormWithLocationAudit`.
- [ ] `S3-NEU`; bei Befunden `MESSEN`, Ursache beheben (Kontrast des Blaugrüns zuerst prüfen). Commit `feat: show the special states of the event probe`.

#### Task 3.6: Große Schrift, Messung, Abschluss

- [ ] `EventProbeLargeTextUITests` (AX5, dunkel, fester Takt; Muster `BibleReadingPlanUITests.swift:250–262`): je eine Methode für Vorschau, Fristen, Bestätigung, „Passt ohne Folgen“, „nicht verfügbar“, Schreibfehler. Eintrag in `nightly-only.txt` mit Kommentarzeile.
- [ ] `AX5`, bei Befunden `MESSEN`; Befunde beheben. Gewichte in `ui-test-durations.txt` aus dem Lauf nachtragen, Budget prüfen.
- [ ] `S3-BESTAND`; Pull Request mit Verweis auf Mockups, diesen Plan und die Geräteliste G1–G12.

**Abnahme S3:** `S3-NEU`, `S3-BESTAND`, `AX5` grün; kein neuer Eintrag in `AuditAllowlist.swift` ohne Messung; „Verwerfen“ fragt nicht nach und hinterlässt nichts; „Übernehmen …“ schreibt nie selbst; der Entwurf trägt überall „Entwurf“ und „nicht im Kalender“ als Text; `scripts/check-strings.py --require-english` und `scripts/check-colors.py` grün; ohne Alternativen (`.notSearched`) zeigt das Blatt keinen leeren Abschnitt.

---

### S4 Alternativen (`feat/event-probe-alternatives`)

**Dateien.** Neu: `Packages/TagwerkCore/Sources/TagwerkCore/EventProbeAlternatives.swift`, `Packages/TagwerkCore/Tests/TagwerkCoreTests/EventProbeAlternativesTests.swift`; `Tagwerk/Planning/ProbeAlternativesViews.swift`; `TagwerkTests/EventProbeAlternativesModelTests.swift`; `TagwerkUITests/EventProbeAlternativesUITests.swift`. Geändert: `Tagwerk/Planning/EventProbeModel.swift` (Suche, `choose`, Erweitern), `EventProbeText.swift` (Texte der Alternativen, am Ende der Datei), in Task 4.5 `EventProbeSheet.swift` (ein Abschnitt), `EventProbeUITests.swift` (zwei Methoden in `EventProbeLargeTextUITests`), `UITestMode.swift` (Argument `noAlternative`), Kataloge, `en.json`, `ui-test-durations.txt`.

**Abnahmekriterien:** AK13, AK14, AK15, AK16, AK17, AK24 (Teil Kandidaten), AK28 (TP2a, TP3b); AK1 und AK30 werden mit Alternativen erneut geprüft.

#### Task 4.1: `probeCandidates`

- [ ] Tests in `EventProbeAlternativesTests.swift`, rot sehen; `probeCandidates` nach Spec 8.2.
- [ ] `FAST`; Commit `feat: find start times worth checking for a draft event`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `tp1_candidates` | Fixture `tp1`, N = 100 | Do. 10:30 (Regel `sameDayNearest`), Fr. 13:30 und Mo. 21.12. 13:30 (`sameTimeOtherDay`), höchstens sechs |
| `sameDay_nearestStartInEachGap` | Strecken 9:55–12:00 und 15:00–18:00, Entwurf 13:30 | 10:30 und 15:30 (N = 100 mit je 20 Minuten Fahrzeit; die ganze Strecke liegt in der Lücke) |
| `startsAreOnTheQuarterHour` | Strecke ab 9:55 | Beginn 10:00 oder später im Raster, die ganze Strecke N liegt in der Lücke |
| `nothingInThePast` | heute, `nowMinutes` 14:00 | kein Kandidat vor 14:00 |
| `draftOutsideWorkHours_staysOutside` | Entwurf 19:00 | Kandidaten nur zwischen 7:00 und 21:00 außerhalb der Arbeitszeit |
| `draftOnADayOff_searchesTheDayEdge` | freier Tag | Kandidaten 7:00–21:00 um belegte Zeiten |
| `horizon_sevenThenFourteenDays` | `horizonDays` 7 und 13 | kein Kandidat nach Tag + 7 beziehungsweise Tag + 13 |
| `candidatesStayInsideTheCoverage` | Fall B, Entwurf `t+18` | kein Kandidat nach `t+20` |
| `sameTime_isTheSameWallClockTime` (AK24) | Woche über den 28.03.2027 und über den 31.10.2027 | jeder Kandidat „gleiche Uhrzeit“ hat dieselbe Wanduhrzeit; 2:30 am 28.03.2027 fällt weg |
| `allDayDraft_hasNoCandidates` | ganztägig | leer |
| `limit_isRespected` | zehn mögliche Plätze | sechs, in der Reihenfolge der Regeln |

#### Task 4.2: `probeAlternatives`

- [ ] Tests, rot sehen; Auswahl und Rangfolge nach Spec 8.3 und 8.4.
- [ ] `FAST`; Commit `feat: pick the two best alternatives for a draft event`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `tp1_alternatives` (AK15) | Fixture `tp1`, Kandidaten geprüft | Fr. 13:30 und Mo. 13:30; Do. 10:30 verworfen (Frist bliebe gefährdet, 55 Minuten fehlen) |
| `alternative_hasNoRiskAndNoDisplacedBlock` (AK13) | Kandidat mit kleinerer Rangzahl, aber einem verdrängten Block | keine Alternative |
| `alternative_mustBeStrictlyBetter` (AK13) | Kandidat mit gleicher Rangzahl | keine Alternative |
| `atMostTwo_andDistinct` (AK14) | vier gute Kandidaten, zwei davon 30 Minuten auseinander am selben Tag | zwei, an verschiedenen Tagen oder mindestens 60 Minuten auseinander |
| `order_rankThenSameDayThenDistance` | Kandidaten mit gleicher Rangzahl | gleicher Tag zuerst, dann kleinerer Abstand, dann früher |
| `originalWithoutConsequences_hasNone` (AK16) | Entwurf mit (0,0,0,0,30) | leer |
| `oneAlternative_isReturnedAlone` | ein guter Kandidat | genau einer; nie aufgefüllt |

#### Task 4.3: Suche im Modell, Wählen, Erweitern

- [ ] Tests in `EventProbeAlternativesModelTests.swift`, rot sehen.
- [ ] `EventProbeModel`: nach der Vorschau mit Folgen `.searching`, Kandidaten aus `probeCandidates`, je Kandidat `probeDays(…, reusing: beforePlans)` und `probeImpact`, `probeAlternatives`; `choose(_:)` verschiebt den Entwurf mit `EventDraft.moveStart(to:)` und rechnet neu; `extendSearch()` mit 13 Folgetagen; `canExtend` nur, wenn der Zeitraum mehr Tage hergibt. Die Folgen erscheinen, bevor die Alternativen fertig sind.
- [ ] `probe_over21Days_staysInsideTheBudget` um die Alternativen erweitern; Wert in den Pull Request.
- [ ] `FAST`; Commit `feat: search alternatives in the event probe model`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `noCandidateIsChecked_withoutConsequences` (AK16) | Entwurf ohne Folgen | `.notSearched` bleibt; die Pipeline lief nicht für Kandidaten (Zähler der Lesezugriffe im Fake) |
| `searchWritesNothing` (AK1) | Suche, Erweitern, Wählen, Bestätigungsblatt auf und zu | `fake.writes` leer |
| `choose_movesTheDraftAndKeepsTheDuration` (AK17) | Alternative wählen | Beginn und Ende neu, Dauer gleich, neues Ergebnis, kein Schreibaufruf |
| `chosenAlternative_matchesItsPreview` | Alternative wählen | `impact` der neuen Vorschau gleicht dem der gewählten Alternative |
| `alternative_afterEqualsTheRealPlan` (AK6 für Kandidaten) | Alternative wählen und übernehmen | Tagespläne wie in der Probe |
| `extend_looksThirteenDaysAhead` | in 7 Tagen nichts, am 10. Tag frei | nach `extendSearch()` eine Alternative |
| `canExtend_isFalseAtTheEndOfTheCoverage` | Fall B, Entwurf `t+18` | `canExtend == false` |
| `rejected_areKeptForTheFootnote` | Fixture wie `tp1` im Fake | Do. 10:30 in `rejected` |
| `newInput_cancelsARunningSearch` | Eingabe ändern während `.searching` | alte Suche abgebrochen, kein veraltetes Ergebnis |

#### Task 4.4: Ansichten der Alternativen

- [ ] Tests in `EventProbeTextTests` (am Ende ergänzen), rot sehen; `ProbeAlternativesViews.swift`: Abschnitt (Kurzform mit Begründungszeile, „Vergleichen“), Vergleichsblatt TP2a (zwei Spalten, in Bedienungshilfen-Größen untereinander), Zustand TP3b, Fußzeile.
- [ ] `FAST`; Commit `feat: add the views of the probe alternatives`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `alternativeReason_texts` | `sameTimeOtherDay` ohne Folgen; `sameDayNearest`; Platz nach einer Frist | „Gleiche Uhrzeit am Montag · keine Folgen“; „Nächster freier Platz am selben Tag · …“; „… · nach der Abgabe · keine Folgen“ |
| `onlyOne_saysWhyThereIsNoSecond` | eine Alternative, N = 100 | „In den nächsten 7 Tagen ist sonst keine Strecke von 1 h 40 frei, …“ |
| `rejected_footnote` | Do. 10:30, 55 Minuten fehlen | „Geprüft und verworfen: Do., 17. Dez., 10:30. Die Abgabe bliebe gefährdet (55 min fehlen).“ |
| `alternativeButton_hint` | Alternative | Hinweis „Setzt den Entwurf auf diese Zeit. Trägt nichts ein.“ |

#### Task 4.5: Einbau, UI-Tests, Audits, Abschluss (nach dem Merge von S3)

- [ ] `main` holen. Abschnitt „Alternativen“ in `EventProbeSheet` einsetzen (unter „Verdrängt“); Argument `noAlternative` in `UITestMode` (Entwurf mit Folgen, für den die Demo-Daten in 7 Tagen keinen Platz haben; am Demo-Stand festlegen).
- [ ] UI-Tests `EventProbeAlternativesUITests`: `testAlternativesAreOfferedForADisplacedBlock`, `testChoosingAnAlternativeMovesTheDraftAndWritesNothing` (danach „Verwerfen“: kein Termin im Tag), `testCompareSheetShowsBothAlternatives`, `testNoAlternativeOffersToExtendTheSearch`, `testFitsWithoutConsequencesShowsNoAlternatives`, `testAlternativesAudit` und `testCompareAudit` (TP2a), `testNoAlternativeAudit` (TP3b), je hell und dunkel.
- [ ] Zwei Methoden in `EventProbeLargeTextUITests` (Vergleich, „Keine Alternative gefunden“).
- [ ] `S4-NEU`, `S4-BESTAND`, `AX5`; bei Befunden `MESSEN`. Gewichte nachtragen. Pull Request mit Verweis auf G13–G16.

**Abnahme S4:** `S4-NEU`, `S4-BESTAND`, `AX5` grün; jede gezeigte Alternative ist ohne neue Fristgefahr und ohne verdrängten Block und strikt besser als der Entwurf; nie mehr als zwei; ohne Folgen keine; kein Schreibaufruf durch Suchen, Vergleichen oder Wählen; der Wert aus `probe_over21Days_staysInsideTheBudget` mit Alternativen steht im Pull Request.

---

## Zuordnung der Abnahmekriterien

| AK | Strang, Task | Ebene |
|---|---|---|
| AK1 | S2 2.3; mit Alternativen S4 4.3 | App |
| AK2 | S2 2.4 | App |
| AK3 | S2 2.3 (Fahrzeit: 2.2) | App |
| AK4 | S3 3.3 | UI |
| AK5 | S1 1.3 | Kern |
| AK6 | S2 2.2; für Kandidaten S4 4.3 | App |
| AK7 | S2 2.2 | App |
| AK8 | S1 1.4 | Kern |
| AK9 | S1 1.3 | Kern |
| AK10–AK12 | S1 1.4 | Kern |
| AK13–AK16 | S4 4.1, 4.2 (AK16 auch 4.3) | Kern, App |
| AK17 | S4 4.3 | App |
| AK18–AK21 | S2 2.4 | App |
| AK22, AK23 | S1 1.3 | Kern |
| AK24 | S1 1.5 (Folgen), S4 4.1 (Kandidaten) | Kern |
| AK25 | S2 2.3 | App |
| AK26 | S2 2.2 | App |
| AK27 | S3 3.3, 3.4 | UI |
| AK28 | S3 3.5, 3.6 (TP1, TP2b, TP3a, c, d, e); S4 4.5 (TP2a, TP3b) | UI |
| AK29 | S3 3.2 (Text), 3.3 (Reihenfolge) | App, UI |
| AK30 | S2 2.5 (CI-Schranke und Messwert), S4 4.3 (mit Alternativen), G12 (Gerät) | App, Gerät |

Die drei Fälle des Zeitraums (ohne eigene AK-Nummer): S1 1.2 und 1.4, S3 3.2 und 3.5, S4 4.1.

## Reihenfolge und Parallelität

1. Dokumenten-Branch `docs/event-probe-plan` mergen.
2. S1 allein (läuft ganz im Package; parallel zu Strängen anderer Runden erlaubt, solange zusammen nicht mehr als zwei Umsetzungsagenten arbeiten).
3. S2 allein, nach S1.
4. S3 und S4 parallel nach S2: S4 arbeitet Task 4.1 bis 4.4 ohne S3; Task 4.5 beginnt erst, wenn S3 gemergt ist.

Nach S1 ist die Rechnung der Folgen vollständig getestet, nach S2 rechnet die App die Probe ohne sichtbare Änderung, nach S3 ist die Terminprobe ohne Alternativen benutzbar, nach S4 vollständig. Wer als Zweiter merged, holt `main` vorher in seinen Branch und lässt `FAST` oder die `-NEU`-Auswahl noch einmal laufen.

## Aufwand (Schätzung)

Stunden reiner Umsetzungs- und Prüfarbeit je Strang, ohne Wartezeit auf die CI. Die Zahlen sind Schätzungen ohne Messgrundlage aus diesem Feature; die Stränge der Finanz- und der Freunde-Runde dienten als Vergleich.

| Strang | Schätzung | Größter Posten | Größte Unsicherheit |
|---|---|---|---|
| S1 Kern | 9 h | Fristen G1 bis G3 mit Fixture `tp1` (Task 1.4) | Fixtures, die `CapacityInput` und `PlanInputDay` deckungsgleich halten |
| S2 Modell | 11 h | `probeDays` mit AK6 für fünf Entwürfe (Task 2.2) | Abkürzung A11; Bedarf je Frist (A7, A8) |
| S3 Oberfläche | 14 h | Blatt mit Audits in Hell, Dunkel und AX5 (Task 3.3 bis 3.6) | Kontrast des Blaugrüns, Umbrüche in großer Schrift |
| S4 Alternativen | 10 h | Suche im Modell (Task 4.3) | Demo-Stand für „Keine Alternative gefunden“; Laufzeit mit sechs Kandidaten |
| Summe | 44 h | | |

## Gerätetests für den Besitzer

Am iPhone, jeweils nach der Installation des genannten Strangs. Schema und Sicherung ändern sich nicht; eine Sicherung vorab ist nicht nötig.

| Nr. | Nach | Schritte | Erwartung |
|---|---|---|---|
| G1 | S2 | App nach dem Update öffnen; Planen-Tab, Kapazitätskarte, Fristenkarte, „Mit KI planen“ wie gewohnt benutzen. | Alles wie vorher; nirgends „Terminprobe“. |
| G2 | S3 | Planen › „＋“. | Menü mit „Neuer Termin“ und „Termin probieren …“. |
| G3 | S3 | „Neuer Termin“ mit Ort anlegen, sichern, wieder öffnen. | Ort steht im Formular und im Kalender von iOS. |
| G4 | S3 | „Termin probieren …“: einen Termin auf einen vorhandenen Zeitblock legen. | Marke „ENTWURF · nicht im Kalender“; „Verdrängt“ nennt den Block, die Minuten und einen Ausweichplatz; „Freie Zeit“ zeigt vorher und mit Entwurf. |
| G5 | S3 | „Verwerfen“ tippen; Kalender von iOS und Tagesansicht ansehen; Probe erneut öffnen. | Kein Termin, nirgends; die Felder sind leer. |
| G6 | S3 | „Neuer Termin“ ausfüllen (Kalender, Ort), „Folgen prüfen“, in der Probe die Zeit ändern, „Verwerfen“. | Probe zeigt Kalender und Ort aus dem Formular; nach „Verwerfen“ steht wieder das Formular mit seinem alten Stand. Bitte notieren, ob die geänderte Zeit zurückwandern soll (O1). |
| G7 | S3 | Probe mit Folgen: „Übernehmen …“, dann „Zurück zur Probe“; erneut „Übernehmen …“, „Trotzdem eintragen“. | Erst nach „Trotzdem eintragen“ steht der Termin im Kalender; die Tagesansicht springt auf seinen Tag; Kapsel „Termin eingetragen“. |
| G8 | S3 | In der Kapsel „Rückgängig“. | Der Termin ist weg, auch im Kalender von iOS. |
| G9 | S3 | Die Zahl „frei mit Entwurf“ notieren, übernehmen, Kapazitätskarte des Tages ansehen. | Dieselbe Zahl. |
| G10 | S3 | Entwürfe: ganztägig; am Wochenende; abends; über Mitternacht; in der Mittagspause; in neun Tagen; in fünf Wochen; mit einem neuen Ort. | Je der Hinweis aus der Spec (Abschnitt 10); in neun Tagen „Fristen nach dem … nicht geprüft“, in fünf Wochen „Fristen vor dem … nicht geprüft …“; beim neuen Ort „Fahrzeit unbekannt“ mit Feld für Minuten. |
| G11 | S3 | VoiceOver durch die Probe; größte Schrift, hell und dunkel; das Blaugrün neben einem lila KI-Vorschlag ansehen. | Ergebnis wird angesagt; Entwurf wird als „Entwurf … nicht im Kalender“ gelesen; nichts abgeschnitten; Entwurf und KI-Vorschlag sind zu unterscheiden. |
| G12 | S3 | Einen Entwurf in sieben Tagen eingeben (längster Zeitraum mit voller Prüfung) und Dauer mehrfach ändern. | Das Ergebnis erscheint ohne spürbares Warten (AK30: unter 300 ms); die Eingabe hakt nicht. |
| G13 | S4 | Probe mit verdrängtem Block. | Bis zu zwei Alternativen mit Begründung; keine davon hat Folgen. |
| G14 | S4 | Eine Alternative antippen; danach „Verwerfen“. | Der Entwurf springt auf die Zeit, das Ergebnis rechnet neu; nach „Verwerfen“ kein Termin. |
| G15 | S4 | „Vergleichen“; eine volle Woche wählen, in der nichts frei ist. | Vergleich beider Alternativen; in der vollen Woche „Keine Alternative gefunden“ mit „Suche auf 14 Tage erweitern“. |
| G16 | S4 | Probe ohne Folgen. | „Passt ohne Folgen.“, kein Abschnitt „Alternativen“. |

## Risiken

| Nr. | Risiko | Einschätzung | Gegenmaßnahme |
|---|---|---|---|
| R1 | Die Probe zeigt etwas anderes als der Tagesplan nach dem Übernehmen. | Hauptrisiko; gering, solange derselbe Code läuft | AK6 für fünf Entwürfe und für Kandidaten; G9. |
| R2 | Die Obergrenze von 21 Tagen greift schon ab dem achten Tag; Fristen dahinter und (in Fall C) G3 fehlen. | tritt ein | Hinweiszeile in jedem betroffenen Ergebnis; Tests in Task 1.2, 1.4, 3.5; G10. Wie oft es stört, zeigt erst der Gebrauch. |
| R3 | Laufzeit über 21 Tage (AK30) ist nicht gemessen. | offen bis Task 2.5 | A11, Messung in der CI, G12; Alternativen erscheinen nach den Folgen. |
| R4 | Die Abkürzung A11 liefert für einen Fall andere Pläne als der volle Lauf. | gering | `subrangePlans_equalTheSliceOfTheFullRange`, AK6; sonst voller zweiter Lauf. |
| R5 | Die Probe-ID trifft eine gespeicherte Marke oder wird als Serie gelesen. | gering | A1, Test in Task 2.2. |
| R6 | G3 ist nur eine notwendige Bedingung; die Probe erklärt eine Frist für haltbar, die es nicht ist. | wahrscheinlich in vollen Wochen | Hilfetext unter jeder Fristenprüfung (TP-E4a); keine Zusage im Wortlaut. |
| R7 | Fahrzeit unbekannter Orte fehlt; die Folgen sind zu klein. | wahrscheinlich bei neuen Orten | sichtbarer Vermerk, Feld für Minuten (TP-E7a); G10. |
| R8 | Kontrast und Unterscheidbarkeit des Blaugrüns; AX5-Audits mit langen Sätzen. | mittel | eigene Töne, Audit je Bildschirm, Messung vor einem Allowlist-Eintrag; G11. |
| R9 | „＋“ wird ein Menü: ein Tipp mehr für „Neuer Termin“; bestehende Tests des Planen-Tabs. | sicher (so entschieden, TP-E1a) | `S3-BESTAND` nach Task 3.3; kein Test sucht heute „Neuer Termin“. |
| R10 | Andere Runden ändern dieselben Dateien (`PlanningModel.swift`, `PlanView.swift`, `UITestMode.swift`, `AccessibilityID.swift`, Kataloge). | wahrscheinlich; welche Runde welche Stelle berührt, ist hier nicht geprüft | vor jedem Strang `main` holen, Stellen am Namen wiederfinden; wer als Zweiter merged, holt `main`. |
| R11 | Mehr CI-Zeit: drei neue UI-Klassen, geschätzt 900 s. | sicher | AX5-Klasse nur nachts; Gewichte ab dem ersten Commit. |
| R12 | Der Demo-Stand trägt einzelne Bilder nicht (`free`, `dayOff`, `noAlternative`). | mittel | Uhrzeiten werden im Task am Demo-Stand festgelegt; notfalls ein Zusatz in `DemoData` nur unter dem Startargument. |
| R13 | Zuordnung Bedarf → Frist (A8) trifft bei Epics die falsche Frist, wenn zwei Fristen denselben Zeitpunkt haben. | selten | Test `demands_deadlineIDFollowsA8`; der Bedarf selbst bleibt richtig, nur die Zeile der Meldung kann wechseln. |

## Offene Punkte

| Nr. | Punkt | Vorgabe im Plan |
|---|---|---|
| O1 | Rückweg aus der Probe in das Formular mit Übernahme der geänderten Zeit (A6). | Wie A6 (kein Rückweg); der Besitzer entscheidet nach G6. |
| O2 | Vorläufige Fahrzeit-Schätzungen für unbekannte Wege. | In Task 2.2 nachlesen; Vorgabe: zählen als „unbekannt“. |
| O3 | Geltungsbereich von `blockedMinutesByTask`. | In Task 2.2 nachlesen; notfalls aus `beforePlans` zählen. |
| O4 | AK30 auf dem Gerät lässt sich nicht automatisch prüfen. | CI-Schranke 1.000 ms, Messwert im Pull Request, G12 nach Gefühl. Ein Messwert am Gerät bräuchte eine Debug-Anzeige; nicht vorgesehen. |
| O5 | Häufigkeit der Hinweise aus Fall B und C im Gebrauch (R2). | Beobachten; eine größere Obergrenze wäre eine neue Entscheidung. |
| O6 | Tracking. | Vorschlag unten; noch nicht angelegt. |

## GitHub-Issues

Vorschlag zum Anlegen nach Bestätigung durch den Besitzer (`t3gh todo-import --plan FILE --apply`); nichts davon ist angelegt. Aufwand in Stunden und Termine sind Schätzungen; die Termine setzen voraus, dass ein Umsetzungsagent frei ist, sobald der Vorgänger gemergt ist.

| Art | Titel | Kurzbeschreibung | Aufwand (geschätzt) | Priorität | Start / fällig (geschätzt) |
|---|---|---|---|---|---|
| Epic | Terminprobe (Was-wäre-wenn) | Ein gedachter Termin zeigt vor dem Eintragen gefährdete Fristen, Verdrängtes, freie Zeit vorher und nachher und bis zu zwei bessere Zeitpunkte; Verwerfen spurlos, Übernehmen nur nach Bestätigung, mit „Rückgängig“. Spec, Mockups und Plan vom 12.12.2026. | 44 h | P3 (Medium) | 2026-12-14 / 2027-01-08 |
| S1 | Terminprobe S1: Kern | `EventProbe.swift` in `TagwerkCore`: Zeitraum der Probe, Vergleich der Tagespläne, verdrängte Blöcke mit Ausweichplatz, Aufgaben ohne Block, Fristen nach G1 bis G3, Rangzahl; `isLate` mit einfachen Werten. | 9 h | P3 (Medium) | 2026-12-14 / 2026-12-17 |
| S2 | Terminprobe S2: Modell | Gedachte Termine in der Tagesplan-Pipeline, `probeDays`, `EventProbeModel` mit Bestätigung, erneuter Prüfung, Fehlerfall und Rückgängig; Laufzeit über 21 Tage gemessen. Nichts Sichtbares. | 11 h | P3 (Medium) | 2026-12-18 / 2026-12-23 |
| S3 | Terminprobe S3: Oberfläche | Blatt „Terminprobe“ mit Zeitleiste und Ergebnis, Bestätigung, Kapsel, Einstiege über „＋“ und „Folgen prüfen“, Feld „Ort“ im Termin-Formular, Sonderzustände, Audits. | 14 h | P3 (Medium) | 2026-12-28 / 2027-01-05 |
| S4 | Terminprobe S4: Alternativen | Kandidaten aus freien Strecken, Prüfung über die Pipeline, bis zu zwei Alternativen, Vergleich, „Keine Alternative gefunden“ mit erweiterter Suche. | 10 h | P3 (Medium) | 2026-12-28 / 2027-01-08 |

Pull Requests der Stränge mit `Refs #<Strang>`, der letzte zusätzlich `Closes #<Epic>`. Nicht als Issue vorgeschlagen, aber als spätere Runden vermerkt: „Verschieben probieren“ für vorhandene Termine (Spec 7.5), Ziehen des Entwurfs in der Tagesansicht (Alternative B), Knopf „Blöcke neu planen“ nach dem Übernehmen.
