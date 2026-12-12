# Deterministischer Tagesplaner mit Anspruchsstufen – Implementation Plan

> **For agentic workers:** Strang für Strang, Task für Task, jeweils mit TDD (erst der Test, dann der Code), kleine Commits. Schritte als Checkbox (`- [ ]`). Umsetzer: Sonnet; Review durch die Hauptsitzung. Höchstens zwei Umsetzungsagenten gleichzeitig.

> **Status:** Stand 12.12.2026. **Freigegeben.** Der Besitzer hat am 12.12.2026 alle Empfehlungen DT1a, DT2b, DT3a–DT13a angenommen. Nichts ist gebaut, nichts im Simulator oder am Gerät geprüft. Code-Stand der Befunde: `79eaaee1`. Die Erwartungswerte der Abnahmetests stammen aus einem Prototyp des Algorithmus (Anhang A), nicht aus Swift-Code.

**Goal:** Ein Knopf „Tag planen“ berechnet ohne KI und ohne Netz einen Vorschlag für den angezeigten Tag. Der Vorschlag erscheint als Vorschau, wird erst durch „Anwenden“ in den Kalender geschrieben und lässt sich zurücknehmen. Aufgaben tragen einen Anspruch (niedrig, mittel, hoch); der Planer hält Zeiten und Fristen hart ein und bevorzugt Abwechslung als weiche Regel. Dieselbe Prüfung im Code bewertet auch die Ergebnisse des bestehenden KI-Planers.

**Architecture:** Der Algorithmus liegt als reine Funktion `planDay` in `TagwerkCore`, neben der bestehenden Prüfung (`validate`). `PlanValidator.assess` ruft die bestehende harte Prüfung auf und ergänzt Warnungen und Kosten. Die App speichert Einstufungen in `TaskLoadRecord` (Schlüssel `TaskID.key`) und greift nur über `TaskLoadStore` darauf zu. `DayPlanner` (App, `@Observable`) ist der einzige Einstieg, baut die Eingabe aus `PlanningModel` und legt das Ergebnis als `SuggestionBatch` mit `origin = rules` ab; Anzeige, Übernahme und erneute Prüfung nutzen die bestehende Vorschlagsstrecke. Ein angewendeter Plan hinterlässt einen `AppliedDayPlanRecord` für das dauerhafte Rückgängig.

**Tech Stack:** Swift 6, SwiftUI (iOS 27), SwiftData, EventKit über `RemindersKit`, Swift Testing, XCUITest (`performAccessibilityAudit`), String Catalogs (Deutsch als Quellsprache, Englisch).

**Spec:** `docs/superpowers/specs/2026-12-12-deterministischer-tagesplaner-design.md` (Befunde B1–B18, Konflikte W1–W11, Algorithmus in Abschnitt 5). Mockups: `docs/superpowers/mockups/2026-12-12-tagesplaner-*.html`. Formvorlage: `2026-12-12-finance-module.md`.

**Nicht in diesem Plan:** Wochen- und Monatsplanung nach Regeln, Zerlegen langer Aufgaben am Tag (DT5b), Umstellen bestehender Blöcke (DT9b, DT9c), Tageszeit-Vorlieben, Anspruch je Kalender, Auslöser über Assistent, Siri oder Widget (DT12b), Angleichen von „In den nächsten freien Block“ an den neuen Rang (Entwurf R9).

## Entscheidungen (am 12.12.2026 vom Besitzer angenommen: alle Empfehlungen)

| Kürzel | Empfehlung | Wo im Plan | Folge einer anderen Wahl |
|---|---|---|---|
| DT1a | Feld heißt „Anspruch“ | S2 | nur Texte |
| DT2b | unbekannt ist neutral; Standard je Liste | S1 (Regel), S2 (Listenstandard) | DT2a: Task 2.3 schrumpft, Task 2.5 ohne Listenabschnitt |
| DT3a | Kandidaten sind Aufgaben des Tages ohne Block | S3 Task 3.2 | DT3b: `makePlanInput` ohne `only`; Prüfung der weichen Lastregel wird relevant (Entwurf Abschnitt 9) |
| DT4a | „Tag planen“ (Regeln), „Mit KI planen“ (KI) | S3 Task 3.3 | DT4b, DT4c: nur Leiste und Texte |
| DT5a | ein Block je Aufgabe und Tag | S1 | DT5b: eigener Strang, Prüfregel `duplicate` lockern |
| DT6a | Erholung als freie Zeit und optionaler Bewegungsblock | S1 (Erholung), S5 (Bewegungsblock) | DT6b: S5 entfällt |
| DT7a | Bewegungsblock nur, wenn Platz bleibt | S5 Task 5.1 | DT7b: Klasse des Blocks im Rang ändern, AT‑10c statt AT‑10b |
| DT8a | Rückgängig dauerhaft, entfernt nur unveränderte Blöcke | S3 Task 3.4 | DT8b: `AppliedDayPlanRecord` entfällt, Kapsel wie bei der KI |
| DT9a | bestehende Blöcke sind fest | S1, S3 | DT9b: eigener Strang |
| DT10a | KI: Warnungen zeigen, in die vorhandene Wiederholung aufnehmen | S4 Task 4.3 | DT10b: zweiter Aufruf; DT10c: lokales Umordnen |
| DT11a | KI-Einstufung aus; Knopf und Beigabe zum KI-Lauf | S4 Task 4.5 | DT11c: Task 4.5 entfällt |
| DT12a | kein weiterer Auslöser | S3 Task 3.7 | DT12b: eigenes Werkzeug, Wächtertest anpassen |
| DT13a | Abwechslung leicht, Fokuslänge 90, Erholung aus | S1 Task 1.2 | nur Standardwerte |

## Annahmen (gesetzt, gekennzeichnet)

| Nr. | Annahme | Begründung |
|---|---|---|
| A1 | Geplant wird der in „Planen › Tag“ angezeigte Tag. An vergangenen und freien Tagen gibt es den Knopf nicht. | Bedingung der Kapazitätskarte heute: `Tagwerk/Planning/DayView.swift:277`. |
| A2 | Kandidat ist jede nicht erledigte Aufgabe, die dem Tag zugewiesen, an ihm fällig oder überfällig ist, an diesem Tag noch keinen Block hat und deren Rest größer 0 ist. Wiederkehrende Erinnerungen mit eigenem Aufwandsmodell bleiben außen vor. | DT3a; Ausschluss wie beim KI-Planer (`Core/AIPlanning.swift:271`, `excluding`). |
| A3 | Die Dauer eines Blocks ist max(15, min(Tagesanteil, Rest)), ohne Schätzung die Standarddauer. | Gleiche Formel wie `Tagwerk/AI/AIPlanner.swift:201`. |
| A4 | Startzeiten liegen auf einem Raster von 5 Minuten; Dauern werden nicht gerundet. | Lücken beginnen nach Puffern oft auf :10 oder :40; ein Raster von 15 Minuten würde Lücken verschwenden. |
| A5 | Termine, Mittagspause und freie Zeit ab p Minuten beenden eine Belastungsstrecke; p ist die Erholungsdauer, sonst 15. | Entwurf 5.5; Setzung. |
| A6 | Der Anspruch eines bestehenden Blocks ist der aufgelöste Anspruch seiner Aufgabe; ohne zuordenbare Aufgabe unbekannt. | B11. |
| A7 | Die Einstufung liegt lokal je `TaskID.key` und wird nie in GitHub oder Erinnerungen geschrieben. | Muster `ReminderEstimateRecord` (`Tagwerk/Planning/DayAssignment.swift:75–84`). |
| A8 | Für denselben Tag gibt es höchstens einen offenen Vorschlagsstapel, gleich welcher Herkunft. Ein neuer ersetzt den alten. | Bestehendes Verhalten von `SuggestionStore.replace(with:)` (`Tagwerk/AI/PlanSuggestion.swift:140`). |
| A9 | In UI-Tests gibt es den Planertag nur mit dem Startargument `-TagwerkUITestPlannerDay`; es legt die sechs Aufgaben und zwei Termine der Mockups an und stellt die Uhr auf 08:30. | Bestehende Tests sehen keine neuen Aufgaben; Muster `-TagwerkUITestReadingPlan` (`Tagwerk/App/UITestMode.swift`). |
| A10 | Die Übernahme eines Regelvorschlags nutzt `AIPlanner.accept`, `acceptAll` und `dismiss` unverändert. | Kein Modellaufruf in diesen Pfaden erkennbar (`Tagwerk/AI/AIPlanner.swift:253–316`); **nicht verifiziert**, erster Schritt in S3. |

## Global Constraints

