# Terminprobe (Was-wäre-wenn): Design-Entwurf

Stand: 12. Dezember 2026. Status: entschieden (Besitzer, 12.12.2026), nichts ist gebaut, nichts im Simulator oder am Gerät geprüft.
Code-Stand der Befunde: `79eaaee1` (`main` nach PR #443). Alle Pfade (relativ zu `app/`) und Zeilenangaben wurden für diese Spec am 12.12.2026 erneut im Quelltext nachgelesen.
Mockups: `docs/superpowers/mockups/2026-12-12-terminprobe/` (`index.html` als Übersicht, `mockup-TP1.html`, `mockup-TP2.html`, `mockup-TP3.html`). Kürzel: TP1–TP3 für die Bilder, TP-E1 … TP-E12 für die Entscheidungen.
Umsetzungsplan: `docs/superpowers/plans/2026-12-12-event-probe.md`.
Name der Funktion in der App: „Terminprobe“; Bezeichner im Code: `EventProbe`.

Kennzeichnung im Text: **Befund** = im Quelltext nachgelesen. **Setzung** = Festlegung dieser Spec (vom Besitzer bestätigt, wo vermerkt). **Annahme** = nicht geprüft. Vermerke wie „(TP-E2a)“ nennen die Entscheidung, auf der eine Stelle beruht.

## Entscheidungen des Besitzers (12.12.2026)

Verbindlich; nicht neu verhandeln.

| Kürzel | Entscheidung |
|---|---|
| A2 | Der Entwurf läuft als gedachter Termin durch die vorhandene `dayPlan`-Pipeline; der Vergleich vorher/nachher steckt in einer reinen Kernfunktion (Abschnitt 4). |
| TP-E1a | Einstiege im MVP: „＋“-Menü im Planen-Tab und Knopf „Folgen prüfen“ im Formular „Neuer Termin“. |
| TP-E2a | „Frei nachher“ ist die Zahl aus `capacity(_:)`; darunter steht „davon X für verdrängte Blöcke nötig“. |
| TP-E3a | Aufgaben ohne Block: Summe aus `capacity(_:)` plus die Aufgaben vom Ende der Tagesliste, die nicht mehr passen. |
| TP-E4a | „Frist gefährdet“ nach G3 ist nur die sichere Aussage (Bedarf > freie Zeit), mit Hilfetext. Keine 4-Stunden-Regel, keine Warnstufe „knapp“. |
| TP-E5a | Passt der Entwurf ohne Folgen, gibt es keine Alternativen. |
| TP-E6a | Weniger als zwei Alternativen: zeigen, was es gibt; Suche über 7 Tage, auf Wunsch 14. Nie mit einem Platz auffüllen, der eigene Folgen hat. |
| TP-E7a | Fahrzeit des Entwurfs nur aus bekannten Wegen (gelesen) und aus einer Handeingabe; keine neue Abfrage bei Apple Maps. |
| TP-E8a | Nach dem Übernehmen wird kein Block automatisch umgeplant; die Probe nennt Ausweichplätze. |
| TP-E9a | Der Entwurf ist blaugrün, gestrichelt und schraffiert und trägt die Marke „Entwurf“. |
| TP-E10a | Nach dem Übernehmen gibt es „Rückgängig“ als Kapsel. |
| TP-E11a | Der Entwurf wird nicht gemerkt, wenn das Blatt zugeht. |
| TP-E12a | Das Formular „Neuer Termin“ bekommt in derselben Runde das Feld „Ort“. |
| Zeitraum | Von heute bis 13 Tage nach dem Tag des Entwurfs, **höchstens 21 Tage**. Liegt der Entwurf weiter weg, gilt die Hinweisregel aus Abschnitt 6 entsprechend. AK30 bleibt bei 21 Tagen unter 300 ms. (Abweichung vom ersten Entwurf, der 42 Tage vorsah.) |
| Rangzahl | Wie in Abschnitt 6 festgelegt. |
| Stränge | S1 Kern, S2 Modell, S3 Oberfläche, S4 Alternativen; S3 und S4 parallel nach S2 (Abschnitt 13). |

Präzisierungen, die bei der Überarbeitung zur Spec nötig wurden (Setzungen der Spec, keine neuen Entscheidungen; sie füllen Lücken des ersten Entwurfs):

1. **Zeitraum in drei Fällen.** Die Obergrenze von 21 Tagen greift schon bei einem Entwurf, der mehr als 7 Tage entfernt liegt. Abschnitt 6 legt deshalb fest, was die Probe in jedem der drei Fälle (bis 7 Tage, 8 bis 20 Tage, weiter als 20 Tage entfernt) prüft und was sie als nicht geprüft ausweist. Im dritten Fall ist der Grund G3 („Zeit reicht nicht“) nicht auswertbar; die Spec sagt das, statt eine Zahl zu zeigen, die nicht stimmt.
2. **`isLate` braucht mehr als die Sichtbarkeit.** Die Funktion nimmt ein ganzes `PlanInput` (Befund, Abschnitt 3.2 E3). Der Kern bekommt eine Fassung mit den drei Werten, die die Regel wirklich liest; die vorhandene Funktion ruft sie auf. Die Änderung gehört damit in S1, nicht in S2.
3. **Alternativen liegen im Zeitraum der Probe.** Die erweiterte Suche („14 Tage“) meint den Tag des Entwurfs und die 13 folgenden und endet am Ende des Zeitraums (Abschnitt 8.2).

---

## 1. Ziel

Die Person gibt einen hypothetischen Termin ein (Titel, Tag, Beginn, Dauer, wahlweise Ort und Fahrzeit). Der Termin bleibt ein Entwurf und steht nicht im Kalender. Tagwerk zeigt, was er kosten würde:

1. gefährdete Fristen,
2. verdrängte Aufgaben (Zeitblöcke, die kollidieren, und Aufgaben ohne Block, die nicht mehr in die freie Zeit passen),
3. die freie Zeit vorher und nachher,
4. bis zu zwei alternative Zeitpunkte mit geringeren Folgen.

Vorschau, Verwerfen und bestätigtes Übernehmen sind getrennt. Erst das bestätigte Übernehmen legt den Termin über den vorhandenen Schreibweg an.

## 2. Ziele, Nicht-Ziele, Anti-Ziele

**Ziele (MVP)**

- Eine Probe für **einen neuen Termin** mit den Feldern Titel, Tag, Beginn, Dauer, Ganztägig, Ort, Fahrzeit, Kalender.
- Ergebnis in vier Teilen (Fristen, Verdrängtes, freie Zeit, Alternativen), gerechnet mit dem vorhandenen Planungsmodell.
- Drei getrennte Ausgänge: Verwerfen (spurlos), Alternative wählen (bleibt Probe), Übernehmen mit Bestätigung.
- Zwei Einstiege: „＋“ im Planen-Tab und ein Knopf im Termin-Formular (TP-E1a).
- „Rückgängig“ nach dem Übernehmen (TP-E10a).
- Feld „Ort“ im Formular „Neuer Termin“ (TP-E12a).

**Nicht-Ziele (ausdrücklich nicht in dieser Runde)**

- Probe für das **Verschieben oder Löschen vorhandener Termine** (der Kern ließe es zu, siehe 7.5; eigene Runde).
- Probe für Serientermine (Wiederholung): Ein Entwurf ist immer ein Einzeltermin.
- Mehrere Entwürfe gleichzeitig oder gespeicherte Szenarien (TP-E11a).
- Automatisches Umplanen der verdrängten Blöcke. Die Probe ändert keinen Block und keine Zuordnung; sie nennt nur einen Ausweichplatz (TP-E8a). Ein Knopf „Blöcke neu planen“ nach dem Übernehmen ist ein möglicher Folgeschritt, nicht Teil dieser Runde.
- Ziehen des Entwurfs in der echten Tagesansicht (Alternative B, mögliche Stufe 2).
- Probe über den Assistenten oder Siri, Widget, Apple Watch.
- Neue Abfragen bei Apple Maps für den Entwurf (TP-E7a).
- Die 4-Stunden-Regel je Aufgabe und Tag und eine Warnstufe „knapp“ in der Fristenprüfung (TP-E4a).
- Wochen- und Monatsansicht der Folgen.

**Anti-Ziele**

- Keine zweite Kapazitäts- oder Fristenrechnung neben `capacity(_:)`, `freeGaps`, `importantDeadlines`.
- Kein EventKit-Schreibzugriff, kein SwiftData-Schreibzugriff und kein Netzwerkzugriff vor der Bestätigung.
- Keine KI in der Probe: Das Ergebnis muss ohne Netz, sofort und wiederholbar gleich sein.

---

## 3. Befund: Was die App heute hat

### 3.1 Wiederverwendbar ohne Änderung

| Baustein | Stelle | Was er liefert | Rolle in der Probe |
|---|---|---|---|
| `CapacityInput`, `DayCapacity`, `CapacityBreakdown` | `Packages/TagwerkCore/Sources/TagwerkCore/Capacity.swift:4–93` | Eingabe und Ergebnis der Tageskapazität; `freeMinutes`, `remainingMinutes`, `untimedOverflowMinutes` (Z. 74, 85, 89–92) | Teil 3 (frei vorher/nachher) und Teil 2b (Aufgaben ohne Block) |
| `capacity(_:)` | `Capacity.swift:110–145` | Jede Minute der Arbeitszeit zählt einmal: Pause, Fahrzeit, Termine mit Puffer, Zeitblöcke, frei | einzige Kapazitätsrechnung, vorher und nachher |
| `bufferedEventIntervals` | `Capacity.swift:97–104` | Termin-Intervalle mit Puffer; kein Puffer, wenn der Termin ganz in Pause oder Fahrzeit liegt | Kollisionsbereich des Entwurfs |
| `freedMinutes(_:removing:travelIntervals:)` | `Capacity.swift:152–160` | **Vorbild:** rechnet schon heute mit einem veränderten `CapacityInput` statt mit dem echten Kalender („Auf Frei setzen“) | Muster „kopieren, ändern, `capacity` zweimal“ |
| `busyIntervals(events:on:calendar:excluding:)` | `Capacity.swift:163–176` | belegte Minuten je Tag, auf den Tag beschnitten; ganztägige und freie Termine zählen nicht | Mitternacht und Ganztägig sind hier schon gelöst |
| `PlanInputDay` | `AIPlanning.swift:36–147` | der Tag, wie ihn die Prüfungen sehen; trennt Wanduhr- (`hours`, `lunch`) und verstrichene Minuten (alles andere), Z. 32–35 und 69–79 | Eingabe für `freeGaps`; Sommerzeit ist hier schon gelöst |
| `freeGaps(_:fromMinutes:)`, `largestFreeSlot`, `nextFreeSlot` | `AIPlanning.swift:1107–1143` | freie Strecken der Arbeitszeit um Termine (mit Puffer), Fahrzeit, Pause und Blöcke (mit Puffer) | Kandidaten für Alternativen, Ausweichplatz für verdrängte Blöcke, freie Zeit bis zu einer Frist |
| `freeGaps(hours:busy:lunch:buffer:from:minimum:)` | `TimeGrid.swift:17–34` | dieselbe Rechnung mit frei wählbarem Fenster und Mindestlänge | Alternativen außerhalb der Arbeitszeit |
| `snapped(minutes:step:)` | `TimeGrid.swift:4–6` | 15-Minuten-Raster | Startzeiten der Alternativen |
| `makePlanInput(...)` | `AIPlanning.swift:273 ff.` | je Aufgabe `important`, `remainingMinutes`, `anchor`, `latestStart` (Z. 283–326) | offener Aufwand je Frist |
| `importantDeadlines(...)`, `ImportantDeadline`, `preparationKey` | `ImportantDeadline.swift:68–114, 27–63` | P1-Aufgaben, Epics, Fristkalender, markierte Termine | Menge der Fristen, die die Probe prüft |
| `resolveLinks(events:tasks:manual:)` | `LinkResolver.swift:25–50` | welcher Termin ein Zeitblock welcher Aufgabe ist (URL, Handverknüpfung, `#Nummer`, gleicher Titel) | entscheidet, ob der Entwurf als Termin oder als Zeitblock zählt |
| `TravelRules.legs/segments`, `PlanningModel.travelSegments(for:events:overrides:includeTravel:)` | `TravelRules.swift`, `Tagwerk/Planning/PlanningModel+Travel.swift:18–32` | Fahrzeitblöcke eines Tages aus Terminen mit Ort; nimmt Overrides als Parameter | Fahrzeit des Entwurfs **und** geänderte Wege der Nachbartermine |
| `PlanningModel.dayPlan(...)` | `Tagwerk/Planning/PlanningModel.swift:2081–2166` | baut aus Terminen, Verknüpfungen, Aufgaben, Arbeitszeit, Pause und Fahrzeit `DayPlan` mit `capacity`, `capacityInput`, `planInput` | **die** Pipeline; die Probe ruft sie zweimal auf |
| `DayPlan` | `PlanningModel.swift:56–86` | `Equatable`; Kommentar Z. 60: `capacityInput` steht dort ausdrücklich „to answer ‚what if‘ questions“ | Vergleichsobjekt vorher/nachher |
| `EventDraft` | `Packages/RemindersKit/Sources/RemindersKit/CalendarStore.swift:28–69` | Titel, Beginn, Ende, Ganztägig, Kalender, Notiz, Ort, URL, Hinweise; `moveStart(to:)` hält die Dauer | **der Entwurf selbst** (kein neuer Entwurfstyp) |
| `createEventReportingErrors(_:)` | `PlanningModel.swift:2012–2016` | schreibt über `calendarStore.createEvent`, lädt neu, wirft Fehler | der Schreibweg beim Übernehmen; derselbe wie „Neuer Termin“ (`EventEditSheet.swift:160`) und Assistent (`AI/AppTools.swift:251`) |
| `deleteEventReportingErrors(_:span:)` | `PlanningModel.swift:2024–2027` | löscht einen Termin mit Versionsprüfung und lädt neu | „Rückgängig“ nach dem Übernehmen (TP-E10a) |
| `fitText` / `overlap` | `PlanningModel.swift:1939–1963` | „passt in die freie Zeit“ / „überschneidet …“ im Termin-Formular (`EventEditSheet.swift:54–58`) | heutige Mini-Probe; die Terminprobe ersetzt sie nicht, sondern hängt daneben |
| Muster Annehmen/Verwerfen | `AI/AIPlanner.swift:253–273` (erst `planning.reload()`, dann anwenden; Doppeltipp-Sperre Z. 255), `338–383`; `Planning/SuggestionViews.swift:98–138, 388, 405–409`; `Planning/AIPlanBar.swift:111`; `Planning/PlanView.swift:37–47` (`UndoCenter.Notice`) | erneute Prüfung vor dem Schreiben, „Rückgängig“ als Kapsel, gestrichelte Darstellung | Vorlage für Bestätigen, Rückgängig und Optik |
| `FakeCalendarStore` | `TagwerkTests/Fakes/FakeCalendarStore.swift:7` | Kalender-Fake der App-Tests; zählt heute nur `updateSpans` (Z. 16) | bekommt ein Schreibprotokoll und wird so das Zählwerk für „kein Schreibzugriff vor der Bestätigung“ |
| `FakeTravelEstimator` | `TagwerkTests/Fakes/FakeTravelEstimator.swift:7` | Fake für `TravelTimeEstimating` (`Planning/TravelTimeService.swift:8`) | Nachweis „keine Abfrage bei Apple Maps“ |

### 3.2 Erweiterung nötig

| Nr. | Stelle | Heute | Nötig |
|---|---|---|---|
| E1 | `PlanningModel.dayPlans(in:withDeadlines:)` und `dayPlansAndState(in:withDeadlines:)`, `PlanningModel.swift:458–504` | `dayPlansAndState` ist `private`, liest die Termine aus `calendarStore.events(...)` (Z. 472) und die Fahrzeit-Overrides aus dem Speicher (Z. 488) | zwei zusätzliche Parameter mit Vorgabe leer an beiden Funktionen: `hypothetical: [CalendarEvent]` (wird an `raw` angehängt, **vor** `markedIDs` und `markedEvents`, Z. 473–474) und `extraTravelOverrides: [TravelOverride]` (nur im Speicher, an die gelesenen Overrides angehängt). Kein anderer Aufrufer ändert sich. |
| E2 | `AIPlanner.deadlineAnchors()`, `AI/AIPlanner.swift:755–766` | privat, liest nur `planning.days` (die gezeigten Tage) und `planning.linkedTask(eventID:)` (die gezeigten Verknüpfungen, `PlanningModel.swift:877`) | als Funktion über eine übergebene Fristenliste und eine übergebene Zuordnung Termin → Aufgabe nach `PlanningModel` ziehen, damit die Probe Anker für ihren eigenen Zeitraum bekommt (`DayPlan.links`, `PlanningModel.swift:72–73`); `AIPlanner` ruft sie weiter auf |
| E3 | `isLate(day:endMinutes:limit:input:)`, `AIPlanning.swift:909–918` | `private`; nimmt ein ganzes `PlanInput`, liest daraus aber nur `today`, `earliestWorkDay` und `nowMinutes` | neue interne Fassung `isLate(day:endMinutes:limit:today:earliestWorkDay:nowMinutes:)` mit genau diesen drei Werten; die vorhandene Funktion ruft sie auf. So nutzt die neue Kerndatei dieselbe Regel für „Ausweichplatz liegt vor der Frist“, ohne ein `PlanInput` zu bauen. |
| E4 | Aufgaben ohne Block je Tag | `DayPlan.assigned`, `openToday` (Reihenfolge) und `planInput.countedTaskMinutes` (Minuten, `PlanningModel.swift:2117–2129`) liegen getrennt vor | kleine Abbildung `DayPlan → ProbeDay` in der App (7.2), keine neue Rechnung |
| E5 | `EventEditSheet` | **kein Feld „Ort“** (`EventEditSheet.swift:49–82`), obwohl `EventDraft.location` existiert | Die Probe braucht „Ort“, und „Neuer Termin“ bekommt das Feld in derselben Runde (TP-E12a). |
| E6 | Darstellung des Entwurfs | AI-Vorschläge sind lila gestrichelt (`SuggestionViews.swift:123–127`, `TimelineCanvas.swift:211–221`) | eigene, blaugrüne Darstellung (TP-E9a), damit „KI-Vorschlag“ und „eigener Entwurf“ nicht verwechselt werden |
| E7 | Kalenderzugriff | `PlanningModel` kennt den Zustand des Kalenderzugriffs nicht; die Ansichten fragen `environment.gateway.calendarAccessState` (zum Beispiel `Settings/SettingsView.swift:135`) | das Modell der Probe bekommt den Zustand als Closure übergeben (Zustand „nicht verfügbar“, Abschnitt 10) |

### 3.3 Befunde, die das Design bestimmen

1. **Verdrängte Blöcke sieht `capacity(_:)` nicht als Überbuchung.** Blöcke zählen nur mit dem Teil, der nicht schon blockiert ist (`Capacity.swift:125–128`). Legt sich ein Termin auf einen Block, sinkt `availableMinutes` und `plannedMinutes` um denselben Betrag; `freeMinutes` kann unverändert bleiben. Folge: „frei nachher“ aus `capacity` allein unterschlägt die verdrängte Arbeit. Die Probe muss die Überschneidung eigens ausweisen (7.3, TP-E2a).
2. **Der Entwurf kann ein Zeitblock werden.** Ein Termin, dessen Titel genau einer Erinnerung oder lokalen Aufgabe gleicht oder eine eindeutige `#Nummer` enthält, wird automatisch verknüpft (`LinkResolver.swift:42–47`) und zählt dann als Last, nicht als belegte Zeit. Eine Rechnung, die nur ein Intervall zu `busyIntervals` addiert, läge hier falsch.
3. **Ein Termin mit Ort verändert auch die Wege der Nachbarn.** Ob der nächste Termin von zu Hause oder vom vorherigen Ort startet, entscheidet `TravelRules` aus allen Terminen des Tages (`TravelRules.homeGapMinutes = 180`, `TravelLeg.Origin`). Auch das spricht gegen eine reine Intervall-Addition.
4. **Ganztägige Termine kosten nie Arbeitszeit** (`Capacity.swift:169`, Entscheidung KA4a).
5. **Wahl des Zielkalenders ändert die Bedeutung:** Liegt der Entwurf in einem Fristkalender, ist er selbst eine Frist (`ImportantDeadline.swift:96–97`).
6. **Fahrzeit-Abfragen hinterlassen Spuren:** `TravelTimeService.fetchMissing` fragt Apple Maps und schreibt in `TravelTimeCache` (`Planning/TravelTimeService.swift:180 ff.`, `TravelTimeCache.swift:96–118`). Für „Verwerfen hinterlässt keine Spuren“ darf die Probe nur lesen (`resolvedTimes`, `TravelTimeService.swift:158`) oder eine Handeingabe nutzen (TP-E7a).
7. **`freeGaps` zählt auch sehr kurze Strecken** (10 Minuten zwischen zwei Puffern). Die Summe der Lücken ist deshalb etwas optimistisch. Das ist vorhandenes Verhalten (`validateBlocks` rechnet genauso, `AIPlanning.swift:834`) und wird übernommen, nicht korrigiert.

---

## 4. Lösungsalternativen

Entschieden ist A2. Die anderen Alternativen bleiben hier stehen, damit nachvollziehbar ist, wogegen entschieden wurde.

### A1 · Reine Intervallrechnung im Kern (verworfen)

Eine Kernfunktion kopiert `CapacityInput` beziehungsweise `PlanInputDay`, fügt das Intervall des Entwurfs (und seine Fahrzeit) hinzu und ruft `capacity` und `freeGaps` (Spiegelbild von `freedMinutes`).

- **Vorteile:** kleinster Eingriff; vollständig im Package testbar (macOS, ohne Simulator); keine Änderung an `PlanningModel`.
- **Nachteile:** Sie bildet Befund 2, 3 und 5 nicht ab (Verknüpfung über den Titel, Wege der Nachbartermine, Fristkalender) und müsste das Beschneiden an Mitternacht nachbauen, das `busyIntervals` schon kann. Genau dort entstünde Parallel-Logik. Das Abnahmekriterium „Probe nachher = Tagesplan nach dem Übernehmen“ wäre in diesen Fällen nicht erfüllbar.
- **Aufwand (Schätzung):** klein. Kern etwa 150 Zeilen plus Tests, dazu die Oberfläche.
- **Risiko:** mittel. Leise falsche Ergebnisse in Randfällen, die erst am Gerät auffallen.

### A2 · Entwurf als gedachter Termin durch die vorhandene Pipeline, Vergleich im Kern (entschieden)

Der Entwurf ist ein `EventDraft`. Die App bildet daraus einen `CalendarEvent` mit einer Probe-ID, der **nur im Speicher** an die gelesenen Termine angehängt wird (E1). `dayPlan(...)` läuft zweimal über denselben Zeitraum: einmal ohne, einmal mit dem gedachten Termin. Eine reine Kernfunktion vergleicht die beiden Ergebnislisten und leitet daraus Folgen und Alternativen ab.

- **Vorteile:** keine zweite Rechnung. Verknüpfung, Fahrzeit, Puffer, Pause, Mitternacht, Sommerzeit, Frei-Marken, Zusammenführungen und Fristkalender wirken genau wie bei einem echten Termin, weil derselbe Code läuft. Das stärkste Abnahmekriterium wird prüfbar: Das Probe-Ergebnis „nachher“ ist gleich dem `DayPlan`, den die App nach dem Übernehmen zeigt (AK6). Die Vergleichslogik bleibt rein und im Package testbar.
- **Nachteile:** `PlanningModel` bekommt zwei Parameter (E1); die Probe hängt an `@MainActor` und liest EventKit. Alternativen müssen je Kandidat neu gerechnet werden (begrenzt, siehe 8.4).
- **Aufwand (Schätzung):** mittel. Kern etwa 350 Zeilen, App-Modell etwa 250, Oberfläche etwa 500, dazu Tests. Vier Stränge (Abschnitt 13).
- **Risiko:** niedrig bis mittel. Offen sind die Laufzeit über 21 Tage (Annahme, nicht gemessen; AK30) und die Form der Probe-ID (darf `CalendarBlockRules.parseOccurrenceID` nicht irritieren; Test in S2).

### B · Entwurf als nicht gespeicherte Vorschau in der echten Tagesansicht (nicht in dieser Runde)

Der Entwurf erscheint als gestrichelter Block in `TimelineCanvas` des Planen-Tabs (wie ein `PlanSuggestion`), mit einer Leiste wie `AIPlanBar`. Die Person zieht ihn; Karte und Fristen aktualisieren sich.

- **Vorteile:** direktes Anfassen im gewohnten Bild; der Kontext des ganzen Tages ist sichtbar; Alternativen lassen sich durch Ziehen selbst finden.
- **Nachteile:** greift in den aufwendigsten Teil der Oberfläche ein (`TimelineCanvas`, `HoldToMoveRecognizer`, Seitenvorschauen, Woche, Monat). Der Zustand müsste in `PlanningModel` leben und überlebt Tab-Wechsel; „Verwerfen hinterlässt keine Spuren“ wird schwerer zu garantieren. Ein gedachter Termin zwischen echten birgt Verwechslung. Alle bestehenden UI-Tests und Audits des Planen-Tabs sind betroffen.
- **Aufwand (Schätzung):** groß, etwa das Doppelte von A2. Die Rechnung dahinter wäre ohnehin A2.
- **Risiko:** hoch (Gesten, Seitenvorschau, Audit-Laufzeiten).
- **Einordnung:** sinnvoll als Stufe 2 auf A2, nicht als Einstieg.

### C · Variante mit KI (verworfen als Quelle der Zahlen)

Der Entwurf geht mit `PlanInput` an das Modell; es beschreibt Folgen und schlägt Zeitpunkte vor. `validate(_:input:)` (`AIPlanning.swift:657`) prüft die Antwort.

- **Vorteile:** freie Erklärtexte; könnte gleich einen neuen Plan für verdrängte Aufgaben vorschlagen.
- **Nachteile:** nicht wiederholbar gleich, langsam, ohne Netz nicht nutzbar, kostet je Probe. Titel und Zeiten verlassen das Gerät; Orte dürfen es nach heutiger Regel nicht (`AIPlanning.swift:137`: „places never leave the device“). Die Forderung „identisch mit `capacity()`“ ist mit einer Modellantwort nicht garantierbar; die lokale Rechnung aus A2 wäre zur Kontrolle trotzdem nötig.
- **Aufwand (Schätzung):** mittel bis groß (Anweisung, Schema, Prüfung, Fehlerfälle), zusätzlich zu A2.
- **Risiko:** hoch für die Kernanforderungen.
- **Einordnung:** höchstens als spätere Folgeaktion nach dem Übernehmen („verdrängte Blöcke mit KI neu planen“ über den vorhandenen `AIPlanner.plan`), nie als Quelle der Zahlen.

### Begründung der Entscheidung

Nur A2 erfüllt „vorhandenes Planungsmodell, keine Parallel-Logik“ auch in den Randfällen und macht die Übereinstimmung mit dem echten Tagesplan prüfbar. A1 ist billiger, liegt aber in den Fällen aus Befund 2, 3 und 5 falsch; das folgt aus dem Quelltext und ist nicht durch einen Lauf belegt. B und C bauen beide auf A2 auf und können folgen, wenn der Nutzen am Gerät belegt ist.

---

## 5. MVP-Umfang

| Teil | Im MVP | Später |
|---|---|---|
| Eingabe | Titel, Tag, Beginn, Dauer (15-Minuten-Schritte), Ganztägig, Ort, Fahrzeit (bekannt / von Hand / keine), Kalender (im Bestätigungsschritt) | Wiederholung, Teilnehmende |
| Rechnung | Kapazität, Überschneidungen, verdrängte Blöcke, Aufgaben ohne Block, Fristen (drei Gründe), bis zu zwei Alternativen | 4-Stunden-Regel je Aufgabe, Warnstufe „knapp“, Verschieben vorhandener Termine |
| Zeitraum | heute bis 13 Tage nach dem Tag des Entwurfs, höchstens 21 Tage (Abschnitt 6) | längere Zeiträume |
| Ausgänge | Verwerfen, Alternative wählen, Übernehmen mit Bestätigung, Rückgängig | „verdrängte Blöcke neu planen“ |
| Einstiege | „＋“-Menü im Planen-Tab, Knopf im Termin-Formular | langes Drücken auf eine Lücke, Assistent |

---

## 6. Begriffe und Regeln der Rechnung (Setzungen)

**Zeitraum der Probe** (Entscheidung „Zeitraum“). Grundregel: von heute bis 13 Tage nach dem (letzten) Tag des Entwurfs; das entspricht dem Fenster der Fristenkarte (`upcomingState`, `PlanningModel.swift:2199`). Obergrenze: 21 Tage. Die Grundregel bleibt unter der Obergrenze, solange der letzte Tag des Entwurfs höchstens 7 Tage nach heute liegt (7 + 13 + der heutige Tag = 21). Daraus folgen drei Fälle; `t` ist heute, `e₁` der erste und `e₂` der letzte Tag des Entwurfs:

| Fall | Bedingung | Gerechnete Tage | Fristen | Hinweis in der Probe |
|---|---|---|---|---|
| A · nah | `e₂ ≤ t + 7` | `t … e₂ + 13` | alle Fristen des Zeitraums, alle drei Gründe | keiner |
| B · Obergrenze greift | `t + 8 ≤ e₂ ≤ t + 20` | `t … t + 20` (21 Tage) | Fristen bis einschließlich `t + 20`, alle drei Gründe; Fristen danach nicht | „Fristen nach dem … nicht geprüft“ (Datum: `t + 20`) |
| C · weiter weg | `e₂ > t + 20` | `e₁ … e₂ + 13` | Hinweisregel: Fristen nur vom Tag des Entwurfs an, und nur nach G1 und G2 | „Fristen vor dem … nicht geprüft. Ob die Zeit bis zu späteren Fristen reicht, ist bei einem so fernen Termin nicht geprüft.“ (Datum: `e₁`) |

Begründung zu Fall C: G3 vergleicht den offenen Aufwand mit der freien Zeit **von jetzt** bis zur Frist. Die Tage zwischen heute und dem Entwurf werden in Fall C nicht gerechnet; die freie Zeit bis zur Frist ist dann unbekannt, und jede Zahl dazu wäre falsch. G1 und G2 brauchen nur die Tage ab dem Entwurf und bleiben genau. Kapazität, Überschneidungen und Verdrängtes sind in allen drei Fällen vollständig. Dass eine Frist **vor** dem Entwurf durch ihn neu gefährdet wird, ist ausgeschlossen: Der Entwurf belegt vor seinem ersten Tag keine Zeit.

Fall B und der zweite Satz des Hinweises in Fall C sind Präzisierungen dieser Spec (siehe oben, Präzisierung 1). Die Laufzeit über 21 Tage ist eine **Annahme** und wird in S2 gemessen (AK30).

**Kollisionsbereich des Entwurfs** an einem Tag: sein Intervall mit Puffer (`bufferedEventIntervals`) vereinigt mit seinen Fahrzeitblöcken (ohne Puffer). Das ist dieselbe Regel, mit der `validateBlocks` einen Block wegen `.overlapsEvent` ablehnt (`AIPlanning.swift:801, 820`).

**Überschneidung mit Terminen.** Belegte, nicht verknüpfte Termine, deren Intervall das Intervall des Entwurfs (ohne Puffer) schneidet; dieselbe Aussage wie `overlap(start:end:excluding:)`.

**Verdrängter Zeitblock.** Ein Block des Tages, dessen Intervall den Kollisionsbereich schneidet. Ausgewiesen werden die überschnittenen Minuten und ein Ausweichplatz: die erste freie Strecke ab jetzt, die den **ganzen** Block fasst und vor der Grenze der Aufgabe endet (`nextFreeSlot` auf dem Tag „nachher“ ohne diesen Block, dann die folgenden Tage des Zeitraums; Grenze nach `isLate`, E3). Findet sich keiner, steht „kein Platz vor der Frist“.

**Aufgaben ohne Block, die nicht mehr passen** (TP-E3a). Die Gesamtzahl ist `capacity(nachher).untimedOverflowMinutes`; sie wird nicht neu gerechnet. Welche Aufgaben gemeint sind, ist eine Zuordnung: Die Aufgaben des Tages werden in der Reihenfolge der Tagesliste (`assigned`, dann `openToday`, wie `PlanningModel.swift:2121`) aufaddiert; alle ab der ersten, mit der die Summe die freie Zeit übersteigt, gelten als „passt nicht mehr“. Gezeigt werden nur die, die vorher noch passten.

**Gefährdete Frist.** Eine Frist aus `importantDeadlines` ist gefährdet, wenn mindestens einer der drei Gründe zutrifft und vor der Probe nicht zutraf:

- **G1 Kollision:** Der Kollisionsbereich enthält den Zeitpunkt der Frist oder schneidet den Fristtermin selbst. Nur für Fristen mit Uhrzeit.
- **G2 Block ohne Platz:** Ein verdrängter Block gehört zu einer Aufgabe dieser Frist und hat keinen Ausweichplatz vor ihr.
- **G3 Zeit reicht nicht:** Der offene Aufwand bis zu dieser Frist passt nicht mehr in die freie Zeit bis dahin (Formel unten). Nur in Fall A und B.

**Formel zu G3** (TP-E4a). Für jede offene, nicht wiederkehrende Aufgabe mit `important == true` und einer Grenze L (früheres von Fälligkeit und Anker, wie `deadline(_:)` in `AIPlanning.swift:293–295`) zählt ihr offener Aufwand (`remainingMinutes`, sonst `defaultTaskMinutes`). Die Grenzen werden nach Zeitpunkt geordnet. Für jede Grenze Lₖ gilt:

- Bedarf(Lₖ) = Summe des offenen Aufwands aller Aufgaben mit Grenze ≤ Lₖ, plus die überschnittenen Minuten verdrängter Blöcke dieser Aufgaben.
- Frei(Lₖ) = Summe der Längen aller `freeGaps` von jetzt bis Lₖ (am Tag der Grenze nur bis zur Uhrzeit; eine Frist ohne Uhrzeit schließt ihren Tag ein, wie `isLate`).
- Die Frist zu Lₖ ist nach G3 gefährdet, wenn Bedarf(Lₖ) > Frei(Lₖ). Fehlbetrag = Bedarf(Lₖ) − Frei(Lₖ).

Das ist die übliche Machbarkeitsprüfung „früheste Frist zuerst“ für teilbare Arbeit auf einer Zeitachse. Sie ist eine **notwendige Bedingung**: Meldet die Probe G3, ist die Frist im Modell nicht mehr zu halten. Sie meldet nichts, wenn die Zeit rechnerisch reicht, aber die Regel „höchstens 4 Stunden je Aufgabe und Tag“ (`PlanSelectionRules.maximumDailyMinutesPerTask`, `AIPlanning.swift:258`) oder nachrangige Aufgaben den Platz brauchen. Die Probe unterschätzt Gefährdungen also eher, als dass sie falsch warnt; das steht im Hilfetext („Reicht sie, ist das noch keine Zusage.“).

**Rangzahl einer Probe** (Entscheidung „Rangzahl“; für den Vergleich von Alternativen), lexikographisch, kleiner ist besser:
(1) Anzahl neu gefährdeter Fristen, (2) überschnittene Blockminuten, (3) Anzahl überschnittener Termine, (4) Zuwachs von `untimedOverflowMinutes`, (5) Verlust an freier Zeit.

**„Passt ohne Folgen“:** Rangzahl (0, 0, 0, 0, x), also keine neue Fristgefahr, kein verdrängter Block, keine Überschneidung, kein neuer Überhang. Der Verlust an freier Zeit ist keine „Folge“ in diesem Sinn; er wird trotzdem gezeigt.

---

## 7. Auswirkungen auf das Datenmodell

### 7.1 Persistenz des Entwurfs: nein

Der Entwurf lebt nur im Speicher, in einem `@Observable`-Modell, das dem Blatt gehört (`@State`). Kein SwiftData-Modell, kein Eintrag in `UserDefaults`, keine Datei, kein Eintrag in `SuggestionStore`, kein Schreiben in `TravelTimeCache` oder `TravelOverrideStore`. Schließt die Person das Blatt oder beendet iOS die App, ist der Entwurf weg. Das ist gewollt (TP-E11a): Nur so ist „Verwerfen hinterlässt keine Spuren“ ohne Aufräumcode wahr.

### 7.2 Neue Typen und Funktionen (Signaturskizzen, kein fertiger Code)

Kern, neue Dateien `Packages/TagwerkCore/Sources/TagwerkCore/EventProbe.swift` (Typen, `probeCoverage`, `probeImpact`) und `EventProbeAlternatives.swift` (`probeCandidates`, `probeAlternatives`):

```swift
/// One day of a probe, taken from the day plan the planning views use.
public struct ProbeDay: Sendable, Hashable {
    public var day: PlanDay
    public var capacityInput: CapacityInput      // DayPlan.capacityInput, unchanged
    public var planInput: PlanInputDay           // DayPlan.planInput, unchanged
    public var blocks: [ProbeBlock]              // time blocks of the day, elapsed minutes
    public var events: [ProbeEvent]              // busy, unlinked events without the draft
    public var untimed: [ProbeUntimedTask]       // in the order of the day list
    public var draft: ProbePlacement?            // set in the "after" day only
}

public struct ProbeBlock: Sendable, Hashable, Identifiable {
    public var id: String                        // event ID
    public var taskKey: String
    public var title: String
    public var range: Range<Int>
    public var limit: DueDate?                   // earlier of due date and anchor
    public var deadlineID: String?               // ImportantDeadline.id the task belongs to
}

public struct ProbeEvent: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var range: Range<Int>
}

public struct ProbeUntimedTask: Sendable, Hashable {
    public var taskKey: String
    public var title: String
    public var minutes: Int
    public var usesDefaultDuration: Bool
}

/// Where the draft sits on one day after the pipeline ran.
public struct ProbePlacement: Sendable, Hashable {
    public var range: Range<Int>?                // nil for an all-day draft
    public var travel: [Range<Int>]
    public var isAllDay: Bool
    public var linkedTaskKey: String?            // set when the draft was recognised as a time block
    public var isDeadline: Bool                  // the target calendar is a deadline calendar
}

/// Open effort that has to be done before a limit.
public struct ProbeDemand: Sendable, Hashable {
    public var taskKey: String
    public var title: String
    public var minutes: Int
    public var limit: DueDate
    public var deadlineID: String?               // nil: the limit belongs to no deadline of the probe range
}

/// Which days a probe computes and which deadlines it can check (section 6, cases A to C).
public struct ProbeCoverage: Sendable, Hashable {
    public enum Case: Sendable, Hashable { case near, capped, far }
    public var kind: Case
    public var range: ClosedRange<PlanDay>
    public var deadlinesUncheckedAfter: PlanDay?  // case B: the last computed day
    public var deadlinesUncheckedBefore: PlanDay? // case C: the first day of the draft
    public var checksRemainingTime: Bool          // false in case C: G3 is not evaluated
}

/// The days to compute for a draft on `firstDay...lastDay`. Pure.
public func probeCoverage(today: PlanDay, firstDay: PlanDay, lastDay: PlanDay, calendar: Calendar,
                          followingDays: Int = 13, maximumDays: Int = 21) -> ProbeCoverage

public struct ProbeContext: Sendable {
    public var today: PlanDay
    public var nowMinutes: Int
    public var earliestWorkDay: PlanDay
    public var deadlines: [ImportantDeadline]    // result of importantDeadlines(...) for the probe range
    public var demands: [ProbeDemand]
    public var coverage: ProbeCoverage
    public var calendar: Calendar
}

public struct ProbeImpact: Sendable, Hashable {
    public struct Day: Sendable, Hashable {
        public var day: PlanDay
        public var before: DayCapacity           // == capacity(before.capacityInput)
        public var after: DayCapacity            // == capacity(after.capacityInput)
        public var overlappedEvents: [ProbeEvent]
        public var displacedBlocks: [DisplacedBlock]
        public var newlyUnfitting: [ProbeUntimedTask]
        public var notes: Set<ProbeNote>         // dayOff, outsideWorkHours, insideLunch, allDay, inThePast, becameBlock, isDeadline
    }
    public struct DisplacedBlock: Sendable, Hashable {
        public var block: ProbeBlock
        public var overlapMinutes: Int
        public var replacement: ProbeSlot?       // nil: no place before the limit
    }
    public struct DeadlineRisk: Sendable, Hashable {
        public enum Reason: Sendable, Hashable {
            case collides
            case blockWithoutSlot(taskKey: String)
            case notEnoughTime(missingMinutes: Int)
        }
        public var deadline: ImportantDeadline
        public var reasons: [Reason]
        public var neededMinutes: Int
        public var freeMinutesBefore: Int
        public var freeMinutesAfter: Int
    }
    public var days: [Day]
    public var deadlineRisks: [DeadlineRisk]     // newly at risk only
    public var alreadyAtRisk: [ImportantDeadline]
    public var coverage: ProbeCoverage           // what was checked and what was not
    public var score: ProbeScore                 // Comparable, see section 6
    public var hasConsequences: Bool
}

public struct ProbeSlot: Sendable, Hashable {
    public var day: PlanDay
    public var range: Range<Int>                 // elapsed minutes
}

/// Compares the day plans without and with the draft. Pure; calls capacity(_:), freeGaps and nextFreeSlot.
public func probeImpact(before: [ProbeDay], after: [ProbeDay], context: ProbeContext) -> ProbeImpact

public struct ProbeCandidate: Sendable, Hashable {
    public enum Rule: Sendable, Hashable { case sameDayNearest, sameTimeOtherDay, nextFreeSlot }
    public var day: PlanDay
    public var startWallMinutes: Int
    public var rule: Rule
}

/// Start times worth checking, from the free stretches of the days without the draft. Pure.
public func probeCandidates(original: ProbeCandidate, minutes: Int, travelBefore: Int, travelAfter: Int,
                            days: [ProbeDay], context: ProbeContext, horizonDays: Int = 7,
                            limit: Int = 6) -> [ProbeCandidate]

/// The best two of the checked candidates that are strictly better than the original. Pure.
public func probeAlternatives(_ checked: [(candidate: ProbeCandidate, impact: ProbeImpact)],
                              original: ProbeImpact) -> [(candidate: ProbeCandidate, impact: ProbeImpact)]
```

In `AIPlanning.swift` (E3):

```swift
/// The rule behind `isLate(day:endMinutes:limit:input:)`, with the three values it reads.
func isLate(day: PlanDay, endMinutes: Int?, limit: DueDate?, today: PlanDay, earliestWorkDay: PlanDay, nowMinutes: Int) -> Bool
```

App, neue Dateien in `Tagwerk/Planning/`:

```swift
// EventProbeModel.swift
@MainActor @Observable
final class EventProbeModel {
    enum Phase: Equatable {
        case editing                                   // input incomplete
        case computing
        case preview(ProbeResult)
        case confirming(ProbeResult)                   // confirmation step is open
        case writing
        case failed(message: String, ProbeResult)      // write failed, input kept
        case unavailable(Reason)                       // no full calendar access
    }
    enum TravelInput: Equatable { case known, manual(minutes: Int), none }   // not `TravelChoice`: that name is taken in TagwerkCore

    var draft: EventDraft                              // the existing type; this is what gets written
    var travel: TravelInput
    private(set) var phase: Phase
    private(set) var calendarChangedNotice: Bool       // "Der Kalender hat sich geändert. …"

    init(planning: PlanningModel, draft: EventDraft, calendarAccess: @escaping @MainActor () -> AccessState,
         write: ((EventDraft) async throws -> CalendarEvent)? = nil)   // default: planning.createEventReportingErrors
    func recompute() async                             // reads only
    func choose(_ alternative: ProbeAlternative) async // moves the draft, stays a probe (S4)
    func requestAccept()                               // preview → confirming
    func cancelAccept()                                // confirming → preview
    func confirmAccept() async -> CalendarEvent?       // re-checks, then createEventReportingErrors
    func undoAccept(_ event: CalendarEvent) async      // deleteEventReportingErrors, for the capsule
}

// PlanningModel+Probe.swift
extension PlanningModel {
    /// The day plans of `coverage.range` without and with `event`; reads only, changes nothing that is shown.
    /// With `reusing`, only the days `event` touches (and one neighbour on each side) are computed again.
    func probeDays(coverage: ProbeCoverage, adding event: CalendarEvent, travelOverride: TravelOverride?,
                   reusing before: [DayPlan]? = nil) async -> ProbeDays   // before/after as DayPlan and ProbeDay, plus the context
}

// EventProbeSheet.swift, ProbeTimeline.swift, ProbeResultViews.swift: the views of TP1–TP3
```

`ProbeResult` bündelt `ProbeImpact`, den Stand der Alternativen (in S2 immer „nicht gesucht“, ab S4 gefüllt) und den Zeitpunkt der Rechnung. Der Vergleich „hat sich das Ergebnis geändert“ (AK18) läuft über `ProbeImpact`, nicht über den Zeitpunkt.

### 7.3 Was die Zahlen bedeuten

- `Day.before` und `Day.after` sind unveränderte Rückgaben von `capacity(_:)`. Die Oberfläche formatiert sie mit `CapacityText` (`Planning/CapacityBar.swift:26–105`), also mit denselben Sätzen wie die Kapazitätskarte.
- Wegen Befund 1 zeigt die Probe unter „frei nachher“ eine zweite Zeile: „davon X für verdrängte Blöcke nötig“ (X = Summe der `overlapMinutes`). Die Hauptzahl bleibt die von `capacity`, damit sie nach dem Übernehmen mit der Karte übereinstimmt (TP-E2a).

### 7.4 Abgrenzung zu `PlanSuggestion`

| | `PlanSuggestion` (`AI/PlanSuggestion.swift:6–43`) | Entwurf der Terminprobe |
|---|---|---|
| Gegenstand | Zeitblock, Tageszuordnung, Verschiebung oder längerer Tag für eine **Aufgabe** (`taskKey`) | ein **Kalendertermin** ohne Aufgabe |
| Herkunft | KI, geprüft durch `validate` | von der Person eingegeben |
| Lebensdauer | gespeichert in `PlanSuggestionRecord` (SwiftData), bis angenommen oder verworfen | nur im Speicher des Blatts |
| Anzahl | viele je Stapel (`SuggestionBatch`) | genau einer |
| Annehmen | `AIPlanner.accept` → Block im Plan-Kalender (`applyBlock`) | `createEventReportingErrors` → Termin im gewählten Kalender |
| Verwerfen | „Rückgängig“ stellt den Stapel wieder her | nichts wiederherzustellen |
| Optik | lila, gestrichelt, ✦ | blaugrün, gestrichelt, schraffiert, Marke „Entwurf“ (TP-E9a) |

`PlanSuggestion.Kind` bekommt **keinen** Fall `.event`. Ein solcher Fall würde den Entwurf speichern und ihn „Alle übernehmen“, „Verwerfen“ und `SuggestionStore.replace(with:)` aussetzen.

### 7.5 Vorbereitet, aber nicht im MVP

`probeDays` könnte statt „Termin hinzufügen“ auch „Termin ersetzen“ rechnen (vorhandenen Termin aus der Liste nehmen, verschobene Kopie anhängen). Der Kern (`probeImpact`) bliebe gleich. Damit ließe sich später „Verschieben probieren“ bauen.

---

## 8. Regeln für die Alternativen

### 8.1 Wann überhaupt

Alternativen sollen Folgen verringern. Hat der Entwurf keine Folgen („Passt ohne Folgen“), rechnet die Probe keine und zeigt das auch so (TP-E5a). Für ganztägige Entwürfe gibt es nie Alternativen (sie kosten im Modell nichts).

### 8.2 Kandidaten (aus `freeGaps`)

Benötigte Strecke N = Fahrzeit hin + Dauer + Fahrzeit zurück. Startzeiten liegen im 15-Minuten-Raster (`snapped`). Nichts liegt in der Vergangenheit (heute erst ab jetzt). **Kein Kandidat liegt außerhalb des Zeitraums der Probe** (Abschnitt 6): Nur für diese Tage sind Kapazität und Fristen gerechnet.

Suchfenster je Tag:

- Liegt der Entwurf **innerhalb der Arbeitszeit** seines Tages: die freien Strecken der Arbeitszeit, `freeGaps(tag, fromMinutes:)` auf den Tagen **ohne** den Entwurf.
- Liegt er **außerhalb** (früh, abends, freier Tag): die freien Strecken im selben Tagesrand, also zwischen 7:00 und 21:00 (`WorkdayLimits.earliest/latest`, `AIPlanning.swift:524–529`) ohne die Arbeitszeit, gerechnet mit `freeGaps(hours:busy:lunch:buffer:from:minimum:)` und `minimum = N`. Ein privater Abendtermin wird so nicht in die Arbeitszeit geschoben.

Drei Erzeugungsregeln, in dieser Reihenfolge, bis höchstens sechs Kandidaten vorliegen:

1. **Gleicher Tag, nächster Platz:** in jeder Strecke ≥ N des Tages die Startzeit, die dem ursprünglichen Beginn am nächsten liegt.
2. **Gleiche Uhrzeit, anderer Tag:** die folgenden sieben Kalendertage (TP-E6a), an denen die ursprüngliche Wanduhrzeit in einer Strecke ≥ N liegt. Die Uhrzeit wird über `PlanDay.date(wallMinutes:calendar:)` gebildet (`PlanDay.swift:52–58`), das Sommerzeit-Lücken abfängt.
3. **Nächster freier Platz:** auf den folgenden Arbeitstagen die früheste Strecke ≥ N (`nextFreeSlot`-Logik).

Die Suchweite sind die sieben Kalendertage nach dem Tag des Entwurfs, begrenzt durch das Ende des Zeitraums. „Suche auf 14 Tage erweitern“ (8.5) dehnt sie auf die 13 Tage nach dem Tag des Entwurfs aus (zusammen mit ihm 14 Tage), ebenfalls begrenzt durch das Ende des Zeitraums. In Fall B kann der Zeitraum vor dem siebten Folgetag enden; dann ist die Suche entsprechend kürzer, und der Knopf zum Erweitern fehlt, wenn es nichts zu erweitern gibt.

### 8.3 Prüfung (gegen die Fristen)

Jeder Kandidat wird wie der Entwurf selbst geprüft: gedachter Termin an der neuen Stelle, `dayPlan` für die betroffenen Tage, `probeImpact`. Ein Kandidat ist eine **Alternative**, wenn

- er keine neu gefährdete Frist und keinen verdrängten Block hat, **und**
- seine Rangzahl kleiner ist als die des Entwurfs.

Die Prüfung über die Pipeline ist nötig, weil ein Platz in einer freien Strecke zwar nichts überschneidet, aber die freie Zeit vor einer Frist trotzdem unter den Bedarf drücken kann (G3) und weil sich die Wege der Nachbartermine ändern können. In Fall C entfällt G3 für den Entwurf und für die Kandidaten gleichermaßen.

### 8.4 Rangfolge und Auswahl

Sortiert wird nach: (1) Rangzahl, (2) gleicher Tag vor anderem Tag, (3) kleinerer Abstand zum ursprünglichen Beginn (Tage, dann Minuten), (4) früher vor später.

Gezeigt werden die besten zwei, die sich unterscheiden: anderer Tag **oder** mindestens 60 Minuten Abstand. Der zweite Platz wird nötigenfalls mit dem nächsten Kandidaten besetzt, der diese Bedingung erfüllt.

Jede Alternative trägt eine Begründungszeile aus ihrer Regel und ihrem Ergebnis, zum Beispiel „Gleiche Uhrzeit am Freitag · nach der Abgabe · keine Folgen“.

Aufwand: höchstens sechs Prüfungen; für jede werden nur die Tage neu gerechnet, die der Kandidat berührt (ein oder zwei). Die Summen der freien Zeit der übrigen Tage stammen aus der ersten Rechnung.

### 8.5 Weniger als zwei (TP-E6a)

- **Eine gefunden:** Sie wird gezeigt, darunter ein Satz, warum es keine zweite gibt („In den nächsten 7 Tagen ist sonst keine Strecke von 1 h 40 frei, die die Abgabe nicht gefährdet.“).
- **Keine gefunden:** Zustand „Keine Alternative gefunden“ (TP3) mit zwei Wegen: „Suche auf 14 Tage erweitern“ und „Dauer oder Fahrzeit ändern“.
- **Nie aufgefüllt:** Ein Platz mit eigenen Folgen wird nicht stillschweigend als Alternative ausgegeben.
- Kandidaten, die nur an einer Frist scheitern, nennt eine Fußzeile („Geprüft und verworfen: Do. 10:30, die Abgabe bliebe gefährdet“), damit erkennbar ist, dass der naheliegende Platz geprüft wurde.

---

## 9. UX

### 9.1 Einstiegspunkte (TP-E1a)

| Nr. | Einstieg | Stelle im Code | MVP |
|---|---|---|---|
| EP1 | „＋“ im Planen-Tab wird ein Menü: „Neuer Termin“ und „Termin probieren …“ | `Planning/PlanView.swift:134–136` (heute ein Knopf, öffnet `EventEditSheet`, Z. 169) | ja |
| EP2 | Knopf „Folgen prüfen“ im Formular „Neuer Termin“, unter der Zeile „passt in die freie Zeit / überschneidet …“; übergibt den vollen `EventDraft` (Kalender, Notiz, Ort, Hinweise bleiben erhalten) | `Planning/EventEditSheet.swift:54–58` | ja |
| EP3 | Langes Drücken auf eine freie Strecke der Tagesansicht: „Termin hier probieren“ (Beginn vorbelegt) | `Planning/TimelineCanvas.swift` | später |
| EP4 | Assistent: Werkzeug „Termin prüfen“ vor `createEvent` | `AI/AppTools.swift:239` | später |

EP2 gilt nur für neue Termine; „Termin bearbeiten“ bleibt, wie es ist (Nicht-Ziel). Das Formular bekommt das Feld „Ort“ für neue und vorhandene Termine (TP-E12a); sonst könnte ein Termin mit Ort nur über die Probe entstehen, und EP2 verlöre den Ort beim Zurückgehen.

### 9.2 Zustände und Übergänge

```
                      Eingabe unvollständig
   [Einstieg] ──► ENTWURF ◄────────────────────┐
                    │ Titel, Tag, Beginn, Dauer │ Eingabe geändert
                    ▼                           │
                 RECHNET ──► VORSCHAU ──────────┘
                              │   │   │
        „Verwerfen“ ◄─────────┘   │   └──► Alternative gewählt ──► RECHNET (bleibt Probe)
        (Blatt zu, nichts         │
         gespeichert)             ▼ „Übernehmen …“
                              BESTÄTIGEN ── „Zurück zur Probe“ ──► VORSCHAU
                                  │ „Termin eintragen“
                                  ▼
                              SCHREIBT ── Fehler ──► VORSCHAU mit Fehlermeldung (Eingaben bleiben)
                                  │ ok
                                  ▼
                              Blatt zu, Tag des Termins gezeigt, Kapsel „Termin eingetragen · Rückgängig“

   Sonderzustand NICHT VERFÜGBAR: kein voller Kalenderzugriff.
```

Regeln:

- **Verwerfen** steht oben links (Abbrechen-Platz) und ist nie neben „Übernehmen“. Es fragt nicht nach: Es gibt nichts zu verlieren, was nicht in Sekunden neu eingegeben wäre. Wischen zum Schließen ist dasselbe wie „Verwerfen“.
- **Übernehmen** steht unten als einziger gefüllter Knopf und trägt „…“, weil eine Bestätigung folgt. Der Knopf schreibt nie selbst.
- **Bestätigen** ist ein eigenes Blatt (TP2) mit Termin, Zielkalender und den Folgen in Worten. Bei Folgen heißt der Knopf „Trotzdem eintragen“, sonst „Termin eintragen“.
- **Vor dem Schreiben** lädt das Modell neu und rechnet erneut (wie `AIPlanner.accept`, `AIPlanner.swift:258`). Weicht das Ergebnis von dem gezeigten ab, schreibt es nicht, kehrt zur Vorschau zurück und meldet „Der Kalender hat sich geändert. Die Probe wurde neu gerechnet.“
- **Ändert sich der Kalender während der Vorschau** (anderes Gerät, andere App), rechnet die Probe neu und zeigt denselben Hinweis.
- **Doppeltipp** auf „Termin eintragen“ schreibt einmal (Sperre wie `isAccepting`, `AIPlanner.swift:255, 286`).
- **Nach dem Übernehmen** gibt es keine automatische Änderung an Blöcken (TP-E8a). Standen verdrängte Blöcke in der Probe, nennt die Kapsel sie nicht; die Tagesansicht zeigt die Überschneidung wie bei jedem Termin. „Rückgängig“ in der Kapsel löscht genau den angelegten Termin (TP-E10a).

### 9.3 Aufbau der Vorschau (TP1)

Von oben nach unten: Marke „Entwurf · nicht im Kalender“, Eingabe (kompakt), Ausschnitt der Zeitleiste mit dem gestrichelten Entwurf und seiner Fahrzeit, „Freie Zeit“ vorher und nachher, „Gefährdete Fristen“, „Verdrängt“, „Alternativen“, unten fest „Übernehmen …“. Abschnitte ohne Inhalt entfallen; bei „Passt ohne Folgen“ steht stattdessen ein grüner Satz. Ein Hinweis aus Abschnitt 6 (Fall B oder C) steht als eigene Zeile unter „Gefährdete Fristen“ und erscheint auch dann, wenn keine Frist gefährdet ist.

Die Zeitleiste ist ein eigener, nicht bedienbarer Ausschnitt (`ProbeTimeline`), gezeichnet aus dem `DayPlan` „nachher“ mit `columns(for:)` (`TimeGrid.swift:37–52`). `TimelineCanvas` wird nicht wiederverwendet: Es ist an Gesten und an das gezeigte `PlanningModel` gebunden.

### 9.4 Barrierefreiheit

**VoiceOver**

- Das Ergebnis wird nach jeder Rechnung als ein Satz angesagt: „Probe gerechnet: 1 Frist gefährdet, 1 Zeitblock verdrängt, 50 Minuten weniger frei.“ beziehungsweise „Passt ohne Folgen.“
- Jeder Abschnitt ist eine Überschrift (Rotor). Reihenfolge wie auf dem Bildschirm: Eingabe, Ergebnis-Satz, Zeitleiste, Freie Zeit, Fristen, Verdrängt, Alternativen, Übernehmen.
- Der Entwurfsblock ist ein Element mit dem Text „Entwurf, Zahnarzt, 13:30 bis 14:30, nicht im Kalender, überschneidet Kapitel 3 überarbeiten um 50 Minuten“. Die übrige Zeitleiste ist für VoiceOver eine Liste, kein Raster.
- „Freie Zeit“ ist ein Element: „Frei vorher 4 Stunden 35 von 7 Stunden 5, nachher 3 Stunden 45 von 5 Stunden 25.“ Die Balken sind verborgen (wie `CapacityBar`, `CapacityBar.swift:22`).
- Jede Alternative ist ein Knopf mit vollständigem Satz und dem Hinweis „Setzt den Entwurf auf diese Zeit. Trägt nichts ein.“ „Übernehmen …“ hat den Hinweis „Fragt vor dem Eintragen nach.“
- Der Zustand steckt nie nur in Farbe oder Strichart: Entwurf, Gefährdung und Verdrängung tragen Text und Symbol.

**Dynamic Type**

- Bis zur größten Standardgröße stehen „vorher“ und „nachher“ nebeneinander, in den Bedienungshilfen-Größen untereinander (`ViewThatFits`).
- In den Bedienungshilfen-Größen und bei der Einstellung „Liste statt Raster“ (`showsHourGrid`, `PlanningModel.swift:1429–1432`) wird der Ausschnitt der Zeitleiste eine Liste der betroffenen Einträge.
- Die Eingabe bricht je Feld in eine eigene Zeile um; keine festen Höhen, keine abgeschnittenen Zahlen. Die Leiste „Übernehmen …“ bleibt einzeilig und umbricht den Text bei Bedarf.
- Tippziele mindestens 44 × 44 Punkt.

**Weitere:** „Bewegung reduzieren“ lässt das Einblenden des Ergebnisses weg. Kontrast der Entwurfsfarbe gegen Karte und Hintergrund wird in Hell und Dunkel mit `performAccessibilityAudit` geprüft, wie bei jedem neuen Bildschirm.

---

## 10. Randfälle

| Fall | Verhalten | Grundlage |
|---|---|---|
| **Freier Tag** (keine Arbeitszeit) | „Kein Arbeitstag: Der Termin kostet keine Arbeitszeit.“ Kein Balken. Überschneidungen mit Terminen und Blöcken werden trotzdem gezeigt. Alternativen nur bei Folgen, gesucht im Tagesrand 7:00–21:00. | `capacity` liefert `isDayOff` (`Capacity.swift:112–117`); `freeGaps` ist leer (`AIPlanning.swift:1109`) |
| **Außerhalb der Arbeitszeit** | „Liegt außerhalb der Arbeitszeit (9:00–18:00) und kostet keine freie Zeit.“ Ragt er teilweise hinein, zählt nur dieser Teil. Fahrzeit und Puffer, die in die Arbeitszeit ragen, zählen. | Beschneiden auf das Arbeitsfenster in `merged(_:within:)` (`Capacity.swift:122`) |
| **Ganztägig** | „Ganztägige Termine belegen in Tagwerk keine Arbeitszeit.“ Dauer und Fahrzeit sind ausgeblendet. Hinweis auf „Arbeitszeit an diesem Tag ändern“, falls der Tag frei sein soll. Keine Alternativen. | `busyIntervals` überspringt ganztägige Termine (`Capacity.swift:169`), Entscheidung KA4a |
| **Über Mitternacht** | Zwei Tagesabschnitte im Ergebnis (zum Beispiel „Do. 17.12.“ und „Fr. 18.12.“), jeder mit eigener Kapazität. Die Zeitleiste zeigt den Tag des Beginns; der zweite Tag steht als Zeile darunter. | `busyIntervals` beschneidet je Tag (`Capacity.swift:165–173`) |
| **Sommerzeitwechsel** | Eingabe sind Zeitpunkte (`Date`); die Dauer ist verstrichene Zeit (wie `EventDraft.moveStart`). Alle Intervalle zählen verstrichene Minuten, Arbeitszeit und Pause Wanduhr; die Umrechnung liegt in `PlanInputDay` und `dayPlan`. Alternativen „gleiche Uhrzeit“ entstehen über die Wanduhr. Eine Uhrzeit, die es am Tag nicht gibt (2:30 am 28.03.2027), fällt als Kandidat weg. | `AIPlanning.swift:32–35, 69–90`; `PlanDay.swift:52–75` |
| **Keine Kalenderberechtigung** | Zustand „nicht verfügbar“: „Ohne Zugriff auf den Kalender kann Tagwerk die Folgen nicht rechnen.“ mit „Einstellungen öffnen“. Gilt auch für „nur hinzufügen“ (`writeOnly`), weil die Probe lesen muss. „Übernehmen“ fehlt. | `AccessState` (`RemindersKit/ReminderRecord.swift:67–69`), `gateway.calendarAccessState` (E7) |
| **Kein beschreibbarer Kalender** | Die Probe rechnet; im Bestätigungsschritt steht statt des Knopfs „Es gibt keinen Kalender, in den Tagwerk eintragen darf.“ | `writableCalendars` (`PlanningModel.swift:1932`) |
| **Schreibfehler beim Übernehmen** | Meldung „Termin nicht gesichert“ mit dem Grund aus EventKit; zurück zur Vorschau; alle Eingaben und das Ergebnis bleiben. | wie `EventEditSheet.swift:96–98, 163–165` |
| **Fahrzeit unbekannt** | „Fahrzeit unbekannt: ohne Fahrzeit gerechnet.“ mit Feld „Minuten eintragen“. Bekannt ist eine Fahrzeit, wenn der Weg im Speicher der bekannten Wege liegt (nur gelesen, TP-E7a). Ist „Fahrzeit berücksichtigen“ aus oder der Ort erkennbar online, gibt es die Zeile nicht. | `resolvedTimes` (`TravelTimeService.swift:158`), `TravelRules.isPhysicalLocation`, `settings.travelTimeEnabled` |
| **Entwurf heißt wie eine Aufgabe** | Die Probe sagt: „Wird als Zeitblock der Aufgabe ‚…‘ erkannt und zählt als geplante Arbeit, nicht als Termin.“ | `LinkResolver.swift:42–47` |
| **Zielkalender ist ein Fristkalender** | Im Bestätigungsschritt: „Termine in diesem Kalender führt Tagwerk als Frist.“ | `ImportantDeadline.swift:96–97` |
| **Beginn in der Vergangenheit** | erlaubt (ein Termin darf nachgetragen werden); Hinweis „liegt in der Vergangenheit“; Folgen nur für die Zeit ab jetzt; keine Alternativen in der Vergangenheit. Liegt der ganze Entwurf vor heute, zeigt die Probe nur den Hinweis und rechnet nichts. | `nowMinutes` (`Capacity.swift:136–143`) |
| **Liegt in der Mittagspause** | „Liegt in der Pause und kostet keine zusätzliche Zeit.“ (kein Puffer) | `bufferedEventIntervals` (`Capacity.swift:99–103`), Entscheidung KA1c |
| **Dauer 0 oder Ende vor Beginn** | keine Rechnung; „Übernehmen“ aus. | `EventDraft.hasValidRange` (`CalendarStore.swift:60`) |
| **Frist schon vorher gefährdet** | steht getrennt unter „War schon gefährdet“ und zählt nicht als Folge des Entwurfs. | Abschnitt 6 |
| **Entwurf 8 bis 20 Tage entfernt** (Fall B) | Kapazität, Verdrängtes und Fristen bis zum 21. Tag vollständig; Fristen danach nicht, mit Hinweis „Fristen nach dem … nicht geprüft“. Alternativen nur bis zum 21. Tag. | Abschnitt 6 (Entscheidung „Zeitraum“, Präzisierung 1) |
| **Entwurf weiter als 20 Tage entfernt** (Fall C) | Kapazität und Verdrängtes vollständig; Fristen nur ab dem Tag des Entwurfs und nur nach G1 und G2, mit Hinweis. | Abschnitt 6 (Entscheidung „Zeitraum“, Hinweisregel) |

---

## 11. Abnahmekriterien

Jedes Kriterium ist als Test formulierbar. „Kern“ = Swift Testing im Package, „App“ = App-Unit-Test mit `FakeCalendarStore`, „UI“ = XCUITest.

**Schreibschutz und Spurlosigkeit**

- **AK1 (App).** Given ein `FakeCalendarStore`, der jeden Aufruf von `createEvent`, `createBlock`, `updateEvent`, `deleteEvent` und `replaceAlarms` zählt. When die Probe geöffnet, ausgefüllt, mehrfach geändert, eine Alternative gewählt, der Bestätigungsschritt geöffnet und mit „Zurück zur Probe“ verlassen wird. Then ist jeder Zähler 0.
- **AK2 (App).** Given derselbe Aufbau. When „Termin eintragen“ bestätigt wird. Then gibt es genau einen Aufruf von `createEvent` mit einem `EventDraft`, dessen Titel, Beginn, Ende, Ganztägig, Kalender und Ort dem gezeigten Entwurf gleichen, und keinen anderen Schreibaufruf am Kalender.
- **AK3 (App).** Given ein Stand S0: `planning.days`, `suggestionBatches`, alle SwiftData-Datensätze (Anzahl je Modell), Inhalt von `TravelTimeCache`, alle `UserDefaults`-Schlüssel der App. When eine Probe mit Ort und Fahrzeit gerechnet und verworfen wird. Then ist der Stand gleich S0 (`DayPlan` ist `Equatable`; `modelContext.hasChanges == false`), und es fand kein Aufruf von `TravelTimeEstimating` statt.
- **AK4 (UI).** Given die Probe aus TP1. When „Verwerfen“ getippt wird. Then schließt das Blatt ohne Rückfrage, die Tagesansicht zeigt keinen Eintrag „Zahnarzt“, und beim erneuten Öffnen der Probe sind die Felder leer.

**Übereinstimmung mit dem Planungsmodell**

- **AK5 (Kern).** Für jeden Tag d jeder Probe gilt `impact.days[d].before == capacity(before[d].capacityInput)` und `impact.days[d].after == capacity(after[d].capacityInput)`. Geprüft an mindestens zwölf Fällen (freier Tag, außerhalb, in der Pause, auf einem Block, über Mitternacht, mit Fahrzeit, heute mit `nowMinutes`).
- **AK6 (App, das Hauptkriterium).** Given ein Kalenderstand und ein Entwurf. When die Probe gerechnet und danach derselbe Entwurf wirklich eingetragen wird. Then gilt für jeden Tag des Zeitraums: `dayPlans(in:)` nach dem Eintragen liefert dieselbe `capacity` und dasselbe `capacityInput` wie die Probe „nachher“. Geprüft auch für einen Entwurf mit Ort zwischen zwei Terminen mit Ort (Wege der Nachbarn) und für einen Entwurf mit dem Titel einer lokalen Aufgabe (wird Zeitblock).
- **AK7 (App).** Die Menge der Fristen, die die Probe prüft, ist gleich `importantDeadlines(tasks:events:deadlineCalendarIDs:markedEventIDs:in:calendar:)` für die Termine „nachher“ und denselben Zeitraum. Jede gezeigte gefährdete Frist ist Element dieser Menge.
- **AK8 (Kern).** `newlyUnfitting` enthält genau die Aufgaben, die nach der Zuordnung aus Abschnitt 6 vorher passten und nachher nicht mehr; es ist leer, wenn `after.untimedOverflowMinutes == 0`. War der Tag vorher ohne Überhang (`before.untimedOverflowMinutes == 0`), gilt `sum(newlyUnfitting.minutes) >= after.untimedOverflowMinutes`. Lief der Tag schon vorher über, kann der Überhang wachsen, ohne dass eine weitere Aufgabe hinzukommt (Beispiel: Aufgaben 200/200/200 bei 480 frei, Entwurf 50 Minuten: Überhang 120 → 170, `newlyUnfitting` leer); den Zuwachs zeigt dann nur die Gesamtzahl aus `capacity(nachher)`. (Korrektur 12.12.: Die erste Fassung forderte die Summenungleichung auch für diesen Fall und widersprach damit Abschnitt 6.)
- **AK9 (Kern).** Verdrängt ist genau jeder Block, den `validateBlocks` an derselben Stelle mit `.overlapsEvent` ablehnen würde: Für einen Tag „nachher“ und einen Block B gilt „B in `displacedBlocks`“ ⇔ „ein `PlanBlock` mit den Zeiten von B wird mit `.overlapsEvent` abgelehnt“.

**Fristen**

- **AK10 (Kern).** Given eine Frist Freitag 12:00, 7 h 30 offener Aufwand, 8 h 15 freie Zeit bis dahin. When ein Entwurf 40 Minuten freie Strecke nimmt und 50 Minuten eines Blocks dieser Frist überschneidet. Then ist die Frist nach G3 gefährdet mit Bedarf 8 h 20, frei 7 h 35, Fehlbetrag 45 min (Zahlen aus TP1).
- **AK11 (Kern).** Given derselbe Stand. When der Entwurf nach Freitag 12:00 liegt. Then ist keine Frist gefährdet.
- **AK12 (Kern).** Eine Frist, die schon ohne den Entwurf Bedarf > Frei hat, steht in `alreadyAtRisk` und nicht in `deadlineRisks`.

**Alternativen**

- **AK13 (Kern).** Jede gezeigte Alternative hat keine neu gefährdete Frist, keinen verdrängten Block und eine kleinere Rangzahl als der Entwurf.
- **AK14 (Kern).** Es werden höchstens zwei gezeigt; sie liegen an verschiedenen Tagen oder mindestens 60 Minuten auseinander; keine liegt in der Vergangenheit.
- **AK15 (Kern).** Given der Stand aus TP1. Then wird der Platz Donnerstag 10:30 (nächster freier Platz am selben Tag) geprüft und verworfen, weil die Frist gefährdet bliebe (55 min fehlen), und die Alternativen sind Freitag 13:30 und Montag 13:30.
- **AK16 (Kern).** Hat der Entwurf keine Folgen, ist die Liste leer und es wurde kein Kandidat geprüft.
- **AK17 (App).** When eine Alternative gewählt wird. Then ändern sich Beginn und Ende des Entwurfs, die Dauer bleibt, das Ergebnis wird neu gerechnet, und kein Schreibaufruf findet statt.

**Bestätigen, Fehler, Neuprüfung**

- **AK18 (App).** Given eine Vorschau. When zwischen Vorschau und „Termin eintragen“ ein Termin im Kalender hinzukommt, der das Ergebnis ändert. Then wird nicht geschrieben, der Zustand ist wieder „Vorschau“ mit dem neuen Ergebnis und dem Hinweis auf die Änderung.
- **AK19 (App).** Given ein Store, dessen `createEvent` wirft. When bestätigt wird. Then zeigt das Modell den Fehlertext, der Zustand ist „Vorschau“, und `draft` sowie `travel` sind unverändert.
- **AK20 (App).** Zwei schnelle Aufrufe von `confirmAccept()` führen zu genau einem `createEvent`.
- **AK21 (App).** Nach dem Übernehmen entfernt „Rückgängig“ genau den angelegten Termin (ein `deleteEvent`), und `planning.days` gleicht dem Stand vor dem Übernehmen.

**Randfälle**

- **AK22 (Kern).** Ganztägiger Entwurf: `before == after` für jeden Tag, keine Folgen, keine Alternativen.
- **AK23 (Kern).** Entwurf 23:00–01:00: zwei Tage im Ergebnis; die Summe der Minuten des Entwurfs über beide Tage ist 120.
- **AK24 (Kern).** Am 28.03.2027 und am 31.10.2027 (Zeitzone Europe/Berlin) stimmen AK5 und AK9; ein Kandidat „gleiche Uhrzeit“ hat an jedem Tag dieselbe Wanduhrzeit.
- **AK25 (App).** Bei `calendarAccessState` ungleich `.fullAccess` ist der Zustand „nicht verfügbar“; es wird nichts gelesen und nichts geschrieben.
- **AK26 (App).** Ort gesetzt, Weg nicht im Speicher: Das Ergebnis trägt den Vermerk „ohne Fahrzeit“; mit Handeingabe 20 min enthält `after.capacityInput.travelIntervals` einen Block von 20 Minuten vor dem Entwurf.

**Bedienung**

- **AK27 (UI).** „Verwerfen“ und „Übernehmen …“ liegen in verschiedenen Leisten (oben, unten); der Bestätigungsschritt ist ein eigenes Blatt mit den Knöpfen „Termin eintragen“ beziehungsweise „Trotzdem eintragen“ und „Zurück zur Probe“.
- **AK28 (UI).** `performAccessibilityAudit` besteht für TP1, TP2 und die Zustände aus TP3 in Hell und Dunkel sowie in der größten Bedienungshilfen-Schriftgröße (ohne neue Einträge in der Ausnahmeliste).
- **AK29 (UI).** Mit VoiceOver-Reihenfolge: Die erste Überschrift nach der Eingabe ist der Ergebnis-Satz; der Entwurfsblock trägt „Entwurf“ und „nicht im Kalender“ im Text.
- **AK30 (messbar, Annahme zu prüfen).** Eine Probe über 21 Tage rechnet auf dem Testgerät in unter 300 ms; die Eingabe bleibt währenddessen bedienbar. Wird der Wert verfehlt, ist die Rechnung der Alternativen zu verzögern, nicht die der Folgen.

Die drei Fälle des Zeitraums (Abschnitt 6) haben keine eigene Nummer; ihre Tests stehen im Umsetzungsplan bei `probeCoverage` (S1) und beim Modell (S2).

---

## 12. Betroffene Bereiche im Code

| Datei | Änderung |
|---|---|
| `Packages/TagwerkCore/Sources/TagwerkCore/EventProbe.swift`, `EventProbeAlternatives.swift` | neu: Typen, `probeCoverage`, `probeImpact`; in der zweiten Datei `probeCandidates` und `probeAlternatives` |
| `Packages/TagwerkCore/Sources/TagwerkCore/AIPlanning.swift` | interne Fassung von `isLate` mit drei Werten (E3); sonst unverändert |
| `Packages/TagwerkCore/Tests/TagwerkCoreTests/EventProbeCoverageTests.swift`, `EventProbeTests.swift`, `EventProbeDeadlineTests.swift`, `EventProbeAlternativesTests.swift`, `EventProbeFixtures.swift` | neu: Zeitraum, AK5, AK8–AK16, AK22–AK24 |
| `Tagwerk/Planning/PlanningModel.swift` | `dayPlans` und `dayPlansAndState` bekommen `hypothetical` und `extraTravelOverrides` (E1); Anker-Funktion (E2) |
| `Tagwerk/Planning/PlanningModel+Probe.swift` | neu: `probeDays`, Abbildung `DayPlan → ProbeDay` |
| `Tagwerk/Planning/EventProbeModel.swift` | neu: Zustände und Übergänge |
| `Tagwerk/Planning/EventProbeSheet.swift`, `ProbeTimeline.swift`, `ProbeResultViews.swift`, `ProbeConfirmSheet.swift`, `ProbeAlternativesViews.swift`, `EventProbeText.swift` | neu: TP1–TP3 und ihre Texte |
| `Tagwerk/Planning/PlanView.swift` | „＋“ wird Menü (EP1); Kapsel „Termin eingetragen“ |
| `Tagwerk/Planning/EventEditSheet.swift` | Feld „Ort“ (TP-E12a); Knopf „Folgen prüfen“ (EP2) |
| `Tagwerk/AI/AIPlanner.swift` | ruft die verschobene Anker-Funktion auf (E2) |
| `Tagwerk/Common/AccessibilityID.swift`, `Tagwerk/Common/TextTones.swift`, `Design/Colors.xcassets`, `Tagwerk/App/UITestMode.swift` | Kennungen; Farbe und Textton des Entwurfs (TP-E9a); Startargument für UI-Tests |
| `Tagwerk/Localizable.xcstrings`, `scripts/translations/en.json` | Texte Deutsch und Englisch |
| `TagwerkTests/Fakes/FakeCalendarStore.swift` | Schreibprotokoll und einstellbarer Fehler bei `createEvent` |
| `TagwerkTests/EventProbePipelineTests.swift`, `EventProbeModelTests.swift`, `EventProbeTextTests.swift`, `EventProbeAlternativesModelTests.swift`; `TagwerkUITests/EventProbeUITests.swift`, `EventProbeAlternativesUITests.swift` | neu |

Nicht berührt: `Capacity.swift`, `ImportantDeadline.swift`, `PlanSuggestion.swift`, `SuggestionStore`, `TimelineCanvas.swift`, `TravelTimeService.swift`, Sicherung, Widgets, `AI/AppTools.swift`.

## 13. Strangschnitt (entschieden)

| Strang | Branch | Inhalt | Hängt ab von |
|---|---|---|---|
| S1 Kern | `feat/event-probe-core` | `EventProbe.swift` mit `probeCoverage` und `probeImpact`, E3, Tests AK5, AK8–AK12, AK22–AK24 | – |
| S2 Modell | `feat/event-probe-model` | E1, E2, `probeDays`, `EventProbeModel` ohne Alternativen, Tests AK1–AK3, AK6, AK7, AK18–AK21, AK25, AK26; Laufzeit messen (AK30) | S1 |
| S3 Oberfläche | `feat/event-probe-ui` | `EventProbeSheet` (TP1, Bestätigung aus TP2, Zustände aus TP3), EP1, EP2, Feld „Ort“, Kapsel, Texte, UI-Tests AK4, AK27–AK29 | S2 |
| S4 Alternativen | `feat/event-probe-alternatives` | `probeCandidates`, `probeAlternatives`, Prüfung im Modell, Abschnitt „Alternativen“ und Vergleichsansicht der Oberfläche, Tests AK13–AK17 | S2; parallel zu S3, der Einbau in das Blatt nach S3 |

S1 läuft vollständig im Package (Tests auf macOS, kein Simulator). S3 und S4 berühren verschiedene Dateien bis auf `EventProbeSheet.swift` und `EventProbeModel.swift`; S4 liefert seinen Abschnitt als eigene Ansicht und baut ihn erst ein, wenn S3 gemergt ist. Gegenüber dem ersten Entwurf ist E3 von S2 nach S1 gewandert (Präzisierung 2). Tasks, Tests und Reihenfolge stehen im Umsetzungsplan.

## 14. Risiken und offene Punkte

1. **Obergrenze von 21 Tagen.** Sie greift bei jedem Entwurf, der mehr als 7 Tage entfernt liegt. In Fall B fehlen Fristen nach dem 21. Tag; in Fall C fehlt G3 ganz. Die Probe sagt beides. Wie oft das im Gebrauch stört, ist nicht bekannt und zeigt sich erst am Gerät.
2. **Laufzeit** der doppelten Pipeline über 21 Tage ist nicht gemessen (AK30). Ausweg laut AK30: Alternativen verzögern. Zweiter Hebel: das Ergebnis „vorher“ behalten, solange sich der Kalender nicht ändert.
3. **Probe-ID:** Die ID des gedachten Termins läuft durch `markedIDs`, `markedEvents`, `resolveLinks`, `travelChoices`. Sie darf keine gespeicherte Marke treffen und nicht als Vorkommen einer Serie gelesen werden. Test in S2.
4. **G3 ist eine notwendige Bedingung.** Die Probe kann eine Frist für haltbar erklären, die es wegen der 4-Stunden-Regel oder wegen anderer Aufgaben nicht ist. Der Hilfetext sagt das (TP-E4a).
5. **Zuordnung der Aufgaben ohne Block** (welche „nicht mehr passt“) ist eine Setzung; nur die Summe stammt aus `capacity`.
6. **`freeGaps` zählt Kurzstrecken mit** (Befund 7); die freie Zeit bis zu einer Frist ist dadurch leicht zu hoch.
7. **Fahrzeit nur aus bekannten Wegen:** Für neue Orte rechnet die Probe ohne Fahrzeit, bis die Person Minuten einträgt (TP-E7a). Das kann die Folgen unterschätzen; der Vermerk steht sichtbar im Ergebnis.
8. **Zusammenführungsregeln** („künftig immer“, `mergeRules`) können den gedachten Termin wie einen echten mit einer Kopie zusammenführen. Das ist richtig, bekommt aber einen eigenen Test (S2).
9. **Mockups** sind Skizzen. Farben, Abstände und die Lesbarkeit in großen Schriftgrößen sind nicht am Gerät geprüft; der Kontrast des Blaugrüns ist zu messen (TP-E9a).
10. **Zahlen der Mockups** (TP1, TP2) sind von Hand nach Abschnitt 6 gerechnet. Für diese Spec nachgerechnet und bestätigt sind die Werte des Donnerstags aus TP1: frei vorher 4 h 35 von 7 h 05, mit Entwurf 3 h 45 von 5 h 25, 50 überschnittene Minuten, Ausweichplatz 9:55–11:55, freie Zeit bis zur Frist minus 40 Minuten, Fehlbetrag 45 Minuten (AK10) und der verworfene Platz 10:30 mit 55 fehlenden Minuten (AK15). Nicht nachgerechnet sind die beiden Alternativen (Freitag, Montag): Sie hängen von Tagen ab, die das Mockup nicht ausschreibt; der Umsetzungsplan legt diese Tage für den Test fest. Ein Lauf der App fehlt.

---

## 15. Entscheidungen im Einzelnen (TP-E1 bis TP-E12)

Gewählt ist überall Option a. Die anderen Optionen stehen zur Nachvollziehbarkeit dabei.

| Nr. | Frage | Entschieden (a) | Nicht gewählt | Begründung |
|---|---|---|---|---|
| TP-E1 | Welche Einstiege im MVP? | „＋“-Menü und Knopf „Folgen prüfen“ im Termin-Formular | b) nur „＋“-Menü · c) wie a, dazu langes Drücken in der Tagesansicht | Das Formular zeigt heute schon „überschneidet …“; dort ist die Frage am nächsten. c kostet Arbeit an `TimelineCanvas`. |
| TP-E2 | Welche Zahl ist „frei nachher“, wenn Blöcke verdrängt werden? | Zahl aus `capacity` und darunter „davon X für verdrängte Blöcke nötig“ | b) bereinigte Zahl (frei minus verdrängte Minuten) als Hauptzahl | stimmt nach dem Übernehmen mit der Kapazitätskarte überein; b wäre eine zweite Kapazitätszahl. |
| TP-E3 | Aufgaben ohne Block: Namen nennen? | Summe aus `capacity` plus die Aufgaben vom Ende der Tagesliste, die nicht mehr passen | b) nur die Summe · c) kleinste Aufgaben zuerst als „passt nicht“ | nachvollziehbar („in der Reihenfolge deiner Liste“). |
| TP-E4 | Wie streng ist „Frist gefährdet“ (G3)? | nur die sichere Aussage (Bedarf > freie Zeit), mit Hilfetext | b) zusätzlich die 4-Stunden-Regel je Aufgabe und Tag · c) zusätzlich Warnstufe „knapp“ unter 60 min Luft | b braucht eine Zuteilung je Tag und gehört in eine eigene Runde. |
| TP-E5 | Alternativen, wenn der Entwurf ohne Folgen passt? | keine | b) trotzdem zwei („auch möglich“) | Alternativen sollen Folgen verringern; ohne Folgen sind sie Lärm. |
| TP-E6 | Weniger als zwei Alternativen, Suchweite | zeigen, was es gibt; 7 Tage, auf Wunsch 14 | b) mit dem „am wenigsten störenden“ Platz auffüllen · c) gleich 14 Tage | nie einen Platz mit Folgen als Alternative ausgeben. |
| TP-E7 | Fahrzeit des Entwurfs | nur bekannte Wege (gelesen) und Handeingabe, keine neue Abfrage | b) neue Abfrage bei Apple Maps, Ergebnis nur im Speicher | Bei b verließe der Ort eines Termins, den es nie geben wird, das Gerät. |
| TP-E8 | Verdrängte Blöcke nach dem Übernehmen | nichts automatisch; die Probe nennt Ausweichplätze | b) Knopf „Blöcke neu planen“ nach dem Übernehmen · c) Ausweichplätze gleich als Vorschläge ablegen | c vermischt die Probe mit `SuggestionStore`; b bleibt ein möglicher Folgeschritt. |
| TP-E9 | Aussehen des Entwurfs | eigenes Blaugrün, gestrichelt, schraffiert, Marke „Entwurf“ | b) Farbe des Zielkalenders, gestrichelt · c) grau, gestrichelt | Lila ist für KI vergeben, Kalenderfarben sähen nach echtem Termin aus. Kontrast ist am Gerät zu prüfen. |
| TP-E10 | „Rückgängig“ nach dem Übernehmen | ja, Kapsel wie überall | b) nein, die Bestätigung genügt | geringer Aufwand, gleiche Erwartung wie im Rest der App. |
| TP-E11 | Entwurf merken, wenn das Blatt zugeht? | nein | b) letzten Entwurf bis zum App-Ende im Speicher halten | nur so ist „Verwerfen hinterlässt keine Spuren“ ohne Ausnahme wahr. |
| TP-E12 | Feld „Ort“ auch im Formular „Neuer Termin“? | ja, in derselben Runde | b) später; Ort nur in der Probe | Sonst kann ein Termin mit Ort nur über die Probe entstehen, und EP2 verliert den Ort beim Zurückgehen. |

Ebenfalls entschieden: der Zeitraum (mit der Obergrenze von 21 Tagen statt 42) und die Rangzahl, beide in Abschnitt 6.
