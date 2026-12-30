# Bible Study: Leseplan (#239) – Implementation Plan

> **For agentic workers:** Task für Task, jeweils mit TDD (erst der Test, dann der Code). Schritte als Checkbox (`- [ ]`). Umsetzer: Sonnet; Review durch die Hauptsitzung.

> **Status:** Stand 09.12.2026. Entwurf mit Voreinstellungen (Abschnitt „Entscheidungen“); der Nutzer hat noch nichts davon bestätigt. Nichts gebaut, nichts im Simulator oder am Gerät geprüft. Code-Stand der Befunde: `d9cccfef` (`main`). Alle Zeilenangaben wurden für diesen Plan im Quelltext nachgelesen. Die Beispielzahlen (Abschnitte, Enddaten) sind gegen `schlachter2000-verses.json` nachgerechnet.

> **Issue:** [#239](https://github.com/melvinmng/tagwerk/issues/239) „Bible Study: Leseplan“, in der Designrunde #188 (BS3) zurückgestellt. Der Pull Request nennt `Closes #239`.

**Goal:** Ein Leseplan teilt ein Buch der Bibel (ganz oder Kapitel von–bis) in feste Abschnitte, einen je Lesetag. Beim Start einer Sitzung steht der nächste Abschnitt schon in den Rädern des Startblatts. Eine abgeschlossene Sitzung, die an der Planstelle anschließt, schiebt den Plan weiter; in der Übersicht lässt sich ein Abschnitt auch von Hand als gelesen markieren oder wieder öffnen. Verpasste Tage holt niemand nach: Der Plan wartet, nennt den Rückstand und das voraussichtliche Ende und lässt sich ab heute neu verteilen. Pensum und Lesetage lassen sich ändern, der Plan lässt sich beenden und löschen. Er ist Teil der Sicherung.

**Architecture:** Die Regeln liegen als reine Wertetypen in `TagwerkCore` (`BibleReadingPlanBuilder` teilt ein, `BibleReadingPlan` kennt Lesezeiger, Fälligkeit, Rückstand und Enddatum). Die App speichert einen Plan als neues SwiftData-Modell `BibleReadingPlanRecord` (eigene Zeile im Schema, keine Beziehung, überall Standardwerte) und greift nur über eine neue Erweiterung von `NoteStore` darauf zu. `BibleStudySessionRecord` bleibt unverändert: Der Plan hängt nicht an einer Sitzung, sondern an der Stelle, bis zu der gelesen ist. Das Startblatt, die Zeilen in „Zeit mit Gott“ und „Aufgaben“ und die Erinnerung lesen dasselbe Angebot (`ReadingPlanOffer`). Neu sind ein Blatt (anlegen, Pensum ändern) und eine Seite im Navigationsstapel von „Aufgaben“ (Übersicht).

**Tech Stack:** Swift 6, SwiftUI (iOS 27), SwiftData, Swift Testing, XCUITest (`performAccessibilityAudit`), String Catalogs (Deutsch als Quellsprache, Englisch).

**Grundlagen:** Mockups `docs/superpowers/mockups/2026-12-09-bible-reading-plan-mockups.html` (LP-A, LP-B, LP-C); Plan der ersten Runde `2026-11-19-notes-journal-bible-habits-backup.md`; Verstabelle `docs/research/2026-11-20-schlachter-2000-verszahlen.md`; Formvorlage `2026-12-06-widgets-taeglicher-rat.md`.

**Nicht in diesem Plan:**
- Pläne über mehrere Bücher, fertige Jahres- oder Themenpläne, mehrere laufende Pläne nebeneinander (LP2, LP6).
- Ein festes Enddatum mit Umverteilen des Rests (LP5, Alternative), ein Zieldatum als Eingabe (LP3, Alternative).
- Ein Widget, ein Eintrag in den Einstellungen, eine eigene Gewohnheit „Leseplan“ (LP10). Die Gewohnheit „Bible Study“ zählt weiter abgeschlossene Sitzungen.
- Eine Mitteilung „Plan im Rückstand“. `NotificationBudget` bleibt unberührt; nur der Text der bestehenden Bible-Study-Erinnerung ändert sich.
- Bibeltext in der App. Die App kennt weiter nur Verszahlen.

## Entscheidungen

Der Nutzer hat diese Punkte noch nicht entschieden. Die Umsetzung beginnt mit der **Voreinstellung**; die Spalte „Wenn anders“ sagt, was sich dann ändert.

| Kürzel | Frage | Voreinstellung | Alternative | Grund für die Voreinstellung | Wenn anders |
|---|---|---|---|---|---|
| **LP1** | Abschnitte nach Kapiteln oder Versen | Ganze Kapitel, 1 je Lesetag vorgewählt; die Einteilung „Verse“ ist im Blatt wählbar (Bild LP-A2) | Nur Kapitel | Kapitelgrenzen sind die einzigen Sinngrenzen, die die Verstabelle kennt. Die bisherigen Sitzungen sind aber kurze Stellen (Demo: Römer 3,21–31), deshalb gibt es „Verse“ als Wahl. | Nur Kapitel: Fall `verses` in Task 1, Zeile „Einteilung“ in Task 5 und zwei Tests entfallen. |
| **LP2** | Umfang | Ein Buch, ganz oder Kapitel von–bis | Mehrere Bücher in Folge | Die Notizen der App sind je Buch (`NoteStore+BibleStudy.swift:19`), das Issue nennt „ein Buch“. | Eigenes Vorhaben: Abschnitte bräuchten ein Buch je Abschnitt. |
| **LP3** | Eingabe des Tempos | Pensum je Lesetag; Zahl der Abschnitte und Enddatum werden angezeigt | Zieldatum eingeben, Pensum wird errechnet | Das Pensum ist die Größe, die man täglich spürt; das Datum folgt daraus und steht direkt darunter. | Zweite Eingabeart im Blatt, Rechenweg in `BibleReadingPlanBuilder`. |
| **LP4** | Lesetage | Wochentage wählbar, alle sieben vorgewählt | Immer täglich | Die Erinnerungszeiten von Bible Study haben schon Wochentage (`BibleStudyReminders.swift:19`); „über mehrere Wochen“ heißt für viele Mo–Fr. | Zeile im Blatt und Feld `weekdayMask` entfallen. |
| **LP5** | Verpasste Tage | Der Plan wartet: Der nächste ungelesene Abschnitt bleibt der nächste. Neutraler Hinweis „n Lesetage im Rückstand“, das voraussichtliche Ende rückt nach hinten, „Ab heute neu verteilen“ löscht den Rückstand. Wer in einer Sitzung weiter liest, holt von selbst auf. | Festes Enddatum, der Rest wird auf die verbleibenden Lesetage verteilt (größere Abschnitte) | Kein Druck, kein automatisches Umbauen von Abschnitten, die man sich gemerkt hat. | Neue Funktion `resplit(toEndBy:)`; Übersicht zeigt geänderte Abschnitte. |
| **LP6** | Ein Plan oder mehrere | Ein laufender Plan; beendete bleiben in der Übersicht sichtbar | Mehrere nebeneinander | Das Startblatt kann genau einen Abschnitt vorwählen. Das Modell ist eine Liste, die Grenze liegt nur in `createReadingPlan`. | Startblatt und Zeilen bräuchten eine Auswahl. |
| **LP7** | Wann ein Abschnitt gelesen ist | Automatisch durch eine abgeschlossene Sitzung im Buch des Plans, die an der Planstelle anschließt; dazu von Hand in der Übersicht | Nur von Hand | Die Sitzung fragt beim Abschließen schon „Bis wohin gelesen?“ (`BibleSessionEndModel.swift`); ein zweites Abhaken wäre doppelte Arbeit. | Aufruf in `completeSession` (Task 3) entfällt. |
| **LP8** | Sitzungsstart | Der Planabschnitt ist vorausgewählt (Bild LP-B1) | Vorschlag bleibt die letzte Sitzung, der Plan ist nur eine Karte „Übernehmen“ | Wer einen Plan anlegt, will ihm folgen; ein anderes Buch ist einen Tipp entfernt. | Eine Zeile in `BibleStudyStartModel.init`. |
| **LP9** | Erinnerung | Nennt den Planabschnitt („Leseplan: Römer 9,1–33“), wenn „Stelle in der Mitteilung zeigen“ an ist | Text bleibt „Weiter in Römer ab 3,27“ | Die Erinnerung soll dasselbe sagen wie das Startblatt. | Task 8 entfällt. |
| **LP10** | Widget | Keines. Der Abschnitt steht in „Zeit mit Gott“ und in der Zeile „Bible Study“ von „Aufgaben“. | Kleines Widget „Leseplan“ später | Ein Widget bräuchte ein neues Feld im Schnappschuss und Bible-Study-Inhalt in der App Group; heute liegt dort keiner. Das ist nicht billig. | Eigenes Vorhaben. |
| **LP11** | Sicherung | Mit dem Schalter „Tagebuch und Bible Study einschließen“, wie die Sitzungen | Immer gesichert | Gleiche Regel wie `bibleStudySessions` (`BackupDTOs.swift:1960`); ein Plan sagt, was jemand liest. | Bedingung `includePrivate` und `replacePrivate` an drei Stellen weglassen. |
| **LP12** | Beenden und Löschen | Beide lassen Sitzungen und Notizen unberührt; Löschen fragt nach. | — | Der Plan ist nur ein Fahrplan. | — |

## Annahmen (gesetzt)

| Nr. | Annahme | Begründung |
|---|---|---|
| A1 | „Heute“ ist der Routinetag: `RoutineSchedule.routineDay(at:calendar:)` (vor 04:00 zählt noch der Vortag), wie beim Start einer Sitzung (`BibleStudyStartSheet.swift:195`). | Eine Sitzung um 00:30 gehört zum selben Tag wie der Abschnitt. |
| A2 | Die Abschnitte werden beim Anlegen berechnet und gespeichert, nicht bei jedem Lesen neu aus der Tabelle. | Die Verstabelle ist vorläufig (`BibleVerseCounts.swift:5–8`). Eine spätere Korrektur darf laufende Pläne nicht verschieben. |
| A3 | Ein Abschnitt reicht nie über ein Kapitelende, außer in der Einteilung „Kapitel“ mit mehr als einem Kapitel je Lesetag. | Einfach zu erklären und zu prüfen. |
| A4 | Die Einteilung „Verse“ schneidet nach Zahl, nicht nach Sinn. Das Blatt sagt das. Wer weiter oder kürzer liest, stellt das Ende beim Abschließen wie bisher ein. | Die App hat keinen Bibeltext und keine Absatzgrenzen. |
| A5 | Eine Sitzung mit frei getippter Stelle ohne lesbare Zahlen ändert den Plan nicht. | Sie hat keinen Vers (`BibleStudySessionRecord.swift:40–43`). |
| A6 | Sitzungen, die vor dem Anlegen des Plans abgeschlossen wurden, zählen nicht. | Der Plan beginnt beim Anlegen bei null; wer schon Kapitel gelesen hat, wählt „Kapitel von–bis“. |
| A7 | In UI-Tests gibt es nur mit dem Startargument `-TagwerkUITestReadingPlan` einen Plan. | Die bestehenden Tests erwarten im Startblatt „Römer 4,1“ (`BibleStudyUITests.swift:53`). |

## Global Constraints

- **Texte der Oberfläche:** Deutsch im Quelltext, Englisch im Katalog. Jeder Task trägt seine neuen Zeichenketten selbst ein: `scripts/sync-strings.sh`, Englisch in `scripts/translations/en.json`, `scripts/apply-translations.py`; prüfen mit `scripts/sync-strings.sh --check` und `scripts/check-strings.py --require-english`. Texte aus `TagwerkCore` stehen im Katalog des Pakets, Texte der App in `app/Tagwerk/Localizable.xcstrings`. Kataloge nie von Hand zusammenführen.
- **Mehrzahl:** wie im Bestand mit zwei Texten und `count == 1 ? … : …` (`TaskRow.swift:142`), nicht mit Pluralvarianten im Katalog.
- **Gespeicherte Werte:** Das neue Modell hat überall Standardwerte, nichts Eindeutiges, keine Beziehungen (Regel aus `BibleStudySessionRecord.swift:6`). In `BackupDTOs.swift` nur ein neues Feld mit `decodeIfPresent`; `BackupRules.schemaVersion` bleibt 2. Sicherungen von vor diesem Plan müssen sich wie vorher lesen lassen.
- **Schreiben nur über den Speicher:** Keine Ansicht ändert `BibleReadingPlanRecord` direkt; alles läuft über `NoteStore+ReadingPlan.swift`.
- **Navigation:** Listen und Auswahlseiten öffnen als Seite im Navigationsstapel (PR #202): Die Übersicht ist `TasksDestination.readingPlan`. Anlegen und „Pensum ändern“ sind ein Blatt mit „Abbrechen“ und Bestätigung, wie `BibleStudyStartSheet`.
- **Datenschutz:** Der Leseplan bleibt auf dem iPhone. Er geht nicht an ChatGPT, nicht in die App Group, nicht in Suchergebnisse des Assistenten.
- **Barrierefreiheit:** Regeln im Abschnitt „Barrierefreiheit“; neue Bildschirme laufen durch den Audit in Standardgröße und in AX5/dunkel.
- **UI-Tests und CI:** Jede neue UI-Testklasse bekommt eine Zeile in `app/TagwerkUITests/ui-test-durations.txt`. Jeder Audit ist eine eigene Testmethode mit frischem Start. UI-Tests prüfen Kennungen und Textanfänge, nie ein Datum.
- Code-Bezeichner, Kommentare, Log- und Testmeldungen englisch. Commits im Stil `feat: …`/`fix: …`/`test: …`, ohne Hinweis auf KI, ohne Co-Authored-By. Branch ohne Präfix `claude/`. Commit-Nachrichten nennen keine Issue-Nummer mit einem schließenden Schlüsselwort.
- Neue Parameter haben Standardwerte; bestehende Aufrufer und Tests bleiben gültig.

## Ausgangslage (Befund, mit Datei:Zeile)

Pfade unter `app/Tagwerk/` bzw. `app/Packages/TagwerkCore/Sources/TagwerkCore/`.

| Stelle | Ist |
|---|---|
| `Notes/BibleStudySessionRecord.swift:7–35` | Eine Sitzung: `dayKey`, `book` (`BibleBook.key`), `passage` (Text), Stelle als Zahlen (`startChapter` … `endVerse`, 0 = unbekannt), `noteID`, `startedAt`, `completedAt`. |
| `Notes/NoteStore+BibleStudy.swift:19–31` | Eine Notiz je Buch im Systemordner „Bible Study“. |
| `NoteStore+BibleStudy.swift:76–79` | `suggestion(for:)`: nächster Vers nach der letzten Sitzung des Buchs. |
| `NoteStore+BibleStudy.swift:92–110` | `startSession`: hängt den Abschnitt „19.11.2026 · 3,21–“ an die Notiz, legt die Sitzung an, ruft `onBibleStudyChanged`. |
| `NoteStore+BibleStudy.swift:116–131` | `completeSession(_:end:)`: setzt `completedAt`, speichert das Ende, ergänzt die Überschrift, `save()`, `onBibleStudyChanged`. Hier hängt der Plan ein (Task 3). |
| `NoteStore+BibleStudy.swift:152–155` | `reminderContinuation()`: Buch und nächster Vers für die Erinnerung. |
| `Notes/NoteStore.swift:26, 36, 68–73` | `now`-Uhr des Speichers; `sessionsCache`; `invalidateCaches()` leert die Zwischenspeicher. |
| `Notes/BibleStudyStartModel.swift:23–32, 41–47, 87–102, 111–122` | Startmodell: Buch und Start aus dem Vorschlag, `select`, Hinweistext, Knopftext „Sitzung starten · Römer 3,21“. |
| `Notes/BibleStudyStartSheet.swift:49–83` | Formular: Abschnitt „Buch“ (Chips), Abschnitt „Stelle“ (Von, Bis, frei eingeben), Knopf unten (`bibleStudy.start`). |
| `Notes/BibleSessionEndModel.swift:30–34` | „Bis wohin gelesen?“ beginnt beim Ende, das beim Start gewählt wurde (`BibleProgress.defaultEnd`). Ein Planabschnitt mit Ende wird also von selbst zur Vorgabe. |
| `Notes/NotesListView.swift:108–110, 239–261` | Der Ordner „Bible Study“ zeigt `bibleStudySection`: „Bible Study starten“ und offene Sitzungen. |
| `Tasks/TasksDestination.swift:5–20`, `Tasks/TaskListView.swift:114–125` | Ziele des Stapels von „Aufgaben“ und ihre Seiten. |
| `Tasks/TasksEntrySection.swift:123–144` | Zeile „Bible Study“ in „Aufgaben“ mit zweiter Zeile „Zuletzt: …“ oder „Sitzung läuft · …“. |
| `Routines/TimeWithGodSection.swift:21–22, 69–82` | Zeile „Bible Study starten“ mit „Zuletzt: Römer 3,21-31 · gestern“ (`TimeWithGodText.bibleState`). |
| `App/AppEnvironment.swift:469–481` | Die Erinnerung holt ihren Text über `bibleStudyNextPassage`; `onBibleStudyChanged` plant neu. |
| `BibleStudyReminders.swift:119–122` | `nextPassageText`: „Weiter in Römer ab 3,27“. |
| `BiblePassage.swift:4–19, 22–46, 88–124` | `BibleReference` (vergleichbar), `BiblePassage` (`text()`, `isValid(in:)`), `BibleProgress.next(after:book:)`. |
| `BibleVerseCounts.swift:9–35` | `chapterCount(book:)`, `verseCount(book:chapter:)`, `isValid`; Quelle `Resources/schlachter2000-verses.json`, vorläufig. |
| `PlanDay.swift:30, 36` | `adding(days:calendar:)`, `weekday(in:)` (1 = Sonntag). |
| `Persistence/ModelContainerFactory.swift:5–18` | Schema als Liste der Modelle. |
| `Backup/BackupDTOs.swift:813–857, 1843, 1897, 1960, 2063, 2124` | `BibleStudySessionBackup` und die fünf Stellen, an denen die Sitzungen gesammelt, gelesen, gelöscht und zurückgeschrieben werden. |
| `Backup/BackupCoverageView.swift:44` | „Tagebuch und Bible Study (wenn der Schalter an ist)“: deckt den Leseplan mit ab, kein neuer Text. |
| `App/UITestMode.swift:22–46`, `App/DemoData.swift:157–163` | Startargumente; Demo: Römer 3,21–31 gestern abgeschlossen. |
| `TagwerkUITests/BibleStudyUITests.swift:6–40` | `BibleStudyUITestCase` mit `openBibleStudyFolder`, `openStartSheet`, `startSuggestedSession`, `leaveNote`. |
| `TagwerkUITests/ReminderDefaultsUITests.swift:117–122` | Muster einer AX5/dunkel-Klasse (`extraLaunchArguments`, Audit nur `.textClipped` und `.contrast`). |
| `TagwerkUITests/ui-test-durations.txt:29–30` | `BibleStudyTasksUITests 480`, `BibleStudyUITests 445`. |

## Datenmodell

### Regeln in `TagwerkCore` (neu: `BibleReadingPlan.swift`)

```swift
// BibleReference bekommt zusätzlich Codable (BiblePassage.swift:4).

public struct BibleReadingSection: Sendable, Hashable, Codable {
    public var start: BibleReference
    public var end: BibleReference
    public var passage: BiblePassage { BiblePassage(start: start, end: end) }
}

public enum BibleReadingUnit: String, Sendable, Codable, CaseIterable { case chapters, verses }

public enum BibleReadingPlanBuilder {
    public static let chapterAmounts = 1...10          // default 1
    public static let verseAmounts = [5, 10, 15, 20, 25, 30, 40, 50, 60]   // default 15
    public static func sections(book: Int, from: BibleReference, toChapter: Int,
                                unit: BibleReadingUnit, amount: Int) -> [BibleReadingSection]
}

public struct BibleReadingPlan: Sendable, Hashable {
    public var book: Int
    public var sections: [BibleReadingSection]
    public var readThrough: BibleReference?     // last verse read; nil = nothing read
    public var weekdays: Set<Int>               // Calendar weekdays 1...7; empty counts as every day
    public var anchorDay: PlanDay               // the day section `anchorSection` is planned for
    public var anchorSection: Int               // index (0-based) of the first section planned from `anchorDay`

    public struct Reading: Sendable, Hashable { public var index: Int; public var passage: BiblePassage; public var isRest: Bool }
    public enum Status: Sendable, Hashable {
        case notStarted(PlanDay), dueToday, upToDate, restDay, behind(readingDays: Int), finished
    }
}
```

**Einteilung (`sections`)**, leer bei unbekanntem Buch, ungültigem `from`, `toChapter` außerhalb `from.chapter...chapterCount` oder `amount < 1`:

- `chapters`: Gruppen von `amount` Kapiteln ab `from.chapter`. Die erste Gruppe beginnt bei `from` (das mitten im Kapitel liegen darf), jede Gruppe endet am letzten Vers ihres letzten Kapitels, die letzte Gruppe nimmt den Rest.
- `verses`: je Kapitel `v` = Zahl der Verse ab dem Startvers (im ersten Kapitel ab `from.verse`, sonst das ganze Kapitel); Zahl der Teile `n = max(1, (2·v + amount) / (2·amount))` (ganzzahlig, also kaufmännisch gerundet); Größe `v / n`, die ersten `v mod n` Teile sind um einen Vers größer. Beispiel Römer mit 15: Kapitel 1 (32 Verse) wird 1,1–16 und 1,17–32; Kapitel 5 (21) bleibt ganz; Kapitel 8 (39) wird dreimal 13; insgesamt 29 Abschnitte, der letzte 16,15–27.

**Abgeleitete Werte:**

| Wert | Regel |
|---|---|
| `doneCount` | Zahl der Abschnitte vom Anfang, deren `end <= readThrough` ist. |
| `isFinished` | `!sections.isEmpty && doneCount == sections.count`. |
| `next: Reading?` | `nil`, wenn fertig oder leer. Sonst Abschnitt `doneCount`; Start ist der größere Wert aus `section.start` und dem Vers nach `readThrough` (`BibleProgress.next(after:book:)`); `isRest`, wenn der Start hinter `section.start` liegt. |
| `isReadingDay(_:calendar:)` | `weekdays.isEmpty` oder `weekdays.contains(day.weekday(in: calendar))`. |
| `dueCount(on:calendar:)` | Vor `anchorDay`: `min(anchorSection, sections.count)`. Sonst `min(sections.count, anchorSection + Zahl der Lesetage in anchorDay...day)`. |
| `dueDay(ofSection:calendar:)` | `nil` für `index < anchorSection`. Sonst der `(index − anchorSection + 1)`-te Lesetag ab `anchorDay` (einschließlich). |
| `status(today:calendar:)` | In dieser Reihenfolge: `finished`; `behind(n)` mit `n = dueCount(gestern) − doneCount`, wenn `n > 0`; `dueToday`, wenn `doneCount < dueCount(heute)`; `notStarted(anchorDay)`, wenn `today < anchorDay` und `doneCount <= anchorSection`; `restDay`, wenn heute kein Lesetag ist; sonst `upToDate`. |
| `projectedEnd(today:calendar:)` | `nil`, wenn fertig oder leer. `remaining = sections.count − doneCount`. Erster Zähltag: `today`, wenn `doneCount < dueCount(heute)`; sonst der spätere Tag aus morgen und `anchorDay`. Ergebnis: der `remaining`-te Lesetag ab dem ersten Zähltag (einschließlich). |

Die Schleifen über Tage sind begrenzt (höchstens `7 · n + 7` Schritte für den n-ten Lesetag); `dueCount` rechnet volle Wochen ohne Schleife oder begrenzt sie auf `sections.count · 7` Tage.

**Änderungen (alle `mutating`):**

| Funktion | Regel |
|---|---|
| `advance(sessionStart:sessionEnd:) -> Bool` | Nur wenn nicht fertig. `expected` = Vers nach `readThrough`, ohne Fortschritt `sections[0].start`. Bedingung: `sessionStart <= expected` und `sessionEnd >= expected`. Dann `readThrough = min(sessionEnd, sections.last.end)`. Sonst keine Änderung und `false`. |
| `markRead(throughSection:)` | `readThrough = max(readThrough, sections[index].end)`; ungültiger Index ändert nichts. |
| `reopen(fromSection:)` | Nur für `index < doneCount`: `readThrough = index == 0 ? nil : sections[index − 1].end`. |
| `redistribute(from:)` | `anchorDay = today`, `anchorSection = doneCount`. |
| `resplit(unit:amount:)` | Behält `sections.prefix(doneCount)`, teilt ab dem Vers nach `readThrough` (ohne Fortschritt ab `sections[0].start`) bis `sections.last.end.chapter` neu ein und hängt das Ergebnis an. Ein nur teilweise gelesener Abschnitt wird durch seinen neu eingeteilten Rest ersetzt. Ein fertiger Plan ändert sich nicht. |

### Speicher in der App

**Neu: `Notes/BibleReadingPlanRecord.swift`**

```swift
@Model
final class BibleReadingPlanRecord {
    var id: UUID = UUID()
    /// `BibleBook.key`.
    var book: String = ""
    /// `BibleReadingUnit.rawValue` and the amount per reading day, as chosen (for "Pensum ändern").
    var unitRaw: String = "chapters"
    var amount: Int = 1
    /// Bit `weekday - 1` is set for a reading day (Calendar weekdays, 1 = Sunday); 127 = every day.
    var weekdayMask: Int = 127
    /// The sections as JSON (`[BibleReadingSection]`), computed when the plan is created or its pace changes.
    var sectionsData: Data? = nil
    /// "YYYY-MM-DD" (`NoteDayKey`): the first reading day as chosen, for display.
    var startDayKey: String = ""
    /// Schedule anchor, see `BibleReadingPlan.anchorDay` / `anchorSection`.
    var anchorDayKey: String = ""
    var anchorSection: Int = 0
    /// The last verse read; 0 means nothing read.
    var readChapter: Int = 0
    var readVerse: Int = 0
    var createdAt: Date = Date.now
    /// `nil` while the plan runs; set when the last section is read or the plan is ended early.
    var closedAt: Date? = nil
}
```

Erweiterung im selben Dokument: `var plan: BibleReadingPlan?` (`nil` bei unbekanntem Buch, unlesbaren oder leeren Abschnitten, unlesbarem `anchorDayKey`), `func apply(_ plan: BibleReadingPlan)` (schreibt Abschnitte, Zeiger, Anker und Wochentage zurück), `var isActive: Bool { closedAt == nil }`. Eintrag in `ModelContainerFactory.schema` nach `BibleStudySessionRecord.self` (`ModelContainerFactory.swift:13`). Ein neues Modell ohne Beziehungen und mit Standardwerten ist für SwiftData eine leichte Migration; ob das Schema versioniert ist, in `ModelContainerFactory.swift` nachlesen und dem dortigen Muster folgen.

**Neu: `Notes/NoteStore+ReadingPlan.swift`** (Zwischenspeicher `readingPlansCache = NoteFetchCache<BibleReadingPlanRecord>()` in `NoteStore.swift` neben `sessionsCache`, in `invalidateCaches()` mit geleert):

| Funktion | Verhalten |
|---|---|
| `readingPlans() -> [BibleReadingPlanRecord]` | Alle, neueste zuerst (`createdAt`); liest `revision` wie `sessions()`. |
| `var activeReadingPlan: BibleReadingPlanRecord?` | Der neueste mit `closedAt == nil`. |
| `var latestClosedReadingPlan: BibleReadingPlanRecord?` | Der zuletzt geschlossene (`closedAt`), für die Übersicht ohne laufenden Plan. |
| `createReadingPlan(book:fromChapter:toChapter:unit:amount:weekdays:startDay:) -> BibleReadingPlanRecord?` | `nil`, wenn schon ein Plan läuft (LP6) oder die Einteilung leer ist. Sonst Abschnitte ab `BibleReference(chapter: fromChapter, verse: 1)`, `startDayKey = anchorDayKey = startDay`, `anchorSection = 0`. |
| `updateReadingPlan(_:unit:amount:weekdays:today:)` | `resplit`, nur wenn sich Einteilung oder Menge geändert hat; Wochentage setzen; immer `redistribute(from: today)`. |
| `markReadingPlanRead(_:throughSection:)`, `reopenReadingPlan(_:fromSection:)` | Wie die Regeln oben. `reopen` auf einem geschlossenen Plan setzt `closedAt = nil`, aber nur, wenn kein anderer Plan läuft. |
| `redistributeReadingPlan(_:today:)` | `redistribute`. |
| `closeReadingPlan(_:)` | `closedAt = now()`. |
| `deleteReadingPlan(_:)` | Löscht nur den Plan. |
| `readingPlanOffer(today:calendar:) -> ReadingPlanOffer?` | Für den laufenden Plan mit `next`: `planID`, `book: BibleBook`, `plan`, `next`, `status`, `projectedEnd`. `nil` ohne laufenden Plan. |
| `reminderPlanPassage() -> (book: BibleBook, passage: BiblePassage)?` | Buch und nächster Abschnitt des laufenden Plans. |

Nach jeder Änderung des Zeigers: Ist der Plan fertig, `closedAt = now()`. Jede Änderung endet mit `save()` und `onBibleStudyChanged?()` (die Erinnerung nennt den Abschnitt). `ReadingPlanOffer` ist ein `struct` in dieser Datei (`Equatable`).

**Einhängen in `completeSession` (`NoteStore+BibleStudy.swift:116–131`):** nach dem Speichern des Endes, vor `save()`: Hat der laufende Plan dasselbe Buch wie die Sitzung und hat die Sitzung `resolvedStart` und `resolvedEnd`, dann `plan.advance(sessionStart:sessionEnd:)` und bei `true` zurückschreiben. Ein zweiter Aufruf von `completeSession` ändert wie bisher nichts (Schutz in Zeile 117).

### Sicherung (`Backup/BackupDTOs.swift`)

- Neu `BibleReadingPlanBackup: BackupEntity` nach `BibleStudySessionBackup` (Zeile 857), `modelName = "BibleReadingPlanRecord"`, alle Felder des Modells; `sectionsData` als `Data?` (JSON kodiert es als Base64, wie `NoteAttachmentBackup.data`).
- `BackupEntities`: `var bibleReadingPlans: [BibleReadingPlanBackup] = []` nach Zeile 1843; `decodeIfPresent(…) ?? []` nach Zeile 1897; Sammeln `includePrivate ? … : []` nach Zeile 1960; Löschen `if replacePrivate { Self.delete(BibleReadingPlanRecord.self, …) }` nach Zeile 2063; Einfügen `if replacePrivate { … }` nach Zeile 2124. Den Schlüssel in `CodingKeys` ergänzen, falls die Aufzählung von Hand geschrieben ist (nachlesen).
- Folge: Eine Datei ohne private Inhalte lässt die Pläne des Geräts stehen; eine Datei von vor diesem Plan mit privaten Inhalten ersetzt die Sitzungen und löscht die Pläne des Geräts (die Datei ist dann der ganze private Stand, wie bei den Sitzungen).
- `BackupCoverageView.swift:44` bleibt; der Vergleich vor dem Wiederherstellen (`RestoreComparisonSheet`) zählt Pläne nicht eigens.
- Nach einer Wiederherstellung liest der Speicher neu (`invalidateCaches()`); `ReloadAfterRestoreTests` bekommt einen Fall für den Plan.

## Oberfläche

### Blatt „Leseplan“ (anlegen und Pensum ändern): `Notes/BibleReadingPlanSheet.swift`, Modell `Notes/BibleReadingPlanSetupModel.swift`

Bild LP-A. `Form` in einem `NavigationStack`, Titel „Leseplan“, links „Abbrechen“, rechts „Anlegen“ (beim Ändern „Sichern“), Kennung `readingPlan.setup.save`.

| Abschnitt | Zeilen | Regeln |
|---|---|---|
| „Buch“ | „Buch“ (öffnet `BibleBookPicker` als Seite, Kennung `readingPlan.setup.book`); „Umfang“ als `Picker(.segmented)`: „Ganzes Buch“, „Kapitel von–bis“; bei „Kapitel von–bis“ zwei `Picker(.menu)` „Von Kapitel“, „Bis Kapitel“ | Vorgabe: Buch der letzten Sitzung (`lastBookKey`), sonst 1. Mose; ganzes Buch. Ein Buchwechsel setzt den Umfang auf das ganze Buch. „Bis“ ist nie kleiner als „Von“. Beim Ändern eines Plans fehlt der Abschnitt; Buch und Umfang stehen als eine Textzeile da („Römer 1–16“). |
| „Pensum“ | „Einteilung“ segmentiert: „Kapitel“, „Verse“ (`readingPlan.setup.unit`); `Stepper` mit Text „1 Kapitel je Lesetag“ / „3 Kapitel je Lesetag“ bzw. „Etwa 15 Verse je Lesetag“ (`readingPlan.setup.amount`); sieben Wochentagsknöpfe Mo–So | Mengen aus `BibleReadingPlanBuilder.chapterAmounts` und `verseAmounts`. Wochentage nach dem Muster von `BibleStudySettingsView.swift:217–230` (Reihenfolge `BibleStudyReminderTimes.weekdaysFromMonday`). Fußzeile: bei „Kapitel“ „Lesetage: An den anderen Tagen steht kein Abschnitt an.“, bei „Verse“ zusätzlich „Jedes Kapitel wird in gleich große Teile geteilt; ein Abschnitt reicht nie über ein Kapitelende.“ Ohne Lesetag: „Wähle mindestens einen Lesetag.“ und die Bestätigung ist gesperrt. |
| ohne Titel | „Beginn“ als `DatePicker` (nur Datum, ab heute) | Nur beim Anlegen. |
| „Ergebnis“ | Zwei Zeilen Text (`readingPlan.setup.summary`): „16 Abschnitte · bis Do., 24.12.2026“ und „Erster Abschnitt: 1,1–32 · letzter Abschnitt: 16,1–27“ | Rechnet bei jeder Änderung neu (reine Funktionen). Ohne Lesetag nur „16 Abschnitte“. Beim Ändern: „Noch 8 Abschnitte · bis …“ für den ungelesenen Rest. Fußzeile „Bleibt auf deinem iPhone und geht nie an ChatGPT.“ |

`BibleReadingPlanSetupModel` (`@MainActor @Observable`): `book`, `usesWholeBook`, `fromChapter`, `toChapter`, `unit`, `chapterAmount`, `verseAmount`, `weekdays`, `startDay`, `canSave`, `sectionCount`, `summary`, `detail`, `save() -> UUID?`; zwei Initialisierer (neu; bestehender Plan). Texte als `String` im Modell, damit sie prüfbar sind.

### Startblatt: `Notes/BibleStudyStartModel.swift`, `Notes/BibleStudyStartSheet.swift`

Bild LP-B.

- `BibleStudyStartModel.init` bekommt `today: PlanDay? = nil` (`nil`: `RoutineSchedule.routineDay(at: store.now(), calendar: calendar)`) und liest `store.readingPlanOffer(today:calendar:)` nach `planOffer`. Mit Angebot (LP8): `book`, `from`, `to` aus `planOffer.next.passage`.
- Neu `var isPlanSelected: Bool` (kein eigener Zustand: `book`, `from` und `to` entsprechen dem Angebot und `usesFreeText` ist aus) und `func selectPlan()`.
- `select(_:)`: Das Buch des Plans wählt wieder den Planabschnitt (`selectPlan()`); jedes andere Buch wie bisher.
- `hint`: bei `isPlanSelected` „Leseplan · Abschnitt 9 von 16“, bei `next.isRest` „Leseplan · Rest von Abschnitt 9“; sonst wie bisher.
- `BibleStudyStartSheet.form`: vor dem Abschnitt „Buch“ ein Abschnitt „Leseplan“, nur mit Angebot. Eine Zeile als `Button` (Kennung `readingPlan.start.card`): Titel „Römer · Abschnitt 9 von 16“, die Stelle groß (`.title3.weight(.semibold)`), darunter die Statuszeile (`BibleReadingPlanText.statusLine`); rechts bei `isPlanSelected` ein Haken, sonst der Text „Übernehmen“. Der Tipp ruft `selectPlan()` und schließt die Räder.
- Der Knopf unten und „Bis wohin gelesen?“ ändern sich nicht: Der Titel heißt von selbst „Sitzung starten · Römer 9,1–33“, und das gewählte Ende wird die Vorgabe beim Abschließen.

### Übersicht: `Notes/BibleReadingPlanPage.swift`, Ziel `TasksDestination.readingPlan`

Bild LP-C. `List`, Titel „Leseplan“ (groß).

- **Kopf** (ein Abschnitt, eine Zelle): Buchname (`.headline`), bei „Kapitel von–bis“ mit Umfang („Römer 9–11“); `ProgressView(value:total:)` (Kennung `readingPlan.progress`); „8 von 16 Abschnitten gelesen“ und „Ende voraussichtlich 16.12.“; bei Rückstand „1 Lesetag im Rückstand“ und der Knopf „Ab heute neu verteilen“ (`readingPlan.redistribute`). Die Statuszeile steht hier in den Worten der Tabelle unten.
- **Knopf** „Sitzung starten · Römer 9,1–33“ (`.borderedProminent`, Kennung `readingPlan.startSession`): öffnet `BibleStudyStartSheet(store:)` als Blatt dieser Seite; nach dem Start `environment.tasksPath.append(.note(noteID))` wie in `NotesListView.swift:211–213`. Läuft schon eine Sitzung (`latestOpenSession`), heißt der Knopf „Sitzung fortsetzen“ und öffnet deren Notiz.
- **Abschnitte** (ein Abschnitt, eine Zeile je Leseabschnitt, Kennung `readingPlan.section.<Nummer>`): links Haken (`checkmark.circle.fill`) oder Kreis (`circle`), Titel die Stelle („9,1–33“), zweite Zeile der Zustand, rechts die Nummer. Die Zeile des nächsten Abschnitts ist hervorgehoben (`listRowBackground` mit `Color.accentColor.opacity(0.14)`) und die Seite rollt beim Öffnen zu ihr (`ScrollViewReader`, ohne Animation im UI-Testmodus). Ein Tipp öffnet einen `confirmationDialog` mit genau einer Handlung: bei einem offenen Abschnitt „Bis hier als gelesen markieren“ (Nachricht „Markiert die Abschnitte 9 und 10.“ bzw. „Markiert Abschnitt 9.“), bei einem gelesenen „Ab hier wieder öffnen“ („Öffnet die Abschnitte 7 und 8 wieder.“ bzw. „Öffnet Abschnitt 8 wieder.“); dazu „Abbrechen“.
- **Menü** (`ellipsis.circle`, Etikett „Mehr“, Kennung `readingPlan.menu`): „Pensum ändern“ (Blatt), „Plan beenden“ (`confirmationDialog` „Leseplan beenden? Sitzungen und Notizen bleiben erhalten.“), „Plan löschen“ (zerstörend, „Leseplan löschen? Sitzungen und Notizen bleiben erhalten.“; danach schließt die Seite).
- **Ohne laufenden Plan:** Gibt es einen geschlossenen Plan, zeigt die Seite dessen Kopf mit „Zu Ende gelesen am 15.12.2026“ oder „Beendet am 12.12.2026 · 8 von 16 Abschnitten gelesen“, die Liste der Abschnitte (ungelesene Abschnitte zeigen „nicht gelesen“ ohne Termin und sind nicht auswählbar; gelesene lassen sich mit „Ab hier wieder öffnen“ zurücksetzen) und den Knopf „Neuen Leseplan anlegen“. Gibt es gar keinen, steht nur `ContentUnavailableView` „Kein Leseplan“ mit dem Knopf „Leseplan anlegen“.

### Einstieg und Zeilen

- **`NotesListView.bibleStudySection` (`:239–261`):** nach „Bible Study starten“ eine Zeile (Kennung `readingPlan.row`). Mit laufendem Plan: `Label("Leseplan", systemImage: "list.bullet.rectangle")`, zweite Zeile `BibleReadingPlanText.rowSubtitle`, Tipp: `environment.tasksPath.append(.readingPlan)`. Ohne laufenden, mit geschlossenem Plan: zweite Zeile „Römer · zu Ende gelesen“ bzw. „Römer · beendet“, gleiches Ziel. Ohne Plan: „Leseplan anlegen“ mit zweiter Zeile „Ein Buch in festen Abschnitten lesen“; Tipp öffnet das Blatt, nach dem Anlegen folgt die Übersicht.
- **`TimeWithGodText.bibleState` (`TimeWithGodSection.swift:76–82`):** neuer Parameter `planOffer: ReadingPlanOffer? = nil`. Mit Angebot und ohne offene Sitzung: „Leseplan: Römer 9,1–33“ statt „Zuletzt: …“. `TimeWithGodSection` übergibt `environment.notes.readingPlanOffer(today: environment.routines.today, calendar:)`.
- **`TasksEntrySection.bibleStudySubtitle` (`:137–144`):** ohne laufende Sitzung und mit Angebot derselbe Text.

### Erinnerung (LP9)

- `BibleStudyReminders.planPassageText(bookName:passage:showsPassage:locale:) -> String?` in `BibleStudyReminders.swift` nach Zeile 122: „Leseplan: Römer 9,1–33“ (`Localized.string` wie `nextPassageText`); `nil` ohne Buch, ohne Stelle oder mit ausgeschaltetem Schalter.
- `AppEnvironment.swift:473–477`: zuerst `reminderPlanPassage()`; gibt es eines, dessen Text, sonst wie bisher.
- Ergebnis: „Zeit für Bible Study. Leseplan: Römer 9,1–33.“ Der Fußtext in `BibleStudySettingsView.swift:61` bekommt den Satz „Mit einem Leseplan nennt sie dessen nächsten Abschnitt.“

## Texte (Deutsch → Englisch)

Alle Texte der App stehen in `app/Tagwerk/Localizable.xcstrings`, der eine Text aus `TagwerkCore` im Katalog des Pakets. `\(…)` sind Einsetzungen.

| Deutsch | Englisch | Ort |
|---|---|---|
| Leseplan | Reading plan | Titel, Zeile, Abschnitt |
| Leseplan anlegen | Create reading plan | Zeile, leere Seite |
| Neuen Leseplan anlegen | Create new reading plan | Übersicht |
| Ein Buch in festen Abschnitten lesen | Read a book in fixed sections | Zeile ohne Plan |
| Kein Leseplan | No reading plan | leere Seite |
| Anlegen / Sichern | Create / Save | Blatt |
| Umfang · Ganzes Buch · Kapitel von–bis | Scope · Whole book · Chapters from–to | Blatt |
| Von Kapitel · Bis Kapitel | From chapter · To chapter | Blatt |
| Pensum · Einteilung · Kapitel · Verse | Pace · Split by · Chapters · Verses | Blatt |
| 1 Kapitel je Lesetag · \(n) Kapitel je Lesetag | 1 chapter per reading day · \(n) chapters per reading day | Blatt |
| Etwa \(n) Verse je Lesetag | About \(n) verses per reading day | Blatt |
| Lesetage: An den anderen Tagen steht kein Abschnitt an. | Reading days: no section is due on the other days. | Fußzeile |
| Jedes Kapitel wird in gleich große Teile geteilt; ein Abschnitt reicht nie über ein Kapitelende. | Each chapter is split into equal parts; a section never runs past the end of a chapter. | Fußzeile |
| Wähle mindestens einen Lesetag. | Choose at least one reading day. | Fußzeile |
| Beginn · Ergebnis | Start · Result | Blatt |
| 1 Abschnitt · \(n) Abschnitte | 1 section · \(n) sections | Ergebnis |
| \(abschnitte) · bis \(datum) | \(sections) · until \(date) | Ergebnis |
| Noch \(abschnitte) · bis \(datum) | \(sections) left · until \(date) | Ergebnis beim Ändern |
| Erster Abschnitt: \(a) · letzter Abschnitt: \(b) | First section: \(a) · last section: \(b) | Ergebnis |
| Bleibt auf deinem iPhone und geht nie an ChatGPT. | (vorhanden) | Fußzeile |
| \(buch) · Abschnitt \(n) von \(m) | \(book) · Section \(n) of \(m) | Karte, Zeile |
| Übernehmen | Use | Karte |
| Leseplan · Abschnitt \(n) von \(m) | Reading plan · Section \(n) of \(m) | Hinweis unter „Von“ |
| Leseplan · Rest von Abschnitt \(n) | Reading plan · Rest of section \(n) | Hinweis unter „Von“ |
| Heute fällig · Ende voraussichtlich \(datum) | Due today · expected to end \(date) | Status |
| 1 Lesetag im Rückstand · Ende voraussichtlich \(datum) | 1 reading day behind · expected to end \(date) | Status |
| \(n) Lesetage im Rückstand · Ende voraussichtlich \(datum) | \(n) reading days behind · expected to end \(date) | Status |
| Der Abschnitt von heute ist gelesen · dieser ist für \(tag) geplant | Today's section is read · this one is planned for \(day) | Status |
| Heute ist kein Lesetag · dieser Abschnitt ist für \(tag) geplant | No reading today · this section is planned for \(day) | Status |
| Leseplan beginnt am \(datum) | Reading plan starts on \(date) | Status |
| \(titel) · heute \(stelle) | \(title) · today \(passage) | Zeile im Ordner (fällig, Rückstand) |
| \(titel) · als Nächstes \(stelle) | \(title) · next \(passage) | Zeile im Ordner (sonst) |
| \(buch) · zu Ende gelesen · \(buch) · beendet | \(book) · finished · \(book) · ended | Zeile im Ordner |
| Leseplan: \(buch) \(stelle) | Reading plan: \(book) \(passage) | Zeit mit Gott, Aufgaben; im Paket für die Erinnerung |
| \(n) von \(m) Abschnitten gelesen | \(n) of \(m) sections read | Übersicht |
| Ende voraussichtlich \(datum) | Expected to end \(date) | Übersicht |
| 1 Lesetag im Rückstand · \(n) Lesetage im Rückstand | 1 reading day behind · \(n) reading days behind | Übersicht |
| Ab heute neu verteilen | Reschedule from today | Übersicht |
| Sitzung fortsetzen | Continue session | Übersicht |
| gelesen | read | Abschnittszeile |
| gelesen bis \(vers) | read up to \(verse) | Abschnittszeile (Rest) |
| als Nächstes · heute | next · today | Abschnittszeile |
| als Nächstes · war für \(tag) geplant | next · was planned for \(day) | Abschnittszeile |
| als Nächstes · geplant für \(tag) | next · planned for \(day) | Abschnittszeile |
| geplant für \(tag) | planned for \(day) | Abschnittszeile |
| Abschnitt \(n) | Section \(n) | VoiceOver |
| Bis hier als gelesen markieren | Mark as read up to here | Dialog |
| Markiert Abschnitt \(n). · Markiert die Abschnitte \(a) bis \(b). | Marks section \(n). · Marks sections \(a) to \(b). | Dialog |
| Ab hier wieder öffnen | Reopen from here | Dialog |
| Öffnet Abschnitt \(n) wieder. · Öffnet die Abschnitte \(a) bis \(b) wieder. | Reopens section \(n). · Reopens sections \(a) to \(b). | Dialog |
| Mehr · Pensum ändern · Plan beenden · Plan löschen | More · Change pace · End plan · Delete plan | Menü |
| Leseplan beenden? Sitzungen und Notizen bleiben erhalten. | End the reading plan? Sessions and notes are kept. | Dialog |
| Leseplan löschen? Sitzungen und Notizen bleiben erhalten. | Delete the reading plan? Sessions and notes are kept. | Dialog |
| Zu Ende gelesen am \(datum) | Finished on \(date) | Übersicht |
| Beendet am \(datum) · \(n) von \(m) Abschnitten gelesen | Ended on \(date) · \(n) of \(m) sections read | Übersicht |
| Mit einem Leseplan nennt sie dessen nächsten Abschnitt. | With a reading plan it names the plan's next section. | Einstellungen, Fußtext |

Datumsformen: „16.12.“ = `DateText.numericDay`; „24.12.2026“ = `DateText.numericDate`; „Do., 10.12.“ = `DateText.shortWeekday` + `numericDay`; „gestern“ und „heute“ wie in `TimeWithGodText.dayText` (`TimeWithGodSection.swift:85–95`; die Funktion dafür aus `private` herausnehmen, nicht kopieren). Im Dialog heißt es im Bild „Markiert die Abschnitte 9 und 10.“; gebaut wird einheitlich „… \(a) bis \(b)“.

Alle Texte der Zeilen und Karten entstehen in **`Notes/BibleReadingPlanText.swift`** (`enum`, statische Funktionen mit `calendar` und `locale`), damit sie ohne Ansicht prüfbar sind.

## Barrierefreiheit

- **Zustand nie nur als Farbe:** Haken und Kreis sind dekorativ (`accessibilityHidden`); jede Abschnittszeile ist ein Element mit Etikett „Abschnitt 9, 9,1–33“ und Wert gleich der zweiten Zeile („als Nächstes · war für gestern geplant“). Die Hervorhebung des nächsten Abschnitts trägt zusätzlich `.isSelected`.
- **Fortschritt:** `ProgressView` mit `accessibilityLabel("Leseplan")` und `accessibilityValue("8 von 16 Abschnitten gelesen")`.
- **Karte im Startblatt:** ein Element; Etikett „Leseplan, Römer · Abschnitt 9 von 16, 9,1–33“, Wert die Statuszeile, bei `isPlanSelected` `.isSelected`, sonst Hinweis „Übernehmen“.
- **Wochentage:** Knöpfe mindestens 44 × 44 Punkte, `.isSelected` für gewählte Tage, Etikett der ausgeschriebene Wochentag (`DateText.fullWeekdaySymbols`).
- **Zeile im Ordner:** Etikett „Leseplan“ bzw. „Leseplan anlegen“, die zweite Zeile als Wert (Muster `TimeWithGodSection.swift:54–56`); die UI-Tests lesen diesen Wert.
- **Treffflächen:** alle Zeilen und Knöpfe `minHeight: 44` mit `contentShape(Rectangle())`, wie im Startblatt.
- **Große Schrift:** kein `lineLimit` auf Stelle, Status und Ergebnis; Kopfzeilen der Übersicht (`HStack` mit zwei Texten) wechseln bei `dynamicTypeSize.isAccessibilitySize` in ein `VStack`. Der segmentierte `Picker` „Umfang“ wird in Bedienungshilfen-Größen zu `.menu` (abgeschnittene Segmenttexte wären ein Audit-Befund).
- **Farben:** Nebentexte `.secondaryText` (benannter Ton, `TimeWithGodSection.swift:33`), nie `.secondary` auf Material; „im Rückstand“ in `.secondaryText`, nicht in Orange (Kontrast, und der Hinweis soll neutral sein, LP5); der Haken in `Color.green` ist dekorativ.
- **Bewegung:** Das Rollen zum nächsten Abschnitt ohne Animation, wenn „Bewegung reduzieren“ an ist.
- **Audit:** drei Bildschirme in Standardgröße (im Pull-Request-Satz) und in AX5/dunkel (nur nachts, `nightly-only.txt`): „Bible Study › Leseplan anlegen“, „Bible Study › Leseplan“, „Bible Study starten (Leseplan)“. Jeder Audit ist eine eigene Testmethode mit frischem Start (kein Sammellauf, Zeitgrenze des Audits). Vor dem Audit der Übersicht `scrollPageClearOfBarEdges` (`ProjectProgressUITests.swift:151`; dafür in `UITestCase` verschieben), damit keine Zeile eine Leistenkante kreuzt.
- **Allowlist (`AuditAllowlist.swift`):** Befunde werden zuerst behoben. Ein Eintrag nur als `Entry` mit Audit-Art, Etikettmuster (regulärer Ausdruck über das ganze Etikett), `screens` mit genau den Namen oben (für AX5 über `withLargeText`) und schriftlichem Grund mit gemessenem Rahmen; keine Ausnahme je Audit-Art. Erwartbar ist höchstens der bekannte Dynamic-Type-Befund für zweizeilige Zeilen (wie „Bible Study“ in „Aufgaben“, `AuditAllowlist.swift:335–342`); er wird erst nach einer Messung mit `--repeat 4 --collect-all` eingetragen, nicht vorab.

## Dateien

Neu = **fett**. Pfade unter `app/`.

- Kern: **`Packages/TagwerkCore/Sources/TagwerkCore/BibleReadingPlan.swift`**, `…/BiblePassage.swift` (nur `Codable`), `…/BibleStudyReminders.swift`, Katalog des Pakets; Tests **`Packages/TagwerkCore/Tests/TagwerkCoreTests/BibleReadingPlanTests.swift`**, `BibleStudyRemindersTests.swift`.
- App: **`Tagwerk/Notes/BibleReadingPlanRecord.swift`**, **`Tagwerk/Notes/NoteStore+ReadingPlan.swift`**, **`Tagwerk/Notes/BibleReadingPlanSetupModel.swift`**, **`Tagwerk/Notes/BibleReadingPlanSheet.swift`**, **`Tagwerk/Notes/BibleReadingPlanPage.swift`**, **`Tagwerk/Notes/BibleReadingPlanText.swift`**, `Notes/NoteStore.swift`, `Notes/NoteStore+BibleStudy.swift`, `Notes/BibleStudyStartModel.swift`, `Notes/BibleStudyStartSheet.swift`, `Notes/NotesListView.swift`, `Tasks/TasksDestination.swift`, `Tasks/TaskListView.swift`, `Tasks/TasksEntrySection.swift`, `Routines/TimeWithGodSection.swift`, `Routines/BibleStudySettingsView.swift` (ein Satz), `Persistence/ModelContainerFactory.swift`, `Backup/BackupDTOs.swift`, `App/AppEnvironment.swift`, `App/UITestMode.swift`, `App/DemoData.swift`, `Tagwerk/Localizable.xcstrings`, `scripts/translations/en.json`.
- Tests der App: **`TagwerkTests/BibleReadingPlanStoreTests.swift`**, **`TagwerkTests/BibleReadingPlanSetupModelTests.swift`**, **`TagwerkTests/BibleReadingPlanTextTests.swift`**, `BibleStudyStartModelTests.swift`, `BackupTests.swift`, `ReloadAfterRestoreTests.swift`, `RoutineSheetTextTests.swift`.
- UI-Tests: **`TagwerkUITests/BibleReadingPlanUITests.swift`** (drei Klassen), `UITestCase.swift`, `ProjectProgressUITests.swift` (Helfer verschoben), `nightly-only.txt`, `ui-test-durations.txt`, `AuditAllowlist.swift` nur bei gemessenem Befund.

## Tests und CI

Kein lokales `xcodebuild`, kein eigener Aufruf von `app/test-all.sh`, kein eigener Simulator (`AGENTS.md`). Getestet wird der gepushte Commit.

| Kürzel | Befehl | Wann |
|---|---|---|
| `FAST` | `scripts/ci-remote-test.py BibleStudyUITests/testStartSheetSuggestsNextVerse --fast yes` | Nach jedem Task (Tasks 1–4, 8 und 9 ändern keinen Bildschirm): Paket- und App-Unit-Tests, Katalogprüfung, dazu ein kurzer UI-Test als Auswahl. |
| `UI-NEU` | `scripts/ci-remote-test.py BibleReadingPlanUITests BibleReadingPlanProgressUITests --fast yes` | Nach den Tasks 5, 6, 7 und 10. |
| `UI-BESTAND` | `scripts/ci-remote-test.py BibleStudyUITests BibleStudyTasksUITests RoutineUITests NotesUITests BackupUITests` | Nach Task 6 und 7 (Startblatt, Ordner, Zeilen geändert) und am Ende. |
| `UI-AX5` | `scripts/ci-remote-test.py BibleReadingPlanLargeTextUITests` | Einmal nach Task 10 (die Klasse läuft sonst nur nachts). |
| `MESSEN` | `scripts/ci-remote-test.py BibleReadingPlanUITests BibleReadingPlanProgressUITests --repeat 4 --collect-all` | Einmal am Ende: Wackeln und Audit-Befunde der neuen Klassen messen; nur dafür `--repeat`. |

Exit-Codes: 0 grün, 1 Test rot, 3 abgelehnt (Branch nicht gepusht), 4 Wartezeit abgelaufen (weiter mit `--attach RUN_ID`). Ein voller Lauf vor dem Pull Request ist nicht nötig; die Pflicht-Checks `Tests (fast)` und `Tests (ui)` laufen am Pull Request. Ein roter Test, auch ein fremder, wird untersucht und behoben, nicht nur neu gestartet.

---

## Tasks

Ein Branch `feat/bible-reading-plan` von `main`, ein Umsetzer, Tasks in dieser Reihenfolge. Jeder Task endet mit einem Commit und dem genannten CI-Lauf.

### Task 1: Einteilung (`BibleReadingPlanBuilder`)

**Dateien:** `BibleReadingPlan.swift` (neu), `BiblePassage.swift`, `BibleReadingPlanTests.swift` (neu).

- [ ] `BibleReference: Codable` ergänzen (keine eigene Kodierung nötig).
- [ ] `BibleReadingSection`, `BibleReadingUnit`, `BibleReadingPlanBuilder` nach dem Abschnitt „Datenmodell“.

**Tests (`BibleReadingPlanTests`, Swift Testing):**
- `sections_chapters_oneADay_coversRomansInSixteenSections`: Buch 45, ab 1,1 bis Kapitel 16, `chapters`, 1 → 16 Abschnitte, erster 1,1–1,32, letzter 16,1–16,27.
- `sections_chapters_threeADay_lastSectionTakesTheRest`: 6 Abschnitte, letzter 16,1–16,27.
- `sections_chapterRange_staysInsideRange`: Kapitel 9 bis 11 → 9,1–33, 10,1–21, 11,1–36.
- `sections_verses_splitsRomansIntoTwentyNineSections`: `verses`, 15 → 29 Abschnitte; die ersten zwei 1,1–16 und 1,17–32; Kapitel 5 ein Abschnitt; Kapitel 8 drei Abschnitte zu 13 Versen; letzter 16,15–27.
- `sections_verses_shortChapterStaysWhole`: Psalmen (Buch 19), Kapitel 117 bis 117, 15 → ein Abschnitt 117,1–2.
- `sections_fromMidChapter_startsAtThatVerse`: ab 9,19 bis Kapitel 10, `chapters`, 1 → 9,19–33 und 10,1–21; mit `verses`, 15 → erster Abschnitt 9,19–33.
- `sections_invalidInput_isEmpty`: Buch 0 und 67, `toChapter` 17, `toChapter` vor dem Start, `amount` 0, Startvers 99.
- `sections_everyBook_coverEveryVerseExactlyOnce`: für alle 66 Bücher, beide Einteilungen (Mengen 1, 3 und 5, 15, 60): Der erste Abschnitt beginnt bei 1,1, der letzte endet am letzten Vers, jeder Abschnitt beginnt mit dem Vers nach dem Ende des vorigen, kein Abschnitt ist leer.

**CI:** `FAST`. **Commit:** `feat: split a Bible book into reading plan sections`.

### Task 2: Planregeln (`BibleReadingPlan`)

**Dateien:** `BibleReadingPlan.swift`, `BibleReadingPlanTests.swift`.

- [ ] `BibleReadingPlan` mit `Reading`, `Status`, den abgeleiteten Werten und den fünf Änderungen nach „Datenmodell“.

**Tests (gleiche Suite; Kalender gregorianisch, `de_DE`, Zeitzone Europe/Berlin; Plan „Römer, 1 Kapitel je Tag, ab Montag, 30.11.2026“):**
- `next_withoutProgress_isFirstSection`
- `next_insideSection_offersTheRest`: `readThrough` 9,18 → Index 8, Stelle 9,19–33, `isRest`.
- `next_finishedPlan_isNil`
- `doneCount_countsSectionsUpToThePointer`
- `advance_contiguousSession_movesPointer`: 8,39 gelesen, Sitzung 9,1–9,33 → `true`, `doneCount` 9.
- `advance_sessionPastSectionEnd_completesSeveralSections`: Sitzung 9,1–10,21 → `doneCount` 10.
- `advance_sessionStartingEarlier_stillCounts`: Sitzung 8,30–9,10 → Zeiger 9,10.
- `advance_sessionAfterGap_changesNothing`: Sitzung 10,1–10,21 bei Zeiger 8,39 → `false`.
- `advance_sessionBehindPointer_changesNothing`: Sitzung 3,1–3,31.
- `advance_endPastPlanEnd_clampsAndFinishes`: Plan Kapitel 9–11, Sitzung 11,1–12,5 → Zeiger 11,36, `isFinished`.
- `markRead_movesPointerToSectionEnd_andNeverBack`
- `reopen_movesPointerBeforeTheSection`: `reopen(fromSection: 0)` → `readThrough == nil`; Index hinter `doneCount` ändert nichts.
- `dueCount_everyDay_countsDaysFromAnchor`: 09.12.2026 → 10; 29.11.2026 → 0; weit in der Zukunft → 16.
- `dueCount_weekdaysOnly_skipsWeekend`: Mo–Fr, 09.12.2026 → 8.
- `dueDay_isTheNthReadingDay`: Mo–Fr, Abschnitt Index 5 → Montag, 07.12.2026.
- `status_coversEveryCase`: `behind(1)` bei 8 gelesen am 09.12.; `dueToday` bei 9; `upToDate` bei 10; `restDay` am Samstag mit Mo–Fr und vollem Stand; `notStarted` vor dem Anker; `finished`.
- `projectedEnd_behind_movesBack`: 8 gelesen am 09.12. → 16.12.2026.
- `projectedEnd_upToDate_countsFromTomorrow`: 10 gelesen am 09.12. → 15.12.2026.
- `projectedEnd_notStarted_isPlannedEnd`: Start 09.12., täglich → 24.12.2026; `verses` 15 mit Mo–Fr → 18.01.2027.
- `redistribute_clearsBacklog_andKeepsSections`: danach `status == .dueToday`, Abschnitte unverändert.
- `resplit_keepsReadSections_andRebuildsTheRest`: 8 gelesen, auf `verses` 15 → die ersten 8 unverändert, der neunte 9,1–17; Zeiger 9,18 und `chapters` 2 → der neunte 9,19–10,21.
- `weekdays_empty_countsAsEveryDay`

**CI:** `FAST`. **Commit:** `feat: add reading plan progress and schedule rules`.

### Task 3: Modell und Speicher

**Dateien:** `BibleReadingPlanRecord.swift` (neu), `NoteStore+ReadingPlan.swift` (neu), `NoteStore.swift`, `NoteStore+BibleStudy.swift`, `ModelContainerFactory.swift`, `BibleReadingPlanStoreTests.swift` (neu).

- [ ] Modell, Schema-Eintrag, Zwischenspeicher, Funktionen und `ReadingPlanOffer` nach „Speicher in der App“.
- [ ] Einhängen in `completeSession`.

**Tests (`BibleReadingPlanStoreTests`, Aufbau wie `BibleStudyStoreTests.swift:8–20` mit eigener Uhr):**
- `createPlan_storesSectionsAndIsActive`
- `createPlan_whileOneRuns_isRefused`
- `createPlan_invalidRange_isRefused`
- `record_roundTripsThroughThePlanValue`: `apply` und `plan` ergeben denselben Wert; unlesbare `sectionsData` → `plan == nil`.
- `completeSession_contiguous_advancesThePlan`: Plan Römer, Sitzung 1,1 offen gestartet, abgeschlossen mit Ende 1,32 → `doneCount` 1.
- `completeSession_twice_advancesOnce`
- `completeSession_otherBook_leavesThePlanAlone`
- `completeSession_freeText_leavesThePlanAlone`: Stelle „Einleitung“.
- `completeSession_lastSection_closesThePlan`: `closedAt` gesetzt, `activeReadingPlan == nil`.
- `markRead_andReopen_moveThePointer`
- `reopen_closedPlan_reactivatesIt_unlessAnotherRuns`
- `updatePlan_changedPace_resplitsAndReschedules`; `updatePlan_onlyWeekdays_keepsSections`
- `closePlan_keepsSessionsAndNotes`; `deletePlan_removesOnlyThePlan`
- `offer_namesNextSectionStatusAndEnd`; `offer_withoutActivePlan_isNil`
- `reminderPlanPassage_namesBookAndNextSection`
- `everyChange_notifiesBibleStudyObserver`: `onBibleStudyChanged` zählt bei Anlegen, Markieren, Öffnen, Neuverteilen, Ändern, Beenden und Löschen je einmal.

**CI:** `FAST`. **Commit:** `feat: persist Bible reading plans and advance them from sessions`.

### Task 4: Sicherung

**Dateien:** `BackupDTOs.swift`, `BackupTests.swift`, `ReloadAfterRestoreTests.swift`.

- [ ] `BibleReadingPlanBackup` und die fünf Stellen nach „Sicherung“.

**Tests (in `BackupTests`, neben den Fällen der Sitzungen bei `:877–897` und `:1306`):**
- `readingPlans_roundTripWithPrivateContent`: alle Felder gleich, auch `sectionsData` und `closedAt`.
- `readingPlans_areLeftOutWithoutPrivateContent`
- `restore_withoutPrivateContent_keepsReadingPlansOfThisDevice`
- `restore_fileFromBeforeReadingPlans_reads`: der Schlüssel `bibleReadingPlans` wird aus dem JSON entfernt (Muster `:886–893`); die Datei lässt sich lesen, danach gibt es keinen Plan.
- In `ReloadAfterRestoreTests`: `restore_reloadsReadingPlans` (der Speicher zeigt nach der Wiederherstellung den Plan der Datei).

**CI:** `FAST`. **Commit:** `feat: include Bible reading plans in the backup`.

### Task 5: Texte und Blatt „Leseplan“

**Dateien:** `BibleReadingPlanText.swift` (neu), `BibleReadingPlanSetupModel.swift` (neu), `BibleReadingPlanSheet.swift` (neu), `NotesListView.swift` (Zeile „Leseplan anlegen“ und Blatt), Katalog, `en.json`; Tests `BibleReadingPlanTextTests.swift` (neu), `BibleReadingPlanSetupModelTests.swift` (neu), `BibleReadingPlanUITests.swift` (neu, erste Klasse).

- [ ] `BibleReadingPlanText` mit allen Zeilen- und Statustexten der Tabelle „Texte“.
- [ ] Modell und Blatt nach „Blatt ‚Leseplan‘“. In diesem Task öffnet die Zeile im Ordner nur das Blatt; nach dem Anlegen schließt es (die Übersicht folgt in Task 7).
- [ ] `TimeWithGodText.dayText` für den Text „gestern“ zugänglich machen.

**Tests:**
- `BibleReadingPlanTextTests`: `title_namesBookAndSection`; `statusLine_dueToday`; `statusLine_behind_singularAndPlural`; `statusLine_upToDate_namesPlannedDay`; `statusLine_restDay`; `statusLine_notStarted`; `rowSubtitle_dueToday_saysToday`; `rowSubtitle_upToDate_saysNext`; `routineDetail_namesBookAndPassage`; `sectionState_read_next_planned`; `sectionState_next_wasPlannedYesterday`; `sectionState_rest_namesLastReadVerse`; `closedHeadline_finishedAndEnded`; `markMessage_singleAndRange`.
- `BibleReadingPlanSetupModelTests`: `defaults_lastBookWholeBookOneChapterEveryDayFromToday`; `defaults_withoutSession_startWithGenesis`; `summary_namesSectionCountAndEndDay` („16 Abschnitte · bis Do., 24.12.2026“ bei heute = 09.12.2026); `detail_namesFirstAndLastSection`; `changingBook_resetsScopeToWholeBook`; `toChapter_neverBeforeFromChapter`; `unitVerses_usesVerseAmount` (29 Abschnitte); `noWeekday_disablesSaveAndDropsEndDay`; `save_createsThePlan`; `edit_startsWithStoredPaceAndSavesIt`; `edit_summaryCountsOnlyTheRest`.
- `BibleReadingPlanUITests` (Unterklasse von `BibleStudyUITestCase`, ohne Demo-Plan): `testCreatePlanShowsSummaryAndAddsPlanRow` (Ordner öffnen, „Leseplan anlegen“, Ergebnis beginnt mit „16 Abschnitte · bis“, `readingPlan.setup.save`, danach beginnt der Wert der Zeile `readingPlan.row` mit „Römer · Abschnitt 1 von 16“); `testCreatePlanByVersesChangesSectionCount` („Verse“ wählen → Ergebnis beginnt mit „29 Abschnitte“); `testCreatePlanWithoutReadingDayCannotBeSaved` (alle sieben Tage abwählen → Hinweis sichtbar, Knopf gesperrt); `testCreatePlanAudit` (Bildschirm „Bible Study › Leseplan anlegen“).

**CI:** `UI-NEU` (die zweite Klasse gibt es noch nicht; nur `BibleReadingPlanUITests` nennen). **Commit:** `feat: create a Bible reading plan`.

### Task 6: Startblatt mit dem nächsten Abschnitt

**Dateien:** `BibleStudyStartModel.swift`, `BibleStudyStartSheet.swift`, `UITestMode.swift`, `DemoData.swift`, `UITestCase.swift`, `BibleStudyStartModelTests.swift`, `BibleReadingPlanUITests.swift` (zweite Klasse), `ui-test-durations.txt`.

- [ ] Modell und Blatt nach „Startblatt“.
- [ ] `UITestMode.readingPlanArgument = "-TagwerkUITestReadingPlan"` mit `isReadingPlanRequested` (beide Zweige der `#if`, Muster `adviceArgument`, `UITestMode.swift:43–45, 54, 150`). `DemoData.seedNotes` (`:157–163`) legt damit nach der Römer-Sitzung einen Plan an: Römer ganz, `chapters`, 1, alle Tage, Beginn heute minus 4 Tage, danach `markReadingPlanRead(throughSection: 2)`. Zustand: 3 von 16 gelesen, 1 Lesetag im Rückstand, nächster Abschnitt 4,1–25. `UITestCase.readingPlanArguments = ["-TagwerkUITestReadingPlan"]`.
- [ ] Zeilen in `ui-test-durations.txt`: `BibleReadingPlanUITests 200`, `BibleReadingPlanProgressUITests 360`, `BibleReadingPlanLargeTextUITests 240` (Schätzwerte; nach dem ersten CI-Lauf aus den Zeilen „started“/„passed“ nachmessen).

**Tests:**
- `BibleStudyStartModelTests` (neu): `init_withActivePlan_preselectsThePlanSection`; `init_withoutPlan_keepsTheSessionSuggestion`; `isPlanSelected_followsBookAndPassage` (Ende ändern → `false`); `select_otherBook_deselectsThePlan`; `select_planBook_selectsThePlanAgain`; `selectPlan_restoresThePlanSection_andLeavesFreeText`; `hint_withPlanSelected_namesTheSection`; `hint_restOfSection_saysRest`; `startTitle_withPlan_namesTheWholeSection` („Sitzung starten · Römer 4,1–25“); `start_withPlanSection_storesTheChosenEnd`.
- `BibleReadingPlanProgressUITests` (Unterklasse von `BibleStudyUITestCase`, `extraLaunchArguments = UITestCase.readingPlanArguments`): `testStartSheetOffersPlanSection` (`readingPlan.start.card` vorhanden und gewählt; `bibleStudy.start` heißt „Sitzung starten · Römer 4,1–25“); `testOtherBookKeepsPlanOneTapAway` („Anderes …“ → „Offb“ → Offenbarung; die Karte zeigt „Übernehmen“; ein Tipp darauf stellt den Knopftext wieder her); `testCompletingSessionAdvancesPlan` (starten, `bibleSession.complete`, `bibleSession.confirm` heißt „Abschließen · 4,1–25“, bestätigen, `leaveNote()`, der Wert der Zeile `readingPlan.row` beginnt mit „Römer · Abschnitt 5 von 16“); `testStartSheetWithPlanAudit` (Bildschirm „Bible Study starten (Leseplan)“).

**CI:** `UI-NEU`, danach `UI-BESTAND`. **Commit:** `feat: offer the next reading plan section when a session starts`.

### Task 7: Übersicht, Einstieg, Ändern, Beenden, Löschen

**Dateien:** `BibleReadingPlanPage.swift` (neu), `TasksDestination.swift`, `TaskListView.swift`, `NotesListView.swift`, `BibleReadingPlanUITests.swift`.

- [ ] `case readingPlan` in `TasksDestination` (mit Kommentar) und die Seite in `TaskListView.swift:114–125`. Alle weiteren `switch`-Anweisungen über `TasksDestination` nachziehen (der Compiler nennt sie).
- [ ] Seite nach „Übersicht“; Zeile im Ordner nach „Einstieg und Zeilen“ (mit Plan führt sie zur Seite; nach dem Anlegen aus dem Blatt folgt `tasksPath.append(.readingPlan)`).

**Tests (`BibleReadingPlanProgressUITests`):**
- `testOverviewShowsProgressAndBacklog`: Zeile öffnen; `readingPlan.progress` hat den Wert „3 von 16 Abschnitten gelesen“; ein Text beginnt mit „1 Lesetag im Rückstand“; `readingPlan.section.4` ist gewählt.
- `testOverviewMarksSectionReadAndReopensIt`: Tipp auf `readingPlan.section.5`, „Bis hier als gelesen markieren“ → Wert „5 von 16 Abschnitten gelesen“; Tipp auf `readingPlan.section.5`, „Ab hier wieder öffnen“ → „4 von 16 Abschnitten gelesen“.
- `testRedistributeClearsBacklog`: `readingPlan.redistribute` → der Text „1 Lesetag im Rückstand“ verschwindet (`waitUntilGone`).
- `testChangePaceKeepsReadSections`: Menü, „Pensum ändern“, Stepper einmal erhöhen, „Sichern“ → der Wert von `readingPlan.progress` beginnt mit „3 von“ und endet nicht mehr auf „16 Abschnitten gelesen“.
- `testEndAndDeletePlan`: Menü, „Plan beenden“, bestätigen → ein Text beginnt mit „Beendet am“ und „Neuen Leseplan anlegen“ ist da; Menü, „Plan löschen“, bestätigen → zurück im Ordner zeigt `readingPlan.row` „Leseplan anlegen“.
- `testOverviewAudit`: Bildschirm „Bible Study › Leseplan“ (vorher `scrollPageClearOfBarEdges`).
- In `BibleReadingPlanUITests.testCreatePlanShowsSummaryAndAddsPlanRow`: Erwartung ergänzen, dass nach dem Anlegen die Übersicht offen ist (Navigationstitel „Leseplan“).

**CI:** `UI-NEU`, danach `UI-BESTAND`. **Commit:** `feat: add the reading plan overview with manual progress and plan changes`.

### Task 8: Zeilen in „Zeit mit Gott“ und „Aufgaben“

**Dateien:** `TimeWithGodSection.swift`, `TasksEntrySection.swift`, `RoutineSheetTextTests.swift`.

- [ ] Nach „Einstieg und Zeilen“. Die Titel der Zeilen („Bible Study starten“, „Bible Study“) bleiben, damit `RoutineUITests` und die Allowlist-Einträge `AuditAllowlist.swift:331, 335` weiter passen; das Muster „Zuletzt: .*“ dort um „Leseplan: .*“ ergänzen, mit demselben Grund (gleiche Zeile, anderer Text).

**Tests (`TimeWithGodTextTests` in `RoutineSheetTextTests.swift:16`):** `bibleState_withPlanOffer_namesThePlanSection`; `bibleState_withOpenSession_keepsTheSessionText`; `bibleState_withoutPlan_isUnchanged`.

**CI:** `FAST`. **Commit:** `feat: show the reading plan section in the routine and task rows`.

### Task 9: Erinnerung

**Dateien:** `BibleStudyReminders.swift`, Katalog des Pakets, `AppEnvironment.swift`, `BibleStudySettingsView.swift`, `BibleStudyRemindersTests.swift`.

- [ ] Nach „Erinnerung“.

**Tests (`BibleStudyRemindersTests`, neben `:162`):** `planPassageText_namesBookAndSection` („Leseplan: Römer 9,1–33“, englisch „Reading plan: Romans 9,1–33“); `planPassageText_switchedOff_isNil`; `planPassageText_withoutBookOrPassage_isNil`; `plan_bodyCarriesThePlanPassage` („Zeit für Bible Study. Leseplan: Römer 9,1–33.“).

**CI:** `FAST`. **Commit:** `feat: name the reading plan section in the Bible Study reminder`.

### Task 10: Große Schrift, Audit-Messung, Abschluss

**Dateien:** `BibleReadingPlanUITests.swift` (dritte Klasse), `nightly-only.txt`, `ui-test-durations.txt`, `AuditAllowlist.swift` (nur bei Befund), `TODO.md`.

- [ ] `BibleReadingPlanLargeTextUITests` nach dem Muster `ReminderDefaultsLargeTextUITests` (`ReminderDefaultsUITests.swift:117–122`), Startargumente AX5, dunkel, `AuditAllowlist.fixedClockArguments` und `readingPlanArguments`; Audit nur `.textClipped` und `.contrast`; drei Methoden mit frischem Start: `testCreatePlanAuditLargestTextAndDark`, `testStartSheetWithPlanAuditLargestTextAndDark`, `testOverviewAuditLargestTextAndDark` (Bildschirmnamen mit „AX5/dark “ davor).
- [ ] `nightly-only.txt`: Eintrag `BibleReadingPlanLargeTextUITests` mit einer Kommentarzeile.
- [ ] `UI-AX5` und `MESSEN` laufen lassen. Jeden Befund beheben; nur was sich nachweislich nicht beheben lässt, nach den Regeln im Abschnitt „Barrierefreiheit“ eintragen. Gewichte in `ui-test-durations.txt` aus dem Lauf nachmessen.
- [ ] `scripts/sync-strings.sh --check` und `scripts/check-strings.py --require-english` grün (Teil von `--fast yes`).
- [ ] Vor dem Pull Request: `TODO.md` mit dem Stand abgleichen (`t3gh sync --json`, #239 über `t3gh move`), Pull Request mit `Closes #239`, Verweis auf Mockups und diesen Plan sowie der Geräteliste unten.

**CI:** `UI-AX5`, `MESSEN`, `UI-BESTAND`. **Commit:** `test: audit the reading plan screens at the largest text size`.

## Geräteprüfung (Nutzer am iPhone, vor dem Merge)

| Nr. | Schritt | Erwartung |
|---|---|---|
| G1 | Ordner „Bible Study“ › „Leseplan anlegen“, Römer, Vorgaben | „16 Abschnitte · bis …“, nach „Anlegen“ die Übersicht |
| G2 | „Bible Study starten“ aus dem Tagesabschluss | Karte „Leseplan“ gewählt, Knopf „Sitzung starten · Römer 1,1–32“ |
| G3 | Sitzung abschließen, Ende übernehmen | Übersicht: 1 von 16 gelesen, nächster Abschnitt 2,1–29 |
| G4 | Sitzung im Plan, Ende früher wählen (2,10) | Startblatt am nächsten Tag: „Rest von Abschnitt 2“, 2,11–29 |
| G5 | Sitzung in einem anderen Buch | Plan unverändert |
| G6 | Übersicht: Abschnitt markieren, wieder öffnen | Balken und Zeilen folgen |
| G7 | Datum zwei Tage vorstellen | „2 Lesetage im Rückstand“, Ende zwei Tage später; „Ab heute neu verteilen“ löscht den Hinweis |
| G8 | „Pensum ändern“ auf Verse | Gelesene Abschnitte bleiben, der Rest ist neu geteilt |
| G9 | Erinnerung mit „Stelle in der Mitteilung zeigen“ | „Zeit für Bible Study. Leseplan: Römer …“ |
| G10 | Sicherung mit privaten Inhalten erstellen, Plan löschen, wiederherstellen | Plan und Stand sind zurück |
| G11 | VoiceOver auf Übersicht und Startblatt; größte Schrift | Zustand wird vorgelesen, kein Text abgeschnitten |

## Risiken

| Risiko | Folge | Gegenmaßnahme |
|---|---|---|
| Die Verstabelle ist vorläufig (4. Mose, Apostelgeschichte 19). | Ein Abschnitt kann um einen Vers neben der gedruckten Ausgabe liegen. | Abschnitte sind gespeichert (A2) und ändern sich bei einer Korrektur nicht; das Ende ist beim Abschließen frei wählbar. |
| Schnitte nach Verszahl trennen Sinneinheiten (A4). | Ein Abschnitt endet mitten im Gedanken. | Vorgabe ist „Kapitel“ (LP1); Fußtext im Blatt; Weiterlesen zählt. |
| Automatisches Weiterschieben zählt eine Sitzung, die der Nutzer nicht als Plan gemeint hat (gleiches Buch, gleiche Stelle). | Plan ist einen Abschnitt weiter. | „Ab hier wieder öffnen“ in der Übersicht; die Regel verlangt den Anschluss an die Planstelle. |
| Der Tag wechselt um 04:00 (A1), der Kalender um Mitternacht. | „Heute fällig“ kann nachts vom Kalenderdatum abweichen. | Gleiche Regel wie der Sitzungsstart; im Test mit festem `today` geprüft. |
| Neue zweizeilige Zeilen im Audit (Dynamic Type) | Rote Audits auf CI | Eigene Testmethode je Bildschirm, Messung mit `--repeat 4 --collect-all` vor einem Allowlist-Eintrag. |
| Zusätzliche Zeile im Ordner „Bible Study“ verschiebt Zeilen | Bestehende Tests finden „Bible Study starten“ nicht mehr ohne Rollen | Die neue Zeile steht unter „Bible Study starten“; `UI-BESTAND` nach Task 5 bis 7. |