- **Tests nur über `scripts/ci-remote-test.py`** (`AGENTS.md`): kein lokales `xcodebuild`, kein Aufruf von `app/test-all.sh`, kein eigener Simulator, keine fremden Prozesse beenden. Getestet wird der gepushte Commit.
- **Texte:** Deutsch im Quelltext, Englisch im Katalog. Jeder Task trägt seine Zeichenketten selbst ein (`scripts/sync-strings.sh`, `scripts/translations/en.json`, `scripts/apply-translations.py`; Prüfung mit `scripts/sync-strings.sh --check` und `scripts/check-strings.py --require-english`).
- **Code:** Bezeichner, Kommentare und Protokolltexte englisch. Reine Regeln in `TagwerkCore` ohne Uhr, Zufall, Gebietsschema, Ein- und Ausgabe.
- **Zahlen an einer Stelle:** Gewichte, Raster, Grenze der vollständigen Suche und Schwellen stehen in `DayPlannerRules` und `DayPlannerConstants`, nirgends sonst.
- **Schema:** Neue Attribute optional oder mit Standardwert (`Tagwerk/Planning/DayAssignment.swift:6`); neue Modelle in `ModelContainerFactory` und entweder in der Sicherung oder in `BackupCoverage.excluded`.
- **Kein Auslöser außer dem Knopf:** Kein Task darf `DayPlanner.propose` aus `onAppear`, `onChange`, `task`, Benachrichtigungen, Hintergrundaufgaben, Intents, Widgets oder `AppTools` aufrufen.
- **Farben:** nur vorhandene Textfarben (`.purpleText`, `.orangeText`, `.secondaryText`); Prüfung mit `scripts/check-colors.py`.
- **Auffällige Fehler** werden behoben, auch wenn sie vorher bestanden (hier: B9, B13).

## Review Focus

1. Ruft irgendetwas außer der Planungsleiste `propose` auf? (Wächtertest, Suche im Diff.)
2. Schreibt die Vorschau wirklich nichts? (`FakeCalendarStore` ohne Aufrufe, `PlanStore` unverändert.)
3. Ist `planDay` frei von `Date()`, `Calendar.current`, `Locale`, `UUID()`, `Dictionary`-Reihenfolge und `localizedStandardCompare`?
4. Stimmen die Erwartungswerte der Abnahmetests mit den Tabellen dieses Plans überein, ohne dass die Tabellen an den Code angepasst wurden?
5. Besteht jedes Planergebnis die bestehende harte Prüfung (AT‑13)?
6. Bleiben gesperrte Termine und bestehende Blöcke nach Anwenden und Rückgängig bitgleich?
7. Entfernt Rückgängig nur unveränderte Blöcke, und stellt es die Tageszuweisungen wieder her?
8. Sendet der Planer ohne Opt-in nichts an die KI, auch nicht im Fehlerfall?
9. Sind Warnungen nie blockierend und immer als Text vorhanden?

## Ausgangslage

Die Befunde mit Datei und Zeile stehen im Entwurf, Abschnitt 3 (B1–B18). Für die Umsetzung zusätzlich wichtig:

| Stelle | Bedeutung |
|---|---|
| `Tagwerk/Planning/DayView.swift:267–284` | `CapacityCard`: hier kommt die neue Leiste über `AIPlanBar(scope: .day)`. |
| `Tagwerk/Planning/AIPlanBar.swift:44–48` | Ohne KI-Anmeldung zeigt die KI-Leiste nur einen Hinweis; die neue Leiste muss davon unabhängig sein. |
| `Tagwerk/Planning/AIPlanBar.swift:194–200` | `planTitle`: Beschriftung „Tag planen“ des KI-Knopfs (DT4). |
| `Tagwerk/Editor/TaskEditorView.swift:118–125` | Priorität und Schätzung im Editor; darunter die Zeile „Anspruch“. |
| `Tagwerk/Settings/PlanningSettingsSection.swift:13–33` | Abschnitt „Planung“ der Einstellungen. |
| `Tagwerk/Planning/SuggestionViews.swift:100`, `:197`, `:225`, `:337` | Darstellung von Vorschlägen im Raster, Knöpfe, Zeile, Detail. |
| `Tagwerk/App/UITestMode.swift` | Startargumente, darunter `-TagwerkUITestNow` und `-TagwerkUITestReadOnlyCalendar <Titel>` für gesperrte Termine. |
| `TagwerkTests/AIPlannerTests.swift:10–70` | Testaufbau mit `FakePlanResponder`, festem „jetzt“ (Mittwoch, 18.11.2026). |
| `TagwerkTests/ConsentFollowUpTextTests.swift:19–48` | Muster für einen Test, der Quelltext liest. |
| `Packages/TagwerkCore/Tests/TagwerkCoreTests/PlanInputDayDaylightSavingTests.swift` | Muster für Tests am Tag der Zeitumstellung. |

## Abnahmetests

**Gemeinsamer Ausgangspunkt, sofern nicht anders angegeben:** Mittwoch, 18.11.2026 · jetzt 08:30 · Arbeitszeit 09:00–18:00 · Mittagspause 12:00–13:00 · Puffer 10 min · Standarddauer 30 min · Abwechslung leicht · Fokuslänge 90 min · Erholung aus · kein Bewegungsblock · alle Aufgaben lokal, dem Tag zugewiesen, ohne Fälligkeit. Kennzahlen: Ü = überzogene Viertelstunden, R = Rangumkehrungen, K = Kosten (Entwurf 5.5, 5.6). Gründe und Warnungen als Codes aus Entwurf 5.9 und 5.10.

Die Tests AT‑01 bis AT‑13 und AT‑23 prüfen die reine Funktion (`DayPlannerAcceptanceTests`, TagwerkCore). AT‑14 bis AT‑22 prüfen den Ablauf in der App (`DayPlannerFlowTests`, `AIPlannerLoadTests`).

### AT‑01 Fokusblöcke

| Aufgabe | Schlüssel | Dauer | Anspruch | Priorität |
|---|---|---|---|---|
| Konzept schreiben | `local:a` | 60 | hoch | P2 |
| Code-Review | `local:b` | 60 | hoch | P2 |
| E-Mails | `local:c` | 30 | niedrig | P3 |
| Präsentation | `local:d` | 90 | hoch | P3 |
| Ablage | `local:e` | 30 | niedrig | P4 |

Rang: a, b, c, d, e.

| Erwartung | Block | Grund |
|---|---|---|
| 09:00–10:00 | Konzept schreiben | `firstFit` |
| 10:00–10:30 | E-Mails | `alternation` |
| 10:30–11:30 | Code-Review | `alternation` |
| 11:30–12:00 | Ablage | `firstFit` |
| 13:00–14:30 | Präsentation | `firstFit` |

Ü 0 · R 2 · K 2 · keine Warnung · kein Überlauf.

**AT‑01b, Abwechslung aus:** 09:00 Konzept · 10:00 Code-Review · 11:00 E-Mails · 11:30 Ablage · 13:00 Präsentation; K 1; keine Warnung, obwohl Konzept und Code-Review 120 min am Stück ergeben.

### AT‑02 Enge Frist

Jetzt 10:00. Gesperrter Termin 10:00–10:30.

| Aufgabe | Schlüssel | Dauer | Anspruch | Priorität | Fälligkeit |
|---|---|---|---|---|---|
| Abgabe | `local:a` | 60 | hoch | P3 | heute 12:00 |
| Bericht | `local:b` | 60 | hoch | P1 | – |
| Rückruf | `local:c` | 15 | niedrig | P2 | – |

Rang: a (Frist mit Uhrzeit), b, c. Lücken: 10:40–12:00, 13:00–18:00.

| Erwartung | Block | Grund |
|---|---|---|
| 10:40–11:40 | Abgabe | `deadline` |
| 11:40–11:55 | Rückruf | `firstFit` |
| 13:00–14:00 | Bericht | `firstFit`, Zusatz „frühere Lücken kürzer als 60 min“ |

Ü 0 · R 1 · K 1. Die Abgabe steht trotz P3 vor dem Bericht mit P1.

**AT‑02b, Frist nicht zu halten:** Termin 10:00–11:00, sonst gleich. Erwartung: 11:10–11:25 Rückruf · 13:00–14:00 Bericht · Überlauf: Abgabe mit `deadlineUnreachable` („davor höchstens 50 min am Stück frei“). Die Abgabe wird nicht nach 12:00 eingeplant.

### AT‑03 Gesperrte externe Termine

Termin 10:00–11:30 in einem schreibgeschützten Kalender; Einladung 15:30–16:30.

| Aufgabe | Schlüssel | Dauer | Anspruch | Priorität |
|---|---|---|---|---|
| Protokoll | `local:a` | 60 | mittel | P2 |
| Entwurf | `local:b` | 90 | hoch | P2 |
| Post | `local:c` | 30 | niedrig | P3 |

Lücken: 09:00–09:50, 11:40–12:00, 13:00–15:20, 16:40–18:00.

| Erwartung | Block | Grund |
|---|---|---|
| 09:00–09:30 | Post | `firstFit` |
| 13:00–14:30 | Entwurf | `firstFit`, Zusatz „frühere Lücken kürzer als 90 min“ |
| 16:40–17:40 | Protokoll | `madeRoom` |

Ü 0 · R 3 · K 3 · kein Überlauf. Kein Block berührt einen Termin oder dessen Puffer. Die reine Rangfolge hätte das Protokoll auf 13:00 gelegt und den Entwurf nicht mehr untergebracht. In der App (AT‑16) sind beide Termine nach Anwenden und Rückgängig unverändert.

### AT‑04 Überlauf

Jetzt 15:00. Termin 16:00–17:00. Lücken: 15:00–15:50, 17:10–18:00.

| Aufgabe | Schlüssel | Dauer | Anspruch | Priorität |
|---|---|---|---|---|
| Angebot | `local:a` | 45 | hoch | P1 |
| Folien | `local:b` | 45 | mittel | P2 |
| Ablage | `local:c` | 30 | niedrig | P3 |
| Recherche | `local:d` | 60 | mittel | P3 |

| Erwartung | Block | Grund |
|---|---|---|
| 15:00–15:45 | Angebot | `firstFit` |
| 17:10–17:55 | Folien | `firstFit` |

Überlauf: Ablage `takenByHigherRank` · Recherche `noGapLargeEnough` (braucht 60 min, längste Lücke 50 min) · Summe 90 min. K 0. Ein Plan, der statt der Folien die Ablage unterbrächte, verliert im ersten Vergleichsschritt.

### AT‑05 Unbekannter Anspruch

| Aufgabe | Schlüssel | Dauer | Anspruch | Priorität |
|---|---|---|---|---|
| Einkauf planen | `local:a` | 30 | – | P2 |
| Gutachten lesen | `local:b` | 60 | – | P2 |
| Formular | `local:c` | 30 | – | P3 |

Erwartung für aus, leicht und stark identisch: 09:00–09:30 Einkauf · 09:30–10:30 Gutachten · 10:30–11:00 Formular; alle `firstFit`; Ü 0 · R 0 · K 0; einzige Warnung `unratedShare` (3 von 3).

**AT‑05b, unbekannt entlastet nicht:** Gutachten 60 hoch P2 (`local:a`) · Einkauf 30 ohne Angabe P2 (`local:b`) · Vertrag 60 hoch P2 (`local:c`) · Ablage 30 niedrig P3 (`local:d`). Erwartung: 09:00–10:00 Gutachten · 10:00–10:30 Einkauf · 10:30–11:00 Ablage (`alternation`) · 11:00–12:00 Vertrag (`alternation`); Ü 0 · R 1 · K 1. Die Rangfolge ergäbe Gutachten, Einkauf, Vertrag am Stück mit einer Last von 120 min.

### AT‑06 Gleichstand

| Aufgabe | Schlüssel | Dauer | Anspruch | Priorität |
|---|---|---|---|---|
| Aufgabe 1 | `local:1` | 60 | hoch | P2 |
| Aufgabe 2 | `local:2` | 60 | hoch | P2 |
| Aufgabe 3 | `local:3` | 30 | niedrig | P3 |

Aufgabe 1 und 2 sind in allen Rangmerkmalen gleich; der Schlüssel entscheidet. Erwartung: 09:00–10:00 Aufgabe 1 · 10:00–10:30 Aufgabe 3 · 10:30–11:30 Aufgabe 2; K 1. Es gibt genau einen zweiten Plan mit gleichen Kosten (Aufgabe 2 um 13:00); er verliert im dritten Vergleichsschritt, weil Aufgabe 2 dort später beginnt.

**AT‑06b:** drei gleiche Aufgaben zu 30 min, niedrig, P2 → 09:00 `local:1` · 09:30 `local:2` · 10:00 `local:3`. Eingabelisten in allen sechs Reihenfolgen liefern dasselbe.

### AT‑07 Erholung

Erholung 15 min. Analyse 60 hoch P2 (`local:a`), Kapitel 60 hoch P2 (`local:b`).

| Erwartung | Block | Grund |
|---|---|---|
| 09:00–10:00 | Analyse | `firstFit` |
| 10:15–11:15 | Kapitel | `pauseBefore` |

Ü 0 · K 0. Die Viertelstunde bleibt frei; es entsteht kein Kalendereintrag.

**AT‑07a, innerhalb der Fokuslänge:** beide Aufgaben je 45 min → 09:00–09:45 und 09:45–10:30, ohne Pause, ohne Warnung.

**AT‑07b, keine andere Lücke:** zusätzlich Termine 11:10–12:00 und 13:00–18:00 (einzige Lücke 09:00–11:00). Erwartung: 09:00–10:00 Analyse · 10:00–11:00 Kapitel; Ü 2 · K 4; Warnung `strainStretch` mit Ursache `noAlternative` (120 min, Fokuslänge 90 min). Beide Aufgaben werden eingeplant.

### AT‑08 Bestehender Block bleibt

Bestehender Tagwerk-Block 09:00–10:30, Aufgabe mit Anspruch hoch. Kalkulation 60 hoch P2 (`local:a`), Telefonat 30 niedrig P3 (`local:b`). Lücken: 10:40–12:00, 13:00–18:00.

| Erwartung | Block | Grund |
|---|---|---|
| 10:40–11:10 | Telefonat | `alternation` |
| 13:00–14:00 | Kalkulation | `alternation` |

Ü 0 · R 1 · K 1. Der bestehende Block ist unverändert. Die Rangfolge hätte die Kalkulation auf 10:40 gelegt (Strecke 150 min, Ü 4).

### AT‑09 Leicht gegen stark

| Aufgabe | Schlüssel | Dauer | Anspruch | Priorität |
|---|---|---|---|---|
| A | `local:a` | 60 | hoch | P1 |
| B | `local:b` | 45 | hoch | P1 |
| C | `local:c` | 30 | – | P2 |
| D | `local:d` | 30 | – | P2 |
| E | `local:e` | 30 | niedrig | P3 |

| Abwechslung | Erwartung | Ü | R | K | Warnung |
|---|---|---|---|---|---|
| leicht | 09:00 A · 10:00 B · 10:45 C · 11:15 D · 13:00 E | 1 | 0 | 2 | `strainStretch`, Ursache `rankKept` (105 min) |
| stark | 09:00 A · 10:00 E · 10:30 B · 11:15 C · 13:00 D | 0 | 3 | 3 | – |

Bei „stark“ haben drei Pläne die Kosten 3 (B um 10:30, um 11:00 oder um 13:00). Es gewinnt der Plan, in dem B am frühesten beginnt (dritter Vergleichsschritt).

### AT‑10 Bewegungsblock

Bewegungsblock 30 min, Zeitfenster 15:00–17:00. Studie 90 hoch P2 (`local:a`), Auswertung 60 hoch P2 (`local:b`), Abstimmung 60 mittel P3 (`local:c`).

| Erwartung | Block | Grund |
|---|---|---|
| 09:00–10:30 | Studie | `firstFit` |
| 13:00–14:00 | Auswertung | `alternation` |
| 14:00–15:00 | Abstimmung | `alternation` |
| 15:00–15:30 | Bewegung | `recovery` |

Ü 0 · R 0 · K 0.

**AT‑10b, voller Tag (DT7a):** Eingabe wie AT‑04, dazu Bewegungsblock 30 min, Zeitfenster 15:00–18:00. Erwartung wie AT‑04; der Bewegungsblock steht im Überlauf, Warnung `recoveryNotPlaced`.

**AT‑10c, nur bei DT7b:** 15:00–15:30 Bewegung · 17:10–17:55 Angebot · Überlauf Folien, Ablage, Recherche.

### AT‑11 Determinismus

Für jede Eingabe aus AT‑01 bis AT‑10: (1) 100 Aufrufe liefern ein gleiches Ergebnis (`==` auf `DayPlanProposal`); (2) 20 fest vorgegebene Umordnungen der Aufgabenliste und der Terminliste liefern dasselbe Ergebnis; (3) Titel mit Umlauten, Groß- und Kleinschreibung oder vertauschte Titel ändern nichts, weil der Titel nicht in den Rang eingeht; (4) der Aufruf verwendet weder Uhr noch Gebietsschema (durch die Signatur gegeben; zusätzlich Quelltextprüfung auf `Date(`, `Calendar.current`, `Locale`, `UUID(`, `localizedStandardCompare` in den Planerdateien).

### AT‑12 Mehr als sieben Aufgaben

Zehn Aufgaben `local:t00` bis `local:t09`, je 45 min, P2; t00–t04 hoch, t05–t09 niedrig.

| Erwartung | Block |
|---|---|
| 09:00–09:45 | t00 |
| 09:45–10:30 | t01 |
| 10:30–11:15 | t05 |
| 11:15–12:00 | t02 |
| 13:00–13:45 | t03 |
| 13:45–14:30 | t04 |
| 14:30–15:15 | t06 |
| 15:15–16:00 | t07 |
| 16:00–16:45 | t08 |
| 16:45–17:30 | t09 |

Ü 0 · R 3 · K 3. Die Rangfolge allein hätte Ü 6 (K 12).

**AT‑12b:** zehn Aufgaben je 30 min, abwechselnd hoch und niedrig → Rangfolge unverändert ab 09:00 im 30-Minuten-Takt, Mittagspause ausgespart, K 0.

**AT‑12c, Vergleich der Suchverfahren:** acht Aufgaben je 45 min, P2, Anspruch hoch, hoch, hoch, mittel, niedrig, –, hoch, niedrig. Verbesserungssuche und vollständige Suche (Grenze im Test auf 8 gesetzt) liefern denselben Plan: 09:00 t0 · 09:45 t1 · 10:30 t4 · 11:15 t2 · 13:00 t3 · 13:45 t5 · 14:30 t6 · 15:15 t7; K 2. Der Test hält fest, dass die Verbesserungssuche nie besser sein kann als die vollständige; Gleichheit ist hier beobachtet, nicht allgemein gegeben.

### AT‑13 Selbstprüfung

Für 200 Tage aus einem Generator mit festem Startwert (1 bis 12 Aufgaben, 0 bis 6 Termine, wechselnde Arbeitszeiten und Fristen): Das Planergebnis, überführt in `DayPlanOutput`, erzeugt in `validate(_:input:)` keinen Verstoß; kein Block liegt in einem Termin, dessen Puffer, der Mittagspause, außerhalb der Arbeitszeit oder nach einer Frist.

### AT‑14 Nur per Knopfdruck

Planertag der Mockups (AT‑16). Schritte: `reload()` · Aktivieren der App (Aufruf wie in `TagwerkApp.swift:104–117`) · Aufgabe anlegen, ändern, abschließen · Termin hinzufügen · Einstellung „Abwechslung“ ändern · Anspruch einer Aufgabe ändern. Erwartung nach jedem Schritt: Laufzähler des Planers 0, kein Stapel mit `origin = rules`, kein neuer Block im `FakeCalendarStore`. Nach `propose` mit einem Tipp-Wert: Zähler 1.

### AT‑15 Vorschau schreibt nichts

Nach `propose` für den Planertag: ein Stapel mit `origin = rules`, 5 Vorschläge, 1 Aufgabe im Überlauf, 1 Warnung · `FakeCalendarStore` ohne Schreibaufruf · Tageszuweisungen unverändert · kein `AppliedDayPlanRecord`. Nach „Verwerfen“: kein Stapel, weiterhin kein Schreibaufruf.

### AT‑16 Anwenden und Rückgängig

Planertag: gesperrter Termin „Team-Jour-fixe“ 10:00–10:30 (schreibgeschützter Kalender), eigener Termin „Zahnarzt“ 16:00–17:00.

| Aufgabe | Schlüssel | Dauer | Anspruch | Priorität | Fälligkeit |
|---|---|---|---|---|---|
| Angebot Müller prüfen | `local:1` | 60 | hoch | P1 | heute 12:00 |
| Konzept Onboarding | `local:2` | 90 | hoch | P2 | – |
| Code-Review PR 412 | `local:3` | 60 | hoch | P2 | – |
| E-Mails beantworten | `local:4` | 30 | niedrig | P3 | – |
| Quartalsbericht lesen | `local:5` | 120 | hoch | P3 | – |
| Reisekosten einreichen | `local:6` | 30 | – | P3 | – |

Lücken: 09:00–09:50, 10:40–12:00, 13:00–15:50, 17:10–18:00.

| Erwartung nach „Anwenden“ | Block | Grund |
|---|---|---|
| 09:00–09:30 | E-Mails beantworten | `firstFit` |
| 10:40–11:40 | Angebot Müller prüfen | `deadline` |
| 13:00–14:30 | Konzept Onboarding | `firstFit` |
| 14:30–15:30 | Code-Review PR 412 | `firstFit` |
| 17:10–17:40 | Reisekosten einreichen | `firstFit` |

Überlauf: Quartalsbericht lesen (`takenByHigherRank`, 120 min) · Warnung `strainStretch`, Ursache `noAlternative` (Konzept und Code-Review, 150 min) · Ü 4 · R 3 · K 11.

Nach „Anwenden“: genau diese 5 Blöcke im Plan-Kalender, beide Termine unverändert, ein `AppliedDayPlanRecord` mit 5 Einträgen, kein Stapel mehr. Nach „Rückgängig“: 0 Blöcke des Plans, Tageszuweisungen wie vor dem Anwenden, kein `AppliedDayPlanRecord`, beide Termine unverändert, Laufzähler weiterhin 1.

### AT‑17 Manuelles Verschieben ohne Neuplanung

Nach AT‑16 „Anwenden“: `moveBlock` verschiebt „Reisekosten einreichen“ auf 09:30–10:00 (bis an den gesperrten Termin, ohne Puffer). Erwartung: Laufzähler 1 · die anderen vier Blöcke zeit- und kennungsgleich · kein Stapel, keine Warnung · die Rückgängig-Zeile nennt „1 Block von Hand geändert“.

### AT‑18 Rückgängig nach manueller Änderung

Fortsetzung von AT‑17: „Rückgängig“. Erwartung: vier Blöcke gelöscht · „Reisekosten einreichen“ 09:30–10:00 bleibt, ebenso seine Tageszuweisung · Meldung „1 geänderter Block bleibt“ · kein `AppliedDayPlanRecord`.

### AT‑19 Ohne Netz, ohne KI

KI nicht angemeldet; ein `FakePlanResponder`, der jeden Aufruf zählt. Vorschau, Anwenden, Rückgängig für den Planertag. Erwartung: Ergebnis wie AT‑16 · Zähler des Antwortgebers 0 · kein Netzaufruf über die Testattrappe der KI-Schicht. Zusätzlich: Mit ausgeschalteter KI-Einstufung enthält die Eingabe keine KI-Schätzung, auch wenn Datensätze mit Quelle KI gespeichert sind.

### AT‑20 Veraltete Vorschau

Nach `propose` für den Planertag kommt ein Termin 13:00–13:30 hinzu, dann `reload()`. Erwartung: Laufzähler 1, Vorschläge unverändert. „Anwenden“: vier Blöcke geschrieben (E-Mails, Angebot, Code-Review, Reisekosten) · „Konzept Onboarding“ nicht geschrieben, im Ergebnis mit `failedOnApply` genannt · der neue Termin unverändert.

### AT‑21 Einzelne Platzierung ablehnen

In der Vorschau des Planertags wird „Code-Review PR 412“ abgelehnt. Erwartung: vier Vorschläge mit unveränderten Zeiten (09:00, 10:40, 13:00, 17:10) · Überlauf: Quartalsbericht und Code-Review (`rejectedByUser`) · die Warnung `strainStretch` entfällt · Laufzähler 1. Danach „Neu berechnen“: Laufzähler 2 · 09:00 E-Mails · 10:40 Angebot · 13:00 Konzept · 14:30 Reisekosten · Überlauf Quartalsbericht und Code-Review.

### AT‑22 KI-Plan durch dieselbe Prüfung

Planertag; der `FakePlanResponder` liefert: Konzept 10:00–11:30 · Code-Review 13:00–14:00 · Quartalsbericht 14:00–16:00 · E-Mails 17:10–17:40; „Angebot Müller prüfen“ (P1, Frist 12:00) fehlt in der Antwort. Erwartung: Konzept verworfen (`overlapsEvent`) · Quartalsbericht verworfen (`overlapsEvent`, Zahnarzt mit Puffer) · Code-Review und E-Mails als Vorschläge · P1-Ergänzung legt das Angebot auf 10:40–11:40 (vor der Frist; die Ergänzung besteht die Prüfung). Variante mit belegtem Vormittag (zusätzlicher Termin 10:40–12:00): Die Ergänzung fände erst 14:10–15:10, also nach der Frist, und entfällt; das Angebot steht unter „Nicht eingeplant“. Zusatzfall: Antwort mit Konzept 13:00–14:30 und Code-Review 14:30–15:30 → beide Vorschläge bleiben, Warnung `strainStretch` am Stapel.

### AT‑23 Zeitumstellung

Planungstag Sonntag, 25.10.2026 (Ende der Sommerzeit), Arbeitszeit 09:00–13:00 ausdrücklich gesetzt, eine Aufgabe 60 min. Erwartung: Block 09:00–10:00 Ortszeit; die Prüfung meldet keinen Verstoß.

## Tests und CI

| Kürzel | Befehl | Wann |
|---|---|---|
| `FAST` | `scripts/ci-remote-test.py PlanUITests --fast yes` | S1 nach jedem Task: Paket- und App-Unit-Tests, dazu `PlanUITests` (260 s) als kurze UI-Auswahl. |
| `S2-NEU` | `scripts/ci-remote-test.py TaskLoadUITests --fast yes` | S2 nach jedem Task mit Oberfläche. |
| `S2-BESTAND` | `scripts/ci-remote-test.py BackupUITests SettingsNavigationUITests TaskFlowUITests` | S2 am Ende (Sicherung, Einstellungen, Editor). |
| `S3-NEU` | `scripts/ci-remote-test.py DayPlannerUITests --fast yes` | S3 nach jedem Task. |
| `S3-BESTAND` | `scripts/ci-remote-test.py PlanUITests UndoCapsuleUITests DayGridDragUITests PlanOverlapUITests PlanHeaderLayoutUITests` | S3 nach Task 3.3 (Leiste, Beschriftung des KI-Knopfs) und am Ende. |
| `S3-AUDIT` | `scripts/ci-remote-test.py AccessibilityAuditDayPlannerUITests AccessibilityAuditDayPlannerLargeTextUITests` | S3 am Ende. |
| `S4-NEU` | `scripts/ci-remote-test.py PlanUITests AssistantCardUITests --fast yes` | S4 nach jedem Task (die Logik liegt in Unit-Tests). |
| `S5-NEU` | `scripts/ci-remote-test.py DayPlannerUITests SettingsNavigationUITests --fast yes` | S5 nach jedem Task. |
| `WACKEL` | `scripts/ci-remote-test.py DayPlannerUITests/testFall --repeat 8` | nur, wenn ein neuer UI-Test einmal rot war; Ursache beheben, nicht neu starten. |

Pull Requests prüft die CI vollständig; ein eigener voller Lauf vor dem PR ist nicht nötig. Neue UI-Testklassen bekommen einen Eintrag in `app/TagwerkUITests/ui-test-durations.txt`; akzeptierte Audit-Befunde nur mit Beleg in `AuditAllowlist.swift`.

### Neue Testklassen

| Klasse | Ort | Inhalt |
|---|---|---|
| `CognitiveLoadTests` | TagwerkCoreTests | Auflösung der Quelle (manuell vor Liste vor KI), KI nur bei Opt-in |
| `PlanStrainTests` | TagwerkCoreTests | Strecken, Last, Ü; Termin, Mittag, freie Zeit, niedrig beenden; unbekannt durchlässig |
| `DayPlannerRankTests` | TagwerkCoreTests | Klassen, Frist, Priorität, Schlüssel; Titel ohne Einfluss |
| `DayPlannerAcceptanceTests` | TagwerkCoreTests | AT‑01 bis AT‑13, AT‑23 |
| `PlanValidatorTests` | TagwerkCoreTests | harte Verstöße blockieren, weiche warnen; Kosten gleich denen des Planers |
| `TaskLoadStoreTests` | TagwerkTests | Setzen, Löschen, manuell überschreibt KI, Bereinigen |
| `DayPlannerFlowTests` | TagwerkTests | AT‑14 bis AT‑21 |
| `DayPlannerTriggerGuardTests` | TagwerkTests | Quelltextwächter (Aufrufstellen von `propose`) |
| `AIPlannerLoadTests` | TagwerkTests | AT‑22, Daten für das Modell, Auftragstext, KI-Einstufung nur nach Opt-in |
| `DayPlannerUITests` | TagwerkUITests | siehe S3 Task 3.7 |
| `TaskLoadUITests` | TagwerkUITests | Einstufung im Editor, Quelle sichtbar, Listenstandard |
| `AccessibilityAuditDayPlannerUITests`, `…LargeTextUITests` | TagwerkUITests | Audit der fünf Ansichten, hell, dunkel, große Schrift |

## Stränge

### S1 Regeln und Prüfung (`feat/day-planner-core`)

Nur `app/Packages/TagwerkCore`. Keine Oberfläche, kein SwiftData.

**Task 1.1 Anspruch und Quelle**
- [ ] Test `CognitiveLoadTests`: manuell schlägt Listenstandard schlägt KI; KI zählt nur mit Opt-in; nichts ergibt `nil`.
- [ ] `Sources/TagwerkCore/CognitiveLoad.swift`: `CognitiveLoad`, `CognitiveLoadSource`, `RatedLoad`, `resolveLoad(manual:listDefault:ai:aiEnabled:)`.
- [ ] `FAST`, Commit.

**Task 1.2 Regeln**
- [ ] Test: Standardwerte (leicht, 90, 0, Bewegungsblock aus); Gewichte 0, 2, 6; JSON ohne Felder ergibt die Standardwerte; unbekannte Felder werden ignoriert.
- [ ] `Sources/TagwerkCore/DayPlannerRules.swift`: `DayPlannerRules` (Codable), `Variety`, `MovementRule`, `DayPlannerConstants` (Raster 5, Mindestblock 15, Grenze 7).
- [ ] `FAST`, Commit.

**Task 1.3 Strecken und Kosten**
- [ ] Test `PlanStrainTests` mit Tabelle:

| Test | Eingabe | Erwartung |
|---|---|---|
| zwei hohe am Stück | 09:00–10:00 hoch, 10:00–11:00 hoch, F 90 | eine Strecke, Last 120, Ü 2 |
| innerhalb F | 09:00–09:45 hoch, 09:45–10:30 hoch | Last 90, Ü 0 |
| niedrig trennt | hoch 60, niedrig 30, hoch 60 direkt hintereinander | zwei Strecken, Ü 0 |
| unbekannt trennt nicht | hoch 60, unbekannt 30, hoch 60 | eine Strecke, Last 120, Ü 2 |
| mittel zählt halb | hoch 60, mittel 60 | Last 90, Ü 0 |
| freie Zeit trennt | hoch 60, 15 min frei, hoch 60, E aus | zwei Strecken |
| kurze freie Zeit trennt nicht | hoch 60, 10 min frei, hoch 60 | eine Strecke, Ü 2 |
| Erholung bestimmt die Schwelle | hoch 60, 15 min frei, hoch 60, E 20 | eine Strecke, Ü 2 |
| Termin trennt | hoch 60, Termin, hoch 60 | zwei Strecken |
| Mittag trennt | hoch bis 12:00, hoch ab 13:00 | zwei Strecken |
| angefangene Viertelstunde | Last 91 | Ü 1 |

- [ ] `Sources/TagwerkCore/PlanStrain.swift`: `strainStretches`, `PlanCost`.
- [ ] `FAST`, Commit.

**Task 1.4 Rang und Korrektur B13**
- [ ] Test `DayPlannerRankTests`: Frist mit Uhrzeit zuerst; überfällig vor heute fällig vor übrigen; Priorität; Fälligkeitstag; Schlüssel im Bytevergleich (`local:10` vor `local:2`); verstrichene Frist zählt nicht als Klasse 0.
- [ ] Test in `AIPlanningTests`: zwei Aufgaben mit gleichem Titel und sonst gleichen Merkmalen stehen in `makePlanInput` in der Reihenfolge ihrer Schlüssel, unabhängig von der Eingabereihenfolge.
- [ ] `Sources/TagwerkCore/DayPlannerRank.swift`; in `AIPlanning.swift` (`:404`) nach dem Titelvergleich ein letzter Vergleich über `id.key`.
- [ ] `FAST`, Commit.

**Task 1.5 Dekodierer**
- [ ] Tests: Variante D legt in die erste passende Lücke; Aufrunden auf das Raster (Lücke ab 10:38 → Start 10:40); Frist begrenzt das Ende; Variante E wählt den Start mit dem kleinsten Zuwachs von Ü; Erholungsstart nur, wenn der Vorgänger weniger als E vor der Lücke endet; keine Lücke ergibt Überlauf.
- [ ] `Sources/TagwerkCore/DayPlanner.swift`: `DayPlanRequest`, `FixedBlock`, `decode`.
- [ ] `FAST`, Commit.

**Task 1.6 Suche und Vergleich**
- [ ] `DayPlannerAcceptanceTests`: AT‑01 bis AT‑12 mit den Tabellen dieses Plans, erst rot.
- [ ] `planDay`: vollständige Suche bis 7, Verbesserungssuche ab 8, Vergleich nach Entwurf 5.6.
- [ ] `FAST`, Commit.

**Task 1.7 Begründungen, Warnungen, Überlauf**
- [ ] Tests: Gründe und Warnungen wie in den AT-Tabellen; Ursache `noAlternative` gegen `rankKept` (AT‑07b gegen AT‑09 leicht); `notExhaustive` ab 8 Kandidaten; `unratedShare` ab der Hälfte; bei „aus“ keine Streckenwarnung.
- [ ] `DayPlanProposal` mit `placements`, `leftOver`, `warnings`, `cost`; Texte entstehen in der App, das Paket liefert nur Codes und Zahlen.
- [ ] `FAST`, Commit.

**Task 1.8 `PlanValidator` und Selbstprüfung**
- [ ] `PlanValidatorTests`: je harter Regel ein Fall (blockiert, nicht in `accepted`); weiche Fälle bleiben in `accepted` und erzeugen Warnungen; Kosten gleich `planDay.cost` für dasselbe Ergebnis.
- [ ] AT‑13.
- [ ] `Sources/TagwerkCore/PlanValidator.swift`: `assess` ruft `validate(_:input:)` auf und ergänzt Strecken; Überführung `DayPlanProposal` → `DayPlanOutput`.
- [ ] `FAST`, Commit.

**Task 1.9 Laufzeit und Zeitumstellung**
- [ ] AT‑23.
- [ ] Laufzeittest: 25 Kandidaten, 10 Termine; Ergebnis innerhalb einer im Test festgelegten Grenze auf dem CI-Rechner (Startwert 2 s, nach der ersten Messung anpassen und begründen). Wird die Grenze verfehlt: höchstens 8 Durchgänge der Verbesserungssuche; AT‑12 neu rechnen und die Tabelle mit Begründung ändern.
- [ ] `FAST`, Commit.

### S2 Einstufung, Speicher, Einstellungen (`feat/task-load-rating`)

Setzt S1 Task 1.1 und 1.2 voraus.

**Task 2.1 Datensatz und Speicher**
- [ ] `TaskLoadStoreTests`: setzen, lesen, löschen; manuell überschreibt KI; KI überschreibt manuell nicht; Bereinigen entfernt Datensätze verschwundener Aufgaben.
- [ ] `Tagwerk/Planning/TaskLoadRecord.swift`, `Tagwerk/Planning/TaskLoadStore.swift`; Eintrag in `Tagwerk/Persistence/ModelContainerFactory.swift`; Bereinigung neben `PlanStore.prune`.
- [ ] `scripts/ci-remote-test.py BackupUITests --fast yes`, Commit.

**Task 2.2 Sicherung**
- [ ] `BackupTests`: Hin und zurück mit Einstufungen; alte Sicherung ohne die Sammlung lädt; `BackupCoverage` kennt beide neuen Modelle.
- [ ] `Tagwerk/Backup/BackupDTOs.swift` (`TaskLoadBackup`, Sammlung mit `decodeIfPresent`, `modelNames`, Laden, Löschen); `Tagwerk/Backup/BackupCoverage.swift` (`AppliedDayPlanRecord` ausgeschlossen, sobald S3 es anlegt).
- [ ] Prüfpunkt: Liest die vorige App-Version eine Sicherung mit der neuen Sammlung? Am Code der Dekodierung belegen und im PR notieren.
- [ ] Commit.

**Task 2.3 Einstellungen im Modell**
- [ ] Tests: Standardregeln ohne gespeicherte Daten; Speichern und Laden; Listenstandard je `TaskContainer`-Kennung; Sicherung enthält das Feld.
- [ ] `Tagwerk/Persistence/AppSettings.swift`: `dayPlannerSettingsData: Data?` mit Zugriff `dayPlannerRules`, `loadDefaults`; `BackupDTOs.swift` an den drei Stellen der Einstellungen.
- [ ] Commit.

**Task 2.4 Einstufung im Editor und im Kontextmenü**
- [ ] `TaskLoadUITests`: Editor zeigt „Anspruch“ mit vier Werten; nach Auswahl „Hoch“ steht „von dir gesetzt“; „Keine Angabe“ entfernt den Wert; eine Aufgabe in einer Liste mit Standard zeigt „Standard der Liste …“.
- [ ] `Tagwerk/Editor/TaskEditorView.swift` (nach `:125`): Zeile „Anspruch“, Quelle als Fußzeile; bei Bedienungshilfen-Schriftgrößen Menü statt Segmentleiste. `Tagwerk/Tasks/TaskContextMenu.swift`: Untermenü „Anspruch“.
- [ ] Texte, `S2-NEU`, Commit.

**Task 2.5 Einstellungen in der Oberfläche**
- [ ] UI-Test: Abschnitt „Tagesplaner“ erreichbar, Abwechslung und Fokuslänge änderbar, Werte bleiben nach Neustart; Suche in den Einstellungen findet „Tagesplaner“ (`SettingsSearchIndexTests`).
- [ ] `Tagwerk/Settings/DayPlannerSettingsSection.swift`, eingehängt in `PlanningSettingsSection.swift`; Fußzeile „Der Tagesplaner rechnet nur, wenn du auf ‚Tag planen‘ tippst.“
- [ ] Texte, `S2-NEU`, `S2-BESTAND`, Commit.

### S3 Planer, Vorschau, Anwenden, Rückgängig (`feat/day-planner-preview`)

Setzt S1 und S2 voraus.

**Task 3.0 Beleg für A10**
- [ ] Test: Ein von Hand gebauter Stapel wird mit `acceptAll` übernommen, während die KI nicht angemeldet ist und der Antwortgeber jeden Aufruf als Fehler wertet. Schlägt das fehl, wird die Übernahme zuerst in einen eigenen Typ `SuggestionApplier` ausgelagert (eigener Commit, ohne Verhaltensänderung, bestehende `AIPlannerTests` bleiben grün).

**Task 3.1 Herkunft am Stapel**
- [ ] Tests: `origin` wird gespeichert; alte Nutzlast ohne Feld liest `ai`; `PlanSuggestion` trägt Grundcode und Anspruch; Warnungen am Stapel.
- [ ] `Tagwerk/AI/PlanSuggestion.swift`.
- [ ] Commit.

**Task 3.2 `DayPlanner` und Eingabe**
- [ ] `DayPlannerFlowTests`: AT‑14, AT‑15, AT‑19.
- [ ] `Tagwerk/Planning/DayPlanner.swift`: `propose(day:trigger:)` mit `UserTap`; Kandidaten nach A2; feste Blöcke mit Anspruch aus `DayPlan.blocks` (`Tagwerk/Planning/PlanningModel.swift:56–86`); Rechnung außerhalb des Hauptthreads; Laufzähler nur für Tests sichtbar; Eintrag in `AppEnvironment`.
- [ ] `S3-NEU`, Commit.

**Task 3.3 Leiste und Vorschau**
- [ ] `DayPlannerUITests.testNothingIsPlannedWithoutTap`, `testPreviewShowsReasonsWarningsAndOverflow`.
- [ ] `Tagwerk/Planning/DayPlanBar.swift` in `CapacityCard` (`DayView.swift:278`), sichtbar auch ohne KI-Anmeldung; KI-Knopf für den Tag heißt „Mit KI planen“ (`AIPlanBar.swift:194–200`, DT4a); Vorschaukopf, Warnzeile, Überlauf-Blatt; Vorschlagsblöcke mit Herkunft `rules` ohne Funkeln-Symbol; Detailblatt mit Grund; keine Gesprächsfunktionen für `rules`.
- [ ] Texte, `S3-NEU`, `S3-BESTAND`, Commit.

**Task 3.4 Anwenden und dauerhaftes Rückgängig**
- [ ] AT‑16, AT‑18, AT‑20.
- [ ] `Tagwerk/Planning/AppliedDayPlanRecord.swift` (Schema, von der Sicherung ausgeschlossen); `DayPlanner.apply`, `DayPlanner.undo`; Rückgängig-Zeile in `CapacityCard`; Abgleich „unverändert“ über Aufgabe, Start und Dauer; Entfernen des Stands am Tagesende beim nächsten `reload()` (reines Aufräumen, keine Planung).
- [ ] `DayPlannerUITests.testApplyThenUndoRestoresDay`.
- [ ] `S3-NEU`, Commit.

**Task 3.5 Ablehnen, Verschieben, Neu berechnen**
- [ ] AT‑21.
- [ ] Ablehnen über die bestehende Funktion, Aufgabe mit `rejectedByUser` im Überlauf; Warnungen aus `PlanValidator.assess` über den aktuellen Stand; Knopf „Neu berechnen“ nur nach Ablehnen, Verschieben oder geänderten Daten; festgehaltene Vorschläge als feste Blöcke.
- [ ] `DayPlannerUITests.testRejectSinglePlacement`, `S3-NEU`, Commit.

**Task 3.6 Manuelles Bearbeiten**
- [ ] AT‑17.
- [ ] Markierung „von Hand geändert“ am Block bis zum Tagesende (Vergleich mit dem Rückgängig-Stand); Text der Rückgängig-Zeile.
- [ ] `DayPlannerUITests.testManualMoveDoesNotReplan` (Block ziehen wie in `DayGridDragUITests`), `S3-NEU`, Commit.

**Task 3.7 Wächter, Demo-Daten, Audit**
- [ ] `DayPlannerTriggerGuardTests`: `propose(day:` kommt in den App-Quellen nur in `Planning/DayPlanBar.swift` und in der Definition vor; in `AI/AppTools*.swift`, `Notifications/BackgroundRefresh.swift` und den Intent- und Widget-Zielen gar nicht.
- [ ] `Tagwerk/App/UITestMode.swift`, `Tagwerk/App/DemoData.swift`: `-TagwerkUITestPlannerDay` (A9), gesperrter Termin über `-TagwerkUITestReadOnlyCalendar`.
- [ ] `DayPlannerUITests.testLockedEventStays`; `AccessibilityAuditDayPlannerUITests` und `…LargeTextUITests` über Tag vorher, Vorschau, Detailblatt, angewendeten Tag, Editor, Einstellungen; Einträge in `ui-test-durations.txt`.
- [ ] `S3-NEU`, `S3-BESTAND`, `S3-AUDIT`, Commit.

### S4 KI-Planer (`feat/ai-planner-load-rules`)

Setzt S1, S2 und S3 Task 3.1 voraus.

**Task 4.1 Anspruch in der Eingabe**
- [ ] Tests: `modelJSON()` enthält `load` nur für bekannte Werte; ohne Einstufungen ist die Ausgabe zeichengleich zu heute.
- [ ] `Core/AIPlanning.swift` (`PlanInputTask`, `modelJSON`); `Tagwerk/AI/AIPlanner.swift` (`makeInput`, `:716–752`).
- [ ] `S4-NEU`, Commit.

**Task 4.2 Regeln im Auftrag**
- [ ] Test: Der Auftragstext enthält den Absatz zur Abwechslung mit den eingestellten Zahlen; bei „aus“ fehlt er; der Satz „Zeiten und Fristen gehen vor“ steht immer dabei.
- [ ] `Tagwerk/AI/AIPlanner.swift` (`instructions`, `:615–671`).
- [ ] Commit.

**Task 4.3 Bewertung und Wiederholung**
- [ ] AT‑22 (ohne P1-Teil).
- [ ] Nach `validate` (`:131`) `PlanValidator.assess`; Warnungen an den Stapel; die vorhandene Wiederholung (`:133–143`) nennt die Warnungen; Auswahl der besseren Antwort nach harten Verstößen, dann Kosten. Kein zusätzlicher Modellaufruf.
- [ ] `S4-NEU`, Commit.

**Task 4.4 P1-Ergänzung durch die Prüfung (B9)**
- [ ] AT‑22, P1-Teil: Ergänzung nach der Frist entfällt und steht unter „Nicht eingeplant“.
- [ ] `ensureFittingP1` (`:189–209`) lässt jede Ergänzung durch `validate` laufen.
- [ ] Commit.

**Task 4.5 Optionale KI-Einstufung**
- [ ] Tests: ohne Opt-in kein Aufruf und kein Feld im Schema; mit Opt-in und Tippen werden nur Aufgaben ohne manuellen Wert und ohne Listenstandard gesendet; Ergebnis mit Quelle KI gespeichert; manueller Wert bleibt; ohne Netz Fehlermeldung, keine Änderung; ausgeschaltet gehen gespeicherte Schätzungen nicht in die Auflösung ein.
- [ ] Schalter in den Einstellungen (nur mit Anmeldung sichtbar); Knopf „Anspruch schätzen“ in Vorschau und Einstellungen; Feld `loads` im Ausgabeschema des Tagesplans analog `estimates` (`Core/AIPlanning.swift:531–562`, `Tagwerk/AI/AIPlanner.swift:574–586`).
- [ ] Prüfpunkt Datenschutz: Liste der gesendeten Felder gegen `modelJSON()` belegen; Einwilligungstext prüfen und, falls nötig, ergänzen.
- [ ] Texte, `S4-NEU`, Commit.

### S5 Bewegungsblock (`feat/day-planner-recovery`)

Setzt S3 voraus. Entfällt bei DT6b.

**Task 5.1 Regel im Planer**
- [ ] AT‑10, AT‑10b (bei DT7b AT‑10c).
- [ ] `DayPlanRequest` nimmt den Bewegungsblock als zusätzlichen Kandidaten mit Zeitfenster; nur an den gewählten Wochentagen; nicht, wenn am Tag schon ein Eintrag `tagwerk://recovery/…` liegt.
- [ ] `FAST`, Commit.

**Task 5.2 Kalendereintrag**
- [ ] Tests: Anwenden schreibt einen Eintrag im Plan-Kalender mit `tagwerk://recovery/<Tag>`; Rückgängig entfernt ihn; der Eintrag ist verschiebbar und zählt in der Kapazität als belegt.
- [ ] Prüfpunkt: Verhalten des Eintrags in `capacity(_:)` und im Zeitraster am Code belegen (im Entwurf als nicht verifiziert geführt).
- [ ] Commit.

**Task 5.3 Oberfläche**
- [ ] UI-Test: Schalter, Dauer, Zeitfenster, Wochentage; Vorschau zeigt den Bewegungsblock mit eigenem Symbol; ablehnbar wie jede Platzierung.
- [ ] `S5-NEU`, Commit.

## Reihenfolge und Parallelität

1. S1 allein (nur Paket, schnelle Tests).
2. S2.
3. S3 und S4 nebeneinander. S3 besitzt `PlanSuggestion.swift`, `AIPlanBar.swift`, `DayView.swift`; S4 besitzt `AIPlanner.swift` und `AIPlanning.swift`. S4 beginnt, sobald S3 Task 3.1 gemergt ist.
4. S5.

Je Strang ein Pull Request; vor dem Öffnen `TODO.md` abgleichen (in dieser Planungsrunde wurde nichts eingetragen).

## Gerätetests für den Besitzer

| Nr. | Schritt | Erwartung |
|---|---|---|
| G1 | App öffnen, „Planen › Tag“ ansehen, eine Minute warten | kein Vorschlag, keine neuen Blöcke |
| G2 | Aufgabe anlegen, Termin im Kalender anlegen, App wechseln und zurück | weiterhin kein Vorschlag |
| G3 | Im Flugmodus „Tag planen“ tippen | Vorschau erscheint sofort |
| G4 | Vorschau prüfen: Gründe, Warnung, Überlauf, gesperrter Termin | verständlich, Termin unberührt |
| G5 | Einen Vorschlag ablehnen | die anderen bleiben stehen |
| G6 | „Anwenden“ | Blöcke stehen im Kalender, auch in der Kalender-App |
| G7 | Einen Block von Hand verschieben | nichts wird neu berechnet; Markierung und Hinweis sichtbar |
| G8 | „Rückgängig“ | unveränderte Blöcke weg, der verschobene bleibt |
| G9 | App beenden und öffnen, während eine Vorschau offen ist | Vorschau noch da, nichts angewendet |
| G10 | Anspruch im Editor setzen, Listenstandard setzen | Quelle richtig angezeigt |
| G11 | Mit VoiceOver durch die Vorschau | jeder Block mit Zeit, Anspruch und Grund; Aktionen erreichbar |
| G12 | Größte Schrift | nichts abgeschnitten, Knöpfe untereinander |
| G13 | KI-Plan für denselben Tag | Warnungen zur Abwechslung sichtbar; harte Verstöße kommen nicht als Vorschlag |
| G14 | Drei echte Arbeitstage mit „leicht“ und einer mit „stark“ planen | Urteil des Besitzers, ob die Reihenfolge einleuchtet (Entwurf R1) |

## Risiken

Siehe Entwurf, Abschnitt 15 (R1–R11). Für die Umsetzung vorrangig: R8 (Übernahme ohne KI-Anmeldung, Task 3.0), R5 (Laufzeit, Task 1.9), R6 (Abgleich beim Rückgängig, Task 3.4), R4 (zwei Suchverfahren, AT‑12c).

## Offene Punkte

1. ~~Entscheidungen DT1–DT13~~ – am 12.12.2026 entschieden (alle Empfehlungen).
2. Ort des Listenstandards: im Abschnitt „Tagesplaner“ (so geplant) oder an der Liste selbst.
3. Soll „In den nächsten freien Block“ später denselben Rang und dieselbe Vorschau bekommen (Entwurf R9)?
4. Bezeichnung und Symbol des Regelknopfs, falls DT4a nicht gewählt wird.
5. GitHub-Issues und `TODO.md` wurden in dieser Runde nicht angelegt oder geändert.

## Anhang A: Referenzprototyp

Mit diesem Prototyp wurden alle Erwartungswerte der Abnahmetests berechnet. Er bildet Entwurf 5.3 bis 5.7 ab und ist kein Teil der App. Jedes Beispiel wurde zusätzlich mit 20 zufälligen Umordnungen der Eingabe gerechnet; das Ergebnis blieb gleich. Ein Aufruf: `plan([Task("local:a", 60, "hoch", 2), …], Day(now=510), Rules())`.

```python
"""Reference prototype of the deterministic day planner (design sections 5.3 to 5.7).

It only serves to compute the expected values of the acceptance tests; it is not part of the app.
All times are minutes since midnight. plan() returns (ranked, (key, placed, overflow, excess, inversions, blocks)).
"""
from dataclasses import dataclass, field
from itertools import permutations
from math import ceil

GRID = 5
MIN_BLOCK = 15
EXHAUSTIVE_LIMIT = 7
# Load weight in half units: hoch 1.0, mittel 0.5, unbekannt 0 (transparent), niedrig 0 (relief, ends a stretch).
BETA = {"hoch": 2, "mittel": 1, "unbekannt": 0, "niedrig": 0}
WEIGHT = {"aus": 0, "leicht": 2, "stark": 6}


@dataclass(frozen=True)
class Task:
    key: str
    minutes: int
    load: str = "unbekannt"
    priority: int = 9             # 1...5, 9 = none
    limit: int | None = None      # due or deadline with a time on the planning day
    overdue: bool = False
    due_today: bool = False       # due on the planning day without time, or latest start reached
    due_day: int = 99999          # ordinal of the due day, for the order only
    earliest: int | None = None   # only for the movement block
    movement: bool = False
    movement_first: bool = False  # variant DT7b: the movement block ranks right after timed deadlines

    @property
    def klass(self):
        if self.limit is not None and not self.movement:
            return 0
        if self.movement:
            return 1 if self.movement_first else 5
        if self.overdue:
            return 2
        if self.due_today:
            return 3
        return 4


@dataclass
class Day:
    work: tuple[int, int] = (540, 1080)
    lunch: tuple[int, int] | None = (720, 780)
    events: list[tuple[int, int]] = field(default_factory=list)       # never moved
    fixed: list[tuple[int, int, str]] = field(default_factory=list)   # existing Tagwerk blocks (start, end, load)
    buffer: int = 10
    now: int | None = None


@dataclass
class Rules:
    variety: str = "leicht"
    focus: int = 90
    pause: int = 0


def up(x, step=GRID):
    return ((x + step - 1) // step) * step


def free_gaps(day: Day):
    lo, hi = day.work
    start = max(lo, day.now if day.now is not None else lo)
    taken = [(a - day.buffer, b + day.buffer) for a, b in day.events]
    taken += [(a - day.buffer, b + day.buffer) for a, b, _ in day.fixed]
    if day.lunch:
        taken.append(day.lunch)
    gaps, cursor = [], start
    for a, b in sorted(taken):
        if a > cursor:
            gaps.append((cursor, min(a, hi)))
        cursor = max(cursor, b)
        if cursor >= hi:
            break
    if cursor < hi:
        gaps.append((cursor, hi))
    out = []
    for a, b in gaps:
        a = up(a)
        if b - a >= MIN_BLOCK:
            out.append((a, b))
    return out


def rank(tasks):
    return sorted(tasks, key=lambda t: (t.klass, t.limit if t.limit is not None else 10**6, t.priority, t.due_day, t.key))


def separation(rules):
    return rules.pause if rules.pause > 0 else 15


def breakers(day):
    out = list(day.events)
    if day.lunch:
        out.append(day.lunch)
    return out


def stretches(blocks, day, rules):
    """blocks: (start, end, load). Returns list of (members, load_minutes_times_two, excess_units)."""
    brk = breakers(day)
    p = separation(rules)
    runs, current, prev = [], [], None

    def close():
        nonlocal current
        if current:
            runs.append(current)
        current = []

    for b in sorted(blocks):
        s, e, load = b
        if load == "niedrig":
            close()
            prev = b
            continue
        if prev is not None and current:
            pe = prev[1]
            between = any(x < s and y > pe for x, y in brk)
            if (s - pe) >= p or between:
                close()
        current.append(b)
        prev = b
    close()
    out = []
    for r in runs:
        load2 = sum((e - s) * BETA[l] for s, e, l in r)
        out.append((r, load2, ceil(max(0, load2 - 2 * rules.focus) / 30)))
    return out


def excess(blocks, day, rules):
    return sum(u for _, _, u in stretches(blocks, day, rules))


def decode(order, day, rules, variant):
    free = free_gaps(day)
    placed = {}
    blocks = list(day.fixed)
    overflow = []
    for t in order:
        d = max(MIN_BLOCK, t.minutes)
        cands = set()
        for a, b in free:
            starts = [a]
            if t.earliest is not None:
                starts = [up(max(a, t.earliest))]
            if rules.pause > 0 and variant == "E":
                pred = [e for s, e, _ in blocks if e <= a and a - e < rules.pause]
                if pred:
                    starts.append(up(max(max(pred) + rules.pause, t.earliest or 0)))
            for s in starts:
                if a <= s and s + d <= b and (t.limit is None or s + d <= t.limit):
                    cands.add(s)
        if not cands:
            overflow.append(t.key)
            continue
        if variant == "D" or BETA[t.load] == 0:
            s = min(cands)
        else:
            base = excess(blocks, day, rules)
            s = min(cands, key=lambda c: (excess(blocks + [(c, c + d, t.load)], day, rules) - base, c))
        placed[t.key] = (s, s + d)
        blocks.append((s, s + d, t.load))
        new_free = []
        for a, b in free:
            if a <= s and s + d <= b:
                if s > a:
                    new_free.append((a, s))
                if b > s + d:
                    new_free.append((s + d, b))
            else:
                new_free.append((a, b))
        free = sorted(new_free)
    return placed, overflow, blocks


def evaluate(order, ranked, day, rules, variant):
    placed, overflow, blocks = decode(order, day, rules, variant)
    idx = {t.key: i for i, t in enumerate(ranked)}
    v = tuple(1 if t.key in overflow else 0 for t in ranked)
    units = excess(blocks, day, rules)
    by_time = sorted(placed, key=lambda k: placed[k][0])
    inv = sum(1 for i in range(len(by_time)) for j in range(i + 1, len(by_time)) if idx[by_time[i]] > idx[by_time[j]])
    k = WEIGHT[rules.variety] * units + inv
    # Start times in rank order; a task that is left over counts as "never". This makes the key a total order on plans.
    starts = tuple(placed[t.key][0] if t.key in placed else 10**6 for t in ranked)
    key = (v, k, starts)
    return key, placed, overflow, units, inv, blocks


def plan(tasks, day, rules):
    ranked = rank(tasks)
    variants = ["D"] + (["E"] if WEIGHT[rules.variety] > 0 else [])
    best = None
    if len(ranked) <= EXHAUSTIVE_LIMIT:
        for order in permutations(ranked):
            for m in variants:
                res = evaluate(order, ranked, day, rules, m)
                if best is None or res[0] < best[0]:
                    best = res
    else:
        for m in variants:
            order = list(ranked)
            cur = evaluate(order, ranked, day, rules, m)
            for _ in range(len(order)):
                improved = None
                for i in range(len(order)):
                    for j in range(len(order)):
                        if i == j:
                            continue
                        cand = order[:]
                        x = cand.pop(i)
                        cand.insert(j, x)
                        res = evaluate(cand, ranked, day, rules, m)
                        if res[0] < cur[0] and (improved is None or res[0] < improved[1][0]):
                            improved = (cand, res)
                if improved is None:
                    break
                order, cur = improved
            if best is None or cur[0] < best[0]:
                best = cur
    return ranked, best
```
