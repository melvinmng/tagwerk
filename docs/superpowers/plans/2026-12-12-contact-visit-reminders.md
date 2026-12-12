# Freunde und Melde-Ampel – Implementation Plan

> **For agentic workers:** Strang für Strang, Task für Task, jeweils mit TDD (erst der Test, dann der Code). Schritte als Checkbox (`- [ ]`). Umsetzer: Sonnet; Review durch die Hauptsitzung. Höchstens zwei Umsetzungsagenten gleichzeitig.

> **Status:** Stand 12.12.2026. Die Entscheidungen des Besitzers liegen vor (Abschnitt „Entscheidungen“), nichts ist gebaut, nichts im Simulator oder am Gerät geprüft. Code-Stand der Befunde: `5d1568f1` (`feat/contact-visit-reminders`, fachlich gleich `main` bei `e9cc17ec`). Alle Pfade und Zeilenangaben wurden für diesen Plan im Quelltext nachgelesen.

**Goal:** Der Besitzer übernimmt ausgewählte Kontakte als „Freunde“, hält Treffen, Telefonate und Nachrichten fest und sieht an einer Ampel je Person, bei wem es Zeit wäre, sich zu melden. Ein Vorschlag pro Tag steht im Tagesstart und lässt sich als Aufgabe übernehmen; die Abendroutine und vergangene Kalendertermine schlagen Einträge zum Bestätigen vor.

**Architecture:** Die Ampel-Regeln liegen als reine Wertetypen in `TagwerkCore` (`FriendLamp`, später `FriendEventMatcher`). Die App speichert drei neue SwiftData-Modelle (`FriendRecord`, `FriendContactRecord`, `FriendSuggestionDismissal`) ohne Beziehungen und greift nur über `FriendsStore` darauf zu; `FriendsModel` (`@Observable`, in `AppEnvironment`) liefert den Ansichten Abschnitte, Zähler und Vorschläge. Der Einstieg ist eine Zeile am Kopf von „Aufgaben“ mit Seiten im Navigationsstapel (`TasksDestination`). Die Kontaktauswahl läuft über `CNContactPickerViewController` ohne Berechtigung; die App behält eine Kopie von Name, Vorschaubild und Geburtstag.

**Tech Stack:** Swift 6, SwiftUI (iOS 27), SwiftData, ContactsUI (nur die Auswahl), EventKit über `RemindersKit`, App Intents, Swift Testing, XCUITest (`performAccessibilityAudit`), String Catalogs (Deutsch als Quellsprache, Englisch).

**Spec:** `docs/superpowers/specs/2026-12-12-contact-visit-reminders-design.md` (Abschnitt „Entscheidungen des Besitzers“ ist verbindlich). Mockups: `docs/superpowers/mockups/2026-12-12-kontakte-melde-ampel-mockups.html`. Formvorlage: `2026-12-09-bible-reading-plan.md`.

**Nicht in diesem Plan:** Widget (KA7a, Strang S6 entfällt), Mitteilungen, Zeile in „Planen“, Apple Watch, Telefonnummern und Tasten „Anrufen“/„Nachricht“, Abgleich zurück ins Adressbuch, Gruppen-Treffen, Statistiken, Freunde in KI-Planung oder Assistent.

## Entscheidungen (vom Besitzer, 12.12.2026, nicht neu verhandeln)

| Kürzel | Entscheidung | Wo im Plan |
|---|---|---|
| KA1a | Zeile „Freunde“ am Kopf von „Aufgaben“; Tab-Leiste unverändert | S2 |
| KA2a | Kontaktauswahl von iOS mit Mehrfachauswahl, ohne Berechtigung | S2 |
| KA3c | getroffen 1, **telefoniert 1**, geschrieben ¼ | S1 (`FriendContactKind.weightQuarters`) |
| KA4b | drei Kreise (14, 28, 84 Tage), eigener Wert pro Person | S1, S2 |
| KA5a | Grün / Gelb / Rot ab Fälligkeitstag, Grau für „Noch offen“ und „Pausiert“, höchstens drei unter „Jetzt melden“ | S1, S2 |
| KA6b | ein Vorschlag pro Tag im Tagesstart mit „Als Aufgabe übernehmen“; keine Mitteilung | S3 |
| KA7a | kein Widget | – |
| KA8c | Frage in der Abendroutine und Vorschläge aus vergangenen Kalenderterminen | S4, S5 |

Dazu aus dem Entwurf: keine Telefonnummer; Geburtstag nur als Marke; Freunde für Assistent und KI-Planung unsichtbar; keine Watch.

## Annahmen (gesetzt, gekennzeichnet)

| Nr. | Annahme | Begründung |
|---|---|---|
| A1 | „Heute“ ist der Kalendertag (`PlanDay(date: now, calendar:)`). Nur die Abendroutine trägt für ihren Routinetag ein (`RoutinesModel.eveningDay`, vor 04:00 der Vortag). | Wer um 00:30 den Tagesabschluss macht, meint den vergangenen Abend. |
| A2 | Die Rundung der Vorwarnzeit ist kaufmännisch: V = größerer Wert aus 2 und (R + 2) ÷ 4 (ganzzahlig). Die Ruhe einer Nachricht ist (R + 3) ÷ 4 (ganzzahlig, also aufgerundet). | Ergibt die Beispiele aus Abschnitt 6 des Entwurfs (R = 14: Ruhe 4, V = 4) ohne Gleitkommazahlen. |
| A3 | Der Rhythmus liegt zwischen 1 und 365 Tagen; Werte außerhalb werden begrenzt. | Eigener Wert pro Person ist frei wählbar. |
| A4 | „Später“ setzt `snoozedUntil` auf heute + 7 Tage. Die Ampel der Person folgt der Formel (späterer Tag aus F und dem Später-Tag) und zeigt bis dahin Grün oder Gelb mit dem Zusatz „Später bis …“. | Entwurf Abschnitt 6, Schritt 2. Die Formel wird nicht geändert; der Zusatz verhindert, dass Grün als „alles gut“ missverstanden wird. |
| A5 | Geburtstag am 29. Februar zählt in Jahren ohne Schalttag am 28. Februar. „In den nächsten 7 Tagen“ heißt heute bis heute + 7. | Im Entwurf nicht geregelt. |
| A6 | Der Verweis zwischen Person und übernommener Aufgabe liegt bei der Person (`FriendRecord.taskKey` = `TaskID.key`), nicht in `LocalTask`. | Abweichung vom Entwurf (Abschnitt 8 nennt `LocalTask.swift`): Der Abhak-Haken `TaskListModel.onCompletedItem` arbeitet mit `TaskItem`/`TaskID`; so bleiben `LocalTask`, `LocalTaskProvider` und `LocalTaskBackup` unverändert. |
| A7 | Titel der übernommenen Aufgabe: „Bei \(Vorname) melden“ (englisch „Get in touch with \(first name)“), fällig heute, ohne Uhrzeit, Quelle lokal. | Entscheidung des Besitzers 12.12. (O2), statt „Bei David melden“ aus dem Mockup. |
| A8 | Die Rückfrage nach dem Abhaken lebt nur im Arbeitsspeicher. Wird die App vorher beendet (Abhaken auf der Watch, im Widget), entfällt sie. | Kein neues Modell für einen Zustand von Sekunden. |
| A9 | In UI-Tests gibt es Freunde nur mit dem Startargument `-TagwerkUITestFriends`. Die Zeile „Freunde“ selbst ist immer da. | Die bestehenden Tests sollen ihre Listen behalten; die neue Zeile verschiebt den Kopf von „Aufgaben“ aber um eine Zeile (Risiko R4). |
| A10 | Die Systemauswahl der Kontakte wird in UI-Tests nicht bedient. Mit `-TagwerkUITestFriends` liefert „Aus Kontakten auswählen …“ drei feste Personen. | Die Auswahl läuft außerhalb des App-Prozesses und hängt am Adressbuch des Simulators. Das echte Verhalten prüft der Besitzer (G1–G3). |
| A11 | iOS lässt je App zehn App-Kurzbefehle zu, und alle zehn sind vergeben (`Intents/TagwerkIntents.swift:200–201`, zehn Einträge in `TagwerkShortcuts`). | Im Code so festgehalten; für iOS 27 nicht neu nachgeprüft. Folge: „Freund gesehen“ ist eine Aktion ohne fertigen Siri-Satz (offener Punkt O1). |

## Abweichungen vom Entwurf und Korrekturen

Im Entwurf berichtigt (Abschnitt 11 dort): vier Einstiege statt zwei am Kopf von „Aufgaben“; vergangene Termine liest der vorhandene `EventSearchReader`, neu ist nur das Feld für Teilnehmernamen; `PlanDay.dayKey` gibt es nicht, der Tagesschlüssel ist `NoteDayKey.string(_:)`; die zehn App-Kurzbefehle sind vergeben. Nur im Plan anders als im Entwurf: A6 (Verweis bei der Person statt in `LocalTask`).

## Global Constraints

- **Texte:** Deutsch im Quelltext, Englisch im Katalog. Jeder Task trägt seine Zeichenketten selbst ein: `scripts/sync-strings.sh`, Englisch in `scripts/translations/en.json`, `scripts/apply-translations.py`; prüfen mit `scripts/sync-strings.sh --check` und `scripts/check-strings.py --require-english`. Texte aus `TagwerkCore` stehen im Katalog des Pakets, Texte der App in `app/Tagwerk/Localizable.xcstrings`. Kataloge nie von Hand zusammenführen (`scripts/merge-xcstrings.py` ist der Merge-Treiber).
- **Mehrzahl:** zwei Texte und `count == 1 ? … : …` (`Tasks/TaskRow.swift`), keine Pluralvarianten im Katalog.
- **Gespeicherte Werte:** Neue Modelle haben überall Standardwerte, nichts Eindeutiges, keine Beziehungen. Neue Felder in `AppSettings` haben Standardwerte. In `BackupDTOs.swift` nur neue Felder mit `decodeIfPresent`; `BackupRules.schemaVersion` bleibt. Sicherungen von vor diesem Plan lesen sich wie vorher.
- **Schreiben nur über den Speicher:** Keine Ansicht ändert `FriendRecord` oder `FriendContactRecord` direkt; alles läuft über `FriendsStore`.
- **Navigation:** Listen und Personenseite sind Seiten im Stapel von „Aufgaben“ (`TasksDestination`), Erfassen und Importieren sind Blätter mit „Abbrechen“ und Bestätigung.
- **Datenschutz:** Freunde, Verlauf und Notizen gehen nicht an ChatGPT, nicht in die App Group, nicht in den Widget-Schnappschuss, nicht in `AppTools` und nicht in die Suche des Assistenten (`AI/AppTools+Search.swift:55` baut seine Quellen selbst; dort kommt nichts hinzu). Kein `NSContactsUsageDescription`, kein `CNContactStore`, keine Änderung an `project.yml`.
- **Ampel nie nur Farbe:** Form, Zeichen und Text gehören immer dazu. Farben nur `.greenText`, `.orangeText`, `.redText`, `.secondaryText` (`Common/TextTones.swift`, Werte in `app/Design/Colors.xcassets`).
- **Kein schlechtes Gewissen:** keine Zähler von Versäumnissen, keine Serien, keine Mitteilung; „Jetzt melden“ zeigt höchstens drei Personen.
- **UI-Tests und CI:** Jede neue UI-Testklasse bekommt eine Zeile in `app/TagwerkUITests/ui-test-durations.txt` (Schätzwert, im letzten Task des Strangs nachmessen). Jeder Audit ist eine eigene Testmethode mit frischem Start und festem Takt (`AuditAllowlist.fixedClockArguments`). UI-Tests prüfen Kennungen und Textanfänge, nie ein Datum. Die Ratskarte bleibt in UI-Tests aus (kein `-TagwerkUITestAdvice`).
- **Tests nur über `scripts/ci-remote-test.py`** (`AGENTS.md`): kein lokales `xcodebuild`, kein Aufruf von `app/test-all.sh`, kein eigener Simulator, keine fremden Prozesse beenden. Getestet wird der gepushte Commit.
- Code-Bezeichner, Kommentare, Log- und Testmeldungen englisch. Commits im Stil `feat: …`/`fix: …`/`test: …`, ohne Hinweis auf KI, ohne Co-Authored-By. Branches ohne Präfix `claude/`.
- Auffällige Fehler werden behoben, auch wenn sie schon vorher bestanden; ein Wackeltest wird mit `--repeat` gemessen und an der Ursache behoben.

## Review Focus

Eingaben, die der Entwurf nicht nennt und die am ehesten stören; jede hat ihren Test im genannten Task.

1. **Eintrag in der Zukunft oder doppelt am selben Tag** (Datum im Blatt, zweimal „Heute gesehen“): Das Blatt lässt kein Datum nach heute zu; ein zweiter gleicher Eintrag (Person, Tag, Art) wird nicht angelegt. Tests in S1 Task 3 und S2 Task 3.
2. **Kontakt ohne Vor- und Nachnamen** (Firma, „Hausverwaltung“) und **dieselbe Person zweimal ausgewählt**: Name aus dem Firmenfeld, sonst übersprungen mit Hinweis; gleiche `contactIdentifier` ersetzt statt verdoppelt. Tests in S2 Task 4.
3. **Zwei Freunde mit demselben Vornamen** (Kalendervorschlag, Aufgabentitel): kein Vorschlag über den Vornamen allein; der Aufgabentitel bleibt der Vorname. Test in S5 Task 1.
4. **Gelöschte oder verschobene übernommene Aufgabe**: Ein Verweis auf eine Aufgabe, die es nicht mehr offen gibt, sperrt den Tagesvorschlag nicht. Test in S3 Task 2.
5. **Wiederherstellen einer Sicherung von vor dieser Funktion**: Die Freunde des Geräts werden wie alle anderen Daten ersetzt (leer), die Datei lässt sich lesen. Test in S1 Task 4.

## Ausgangslage (Befund, mit Datei:Zeile)

Pfade unter `app/`. Alle im Entwurf genannten Dateien existieren; berichtigt sind nur die vier Punkte oben.

| Stelle | Ist |
|---|---|
| `Tagwerk/Tasks/TasksEntrySection.swift:54–61` | Der Abschnitt am Kopf von „Aufgaben“ hat vier Zeilen: `shoppingRow`, `notesRow`, `bibleStudyRow`, `projectProgressRow`. `entryLabel(symbol:title:subtitle:trailing:)` (`:153–169`) ist das Muster der Zeile. |
| `Tagwerk/Tasks/TasksDestination.swift:5–22` | Ziele des Stapels; `Tagwerk/Tasks/TaskListView.swift:114–129` ordnet sie den Seiten zu. |
| `Tagwerk/Persistence/ModelContainerFactory.swift:5–18` | Schema als Liste der Modelle, nicht versioniert. |
| `Tagwerk/Persistence/AppSettings.swift:283–285` | Muster für Schalter mit Standardwert (`adviceEnabled` …). |
| `Tagwerk/Backup/BackupDTOs.swift:11–18, 1517–1519, 1659, 1778, 1860–1949, 1973–2013, 2071–2179` | `BackupEntity`; optionale Felder in `AppSettingsBackup` (lesen, schreiben); `BackupEntities` mit Feld, `decodeIfPresent`, Sammeln, Löschen, Einfügen. |
| `Tagwerk/Backup/BackupCoverage.swift:7–16`, `TagwerkTests/BackupTests.swift:283–289` | Ausnahmen mit Grund; der Vollständigkeitstest vergleicht mit dem Schema. |
| `Tagwerk/Backup/BackupCoverageView.swift:41–48` | Liste „Was wird gesichert?“ (Texte). |
| `Tagwerk/Backup/BackupService.swift` | Braucht keine Änderung: Er reicht `BackupEntities` durch (`:196, 269`). Der Entwurf nennt die Datei vorsorglich. |
| `Tagwerk/Tasks/UndoCenter.swift:15–41`, `App/AppEnvironment.swift:587–598` | `UndoCenter.Notice` und `environment.undo.show(_:)`: die Rückgängig-Kapsel. In UI-Tests bleibt sie bis zur nächsten Aktion stehen. |
| `Tagwerk/Tasks/TaskListModel.swift:114, 389–394`, `App/AppEnvironment.swift:526` | `onCompletedItem`: der zentrale Haken nach jedem Abhaken (Liste, Planen, Suche, Watch, Widget). |
| `Tagwerk/Tasks/TaskListModel.swift:678` | `createReturning(_:in:)` legt eine Aufgabe an und gibt sie zurück. |
| `Tagwerk/Routines/MorningSheet.swift:46–67, 152–160` | Abschnitte des Tagesstarts; `adviceSection` ist das Muster eines Abschnitts, der nur heute und mit Schalter erscheint. |
| `Tagwerk/Routines/EveningSheet.swift:32–112` | Abschnitte des Tagesabschlusses; `day` ist der Routinetag. |
| `Tagwerk/Routines/RoutinesModel.swift:98, 101` | `today`, `eveningDay`. |
| `Tagwerk/App/RootView.swift:45, 194–232, 292–323` | Bedingung „ein Blatt ist offen“, die Blätter der Wurzel, Behandlung der Routen. |
| `Packages/TagwerkCore/Sources/TagwerkCore/AppRoute.swift:5–29` | Feste Routen; `AppRouteTests` zählt sie auf. `-TagwerkUITestRoute <pfad>` öffnet eine Route beim Start (`App/UITestMode.swift:30–32`). |
| `Packages/TagwerkCore/Sources/TagwerkCore/PlanDay.swift:4–36`, `NoteText.swift:41–54` | `PlanDay` (`adding(days:calendar:)`, `weekday(in:)`), `NoteDayKey.string(_:)`/`day(_:)`. Eine öffentliche Tagesdifferenz fehlt (`daysBetween` ist privat in `Recurrence.swift:189` und `AdviceRotation.swift:34`). |
| `Packages/TagwerkCore/Sources/TagwerkCore/Search/SearchResults.swift:9–11, 44–57` | `SearchSectionKind`, `NoteSearchItem` als Muster eines Treffers; `Search/SearchDocument.swift:12–59`. |
| `Tagwerk/Search/SearchModel.swift:7–27`, `App/AppEnvironment.swift:1080` | `SearchSources` als Closures mit Standardwert; hier werden sie gefüllt. |
| `Tagwerk/Settings/SettingsDestination.swift:5–40`, `SettingsSearchIndex.swift:37` | Jede Seite der Einstellungen hat einen Fall und Einträge im Suchindex. |
| `Tagwerk/Intents/TagwerkIntents.swift:37–52, 277–319`, `IntentServices.swift:68–76` | `CheckHabitIntent` mit `HabitEntity` als Muster; `TagwerkShortcuts` mit zehn Einträgen. |
| `Packages/RemindersKit/Sources/RemindersKit/EventSearchReader.swift:6–29`, `EventKitGateway.swift:708–730` | `EventSearching.events(in:calendarIDs:)` liest abseits des Hauptthreads; `calendarEvent(_:)` bildet `EKEvent` ab und liest `attendees` schon für „abgesagt“. |
| `Packages/TagwerkCore/Sources/TagwerkCore/CalendarEvent.swift:4–46` | Kein Feld für Teilnehmer. |
| `Tagwerk/Planning/DeadlineMarks.swift:94–104` | `DeadlineSuggestionDismissal`: Muster für „Nein, nicht wieder fragen“ je Termin. |
| `Tagwerk/App/UITestMode.swift:22–63`, `App/DemoData.swift:51–61, 290–330` | Startargumente und Demo-Daten (auch Demo-Termine im Kalender „Demo Termine“). |
| `TagwerkUITests/UITestCase.swift:40–41, 73, 127–160, 367–394`, `ReminderDefaultsUITests.swift:117–133`, `BibleReadingPlanUITests.swift:8–10` | Basisklasse, Muster einer AX5/dunkel-Klasse, `auditLaunchArguments`. |
| `TagwerkUITests/ui-test-durations.txt`, `nightly-only.txt`, `AuditAllowlist.swift:12` | Gewichte der Shards, Klassen nur für die Nacht, fester Takt der Audits. |

## Datenmodell

### Regeln in `TagwerkCore` (neu: `FriendLamp.swift`)

```swift
public enum FriendCircle: String, Sendable, Codable, CaseIterable { case close, friends, acquaintances }

public enum FriendContactKind: String, Sendable, Codable, CaseIterable {
    case met, called, wrote
    /// Weight in quarters of the rhythm: met 4, called 4, wrote 1 (KA3c; a call counts in full).
    public var weightQuarters: Int { get }
}

public struct FriendRhythm: Sendable, Hashable {
    public static let allowedDays = 1...365
    public var closeDays = 14, friendsDays = 28, acquaintancesDays = 84
    /// `custom` if set, else the value of the circle; clamped to `allowedDays`.
    public func days(circle: FriendCircle, custom: Int?) -> Int
}

public struct FriendContact: Sendable, Hashable { public var day: PlanDay; public var kind: FriendContactKind }
public struct FriendBirthday: Sendable, Hashable, Codable { public var month: Int; public var day: Int }

public struct FriendLampInput: Sendable, Hashable, Identifiable {
    public var id: UUID
    public var sortName: String            // "Weber Jonas", for ties
    public var rhythmDays: Int
    public var contacts: [FriendContact]
    public var snoozedUntil: PlanDay?
    public var isPaused: Bool
    public var birthday: FriendBirthday?
}

public enum FriendLampLevel: String, Sendable { case green, yellow, red, open, paused }

public struct FriendLampStatus: Sendable, Hashable {
    public var level: FriendLampLevel
    public var dueDay: PlanDay?            // F; nil without contacts
    public var daysLeft: Int?              // T = F − today; nil without contacts
    public var warningDays: Int            // V
    public var lastMet: PlanDay?           // the latest `met`, whatever decides the lamp
    public var deciding: FriendContact?    // the contact whose rest ends last (ties: the later day)
    public var isSnoozed: Bool             // the snooze day lies after today and after every rest
    public var birthdayInDays: Int?        // 0...7, else nil
}

public struct FriendLampEntry: Sendable, Hashable, Identifiable { public var input: FriendLampInput; public var status: FriendLampStatus }
public struct FriendLampSections: Sendable, Hashable { public var now, soon, fine, open, paused: [FriendLampEntry] }

public enum FriendLamp {
    public static let visibleNowLimit = 3
    public static let snoozeDays = 7
    public static let birthdayLeadDays = 7
    public static func restDays(kind: FriendContactKind, rhythmDays: Int) -> Int          // (quarters · R + 3) / 4
    public static func warningDays(rhythmDays: Int) -> Int                                // max(2, (R + 2) / 4)
    public static func status(_ input: FriendLampInput, today: PlanDay, calendar: Calendar) -> FriendLampStatus
    public static func sections(_ inputs: [FriendLampInput], today: PlanDay, calendar: Calendar) -> FriendLampSections
    /// The first red person of the order that is not in `excluding`; nil when nobody is red.
    public static func suggestion(_ inputs: [FriendLampInput], today: PlanDay, calendar: Calendar, excluding: Set<UUID>) -> FriendLampEntry?
}
```

Dazu in `PlanDay.swift`: `public func days(to other: PlanDay, calendar: Calendar) -> Int` (Kalendertage, negativ wenn `other` früher liegt).

**Regeln** (Entwurf Abschnitt 6; R wird vorher auf 1…365 begrenzt):

| Wert | Regel |
|---|---|
| Ruhe eines Eintrags | rₖ = dₖ + (Viertel · R + 3) ÷ 4 Tage (ganzzahlig) |
| Fälligkeitstag F | der späteste rₖ; mit „Später“ der spätere Tag aus F und `snoozedUntil`. Ohne Eintrag gibt es kein F, auch nicht mit „Später“. |
| Resttage T | F − heute |
| Vorwarnzeit V | größerer Wert aus 2 und (R + 2) ÷ 4 (ganzzahlig) |
| Stufe | `paused`, wenn pausiert (geht allem vor); `open` ohne Eintrag; sonst Grün bei T > V, Gelb bei 0 < T ≤ V, Rot bei T ≤ 0 |
| Reihenfolge | `now` (Rot): größter Rückstand im Verhältnis zum Rhythmus zuerst, verglichen als Bruch ohne Gleitkomma (−Tₐ · R_b gegen −T_b · Rₐ). `soon` (Gelb): kleinstes T. `fine` (Grün): frühestes F. `open`, `paused`: nach `sortName`. Gleichstand überall nach `sortName`. In jedem Abschnitt außer `paused` stehen Personen mit `birthdayInDays != nil` oben (untereinander nach dem näheren Geburtstag). |
| Vorschlag | erste Person von `now`, die nicht in `excluding` steht; sonst `nil` |

### Speicher in der App (neu: `Tagwerk/Friends/FriendRecords.swift`)

```swift
@Model final class FriendRecord {
    var id: UUID = UUID()
    var givenName: String = ""
    var familyName: String = ""
    /// `CNContact.identifier` at the time of the choice; only to replace instead of duplicating on a second choice.
    var contactIdentifier: String? = nil
    /// JPEG, longest edge 240 px (120 pt at 2x); nil shows the initials.
    var thumbnail: Data? = nil
    var birthdayMonth: Int? = nil
    var birthdayDay: Int? = nil
    /// `FriendCircle.rawValue`.
    var circleRaw: String = "friends"
    var customIntervalDays: Int? = nil
    /// "YYYY-MM-DD" (`NoteDayKey`), "Später".
    var snoozedUntilKey: String? = nil
    var isPaused: Bool = false
    var note: String = ""
    /// `TaskID.key` of the task created by "Als Aufgabe übernehmen" (assumption A6).
    var taskKey: String? = nil
    var createdAt: Date = Date.now
}

@Model final class FriendContactRecord {
    var id: UUID = UUID()
    var friendID: UUID = UUID()
    var dayKey: String = ""               // "YYYY-MM-DD"
    var kindRaw: String = "met"           // FriendContactKind
    var note: String = ""
    var sourceRaw: String = "manual"      // manual, evening, calendar, siri, task
    var eventKey: String? = nil           // CalendarEvent.id of a calendar suggestion
    var createdAt: Date = Date.now
}

@Model final class FriendSuggestionDismissal {
    var eventKey: String = ""
    var friendID: UUID = UUID()
    var start: Date = Date.distantPast    // start of the event, for pruning
}
```

`createdAt` in `FriendContactRecord` ist gegenüber dem Entwurf neu (Reihenfolge mehrerer Einträge desselben Tags im Verlauf). Eintrag aller drei Modelle in `ModelContainerFactory.schema` nach `BibleReadingPlanRecord.self`.

**`AppSettings`** (neu, nach `adviceSeenDayKey`): `friendCloseDays: Int = 14`, `friendFriendsDays: Int = 28`, `friendAcquaintancesDays: Int = 84`, `friendMorningSuggestionEnabled: Bool = true`, `friendEveningQuestionEnabled: Bool = true`, `friendCalendarSuggestionsEnabled: Bool = true`, `friendSuggestionDoneDayKey: String? = nil` (Tag, an dem der Tagesvorschlag erledigt ist). Dazu `var friendRhythm: FriendRhythm` (berechnet).

**Neu: `Tagwerk/Friends/FriendsStore.swift`** (`@MainActor`, auf `modelContainer.mainContext` wie `LocalTaskProvider`, `App/AppEnvironment.swift:1354`; eigene Uhr `now` für Tests):

| Funktion | Verhalten |
|---|---|
| `friends() -> [FriendRecord]`, `friend(_ id: UUID) -> FriendRecord?` | Alle Personen; nach `createdAt`. |
| `contacts(of friendID: UUID) -> [FriendContactRecord]` | Neueste zuerst (`dayKey`, dann `createdAt`). |
| `lampInputs(rhythm: FriendRhythm) -> [FriendLampInput]` | Bildet Personen und Einträge auf die Kernwerte ab; unlesbare `dayKey` werden übergangen. |
| `addFriend(givenName:familyName:circle:) -> FriendRecord?` | `nil` bei leerem Namen (nach Kürzen von Leerzeichen). |
| `importContacts(_ picked: [PickedContact], circle: FriendCircle) -> ImportReport` | Gleiche `contactIdentifier`: Name, Vorschaubild und Geburtstag ersetzen, Kreis und Verlauf bleiben. Ohne Namen: übersprungen. `ImportReport { added, updated, skipped: Int }`. |
| `logContact(friendID:day:kind:note:source:eventKey:) -> FriendContactRecord?` | `nil`, wenn `day` nach heute liegt oder es für Person, Tag und Art schon einen Eintrag gibt. Löscht `snoozedUntilKey` der Person. |
| `deleteContact(_ id: UUID)`, `updateContact(_:day:kind:note:)` | Verlauf pflegen. |
| `update(_ friend: FriendRecord, …)` | Name, Kreis, eigener Rhythmus, Notiz, Geburtstag; je eine kleine Funktion. |
| `snooze(_ id: UUID, until: PlanDay)`, `setPaused(_ id: UUID, _ paused: Bool)` | „Später“, „Pausieren“. |
| `setTaskKey(_ key: String?, for id: UUID)`, `friend(forTaskKey:)` | Verweis auf die übernommene Aufgabe. |
| `dismissSuggestion(eventKey:friendID:start:)`, `dismissedPairs()`, `pruneDismissals(before:)` | Abgelehnte Terminvorschläge (S5). |
| `deleteFriend(_ id: UUID)`, `deleteAll()` | Entfernt auch Verlauf und Ablehnungen der Person. |

Jede Änderung endet mit `save()` und erhöht `revision` (beobachtbar, wie `NoteStore`). `PickedContact` ist ein `struct` in `Friends/PickedContact.swift`: `identifier: String`, `givenName`, `familyName`, `thumbnail: Data?`, `birthday: FriendBirthday?` (ohne ContactsUI, damit Speicher und Tests das Framework nicht brauchen).

### Sicherung

- `FriendBackup: BackupEntity` (`modelName = "FriendRecord"`) und `FriendContactBackup: BackupEntity` (`"FriendContactRecord"`) nach `BibleReadingPlanBackup`; alle Felder, `thumbnail` als `Data?` (Base64, wie `NoteAttachmentBackup.data`).
- `BackupEntities`: `friends`, `friendContacts` als Feld, `decodeIfPresent(…) ?? []`, Sammeln ohne Bedingung, Löschen und Einfügen ohne `replacePrivate` (Muster `dayAssignments`). Schlüssel in `CodingKeys` ergänzen, falls von Hand geschrieben (nachlesen).
- `AppSettingsBackup`: die drei Zeiträume und drei Schalter als optionale Felder (Muster `adviceShowsInMorning`, `:1518, 1659, 1778`); `friendSuggestionDoneDayKey` wie `adviceSeenDayKey` behandeln (nachlesen, ob Tageszustände gesichert werden).
- `BackupCoverage.excluded["FriendSuggestionDismissal"]`: „Calendar suggestions the user declined; keyed by calendar event identifiers of this device, so they mean nothing on another one.“
- `BackupCoverageView.backedUp`: neue Zeile „Freunde mit Verlauf und Notizen“.
- Hinweis für den Besitzer: Eine unverschlüsselte Sicherung enthält damit Namen, Geburtstage, Notizen und Vorschaubilder (Risiko R8). Entschieden am 12.12.2026: Das bleibt so, auch unverschlüsselte Sicherungen enthalten die Freunde samt Bildern.

## Oberfläche

Bilder: Mockup-Abschnitt 0 (Zielbild) sowie KA1a, KA2a, KA3c, KA4b, KA5a, KA6b, KA8b, KA8c. Die Bildunterschrift zu KA3c nennt für das Telefonat noch die Hälfte; es gilt die Entscheidung (Gewicht 1).

**Dateien in `Tagwerk/Friends/`:** `FriendsModel.swift`, `FriendText.swift` (alle Texte, die rechnen: Untertitel, „noch 4 Tage“, „seit 7 Tagen dran“, „Wieder dran ab …“), `FriendLampBadge.swift`, `FriendAvatar.swift`, `FriendRow.swift`, `FriendsListPage.swift`, `FriendDetailPage.swift`, `FriendContactSheet.swift` mit `FriendContactDraft.swift`, `FriendImportSheet.swift`, `ContactPickerView.swift`, `FriendsSettingsView.swift`; ab S3 `FriendMorningSection.swift`, ab S4 `FriendEveningSection.swift`, ab S5 `FriendCalendarSuggestions.swift`.

**`FriendsModel`** (`@MainActor @Observable`, `environment.friends`): `sections` (aus `FriendLamp.sections`), `redCount`, `entrySubtitle`, `entryTrailing`, `hasFriends`, `markSeenToday(_:)`, `suggestion`, `contactPrompt`.

**Zeile in „Aufgaben“** (`friendsRow` nach `notesRow`, Kennung `tasks.friends`, Symbol `person.2`):

| Zustand | Untertitel | Rechts |
|---|---|---|
| keine Person | „Freunde hinzufügen“ | – |
| Rot vorhanden | „David melden“ / „David und Jonas melden“ / „David, Jonas und 2 weitere melden“ | Zahl aller roten Personen; VoiceOver: „4 Personen warten“ |
| nur Gelb | „Bald: Lea“ (erste gelbe Person, „und n weitere“) | – |
| sonst | „Alles gut“ | – |

**Seite „Freunde“** (`TasksDestination.friends`, Titel „Freunde“, „+“ als Menü: „Aus Kontakten auswählen …“, „Person ohne Kontakt anlegen“): Abschnitte „Jetzt melden“ (höchstens `visibleNowLimit`, darunter „n weitere zeigen“, Kennung `friends.showMore`), „Bald“, „Alles gut“, „Noch offen“, „Pausiert“; leere Abschnitte fehlen. Ohne Personen: leerer Zustand „Noch keine Freunde“ mit beiden Tasten. Zeile (`friends.row.<Vorname>`): Bild oder Initialen, Name, zweite Zeile, Marke. Zweite Zeile: „Zuletzt gesehen vor 6 Wochen“ (letztes `met`), ergänzt um „noch 4 Tage“ (Gelb) oder „seit 7 Tagen dran“ (Rot); entscheidet ein anderer Eintrag als ein Treffen die Ampel, steht „Telefoniert am Di.“ oder „Geschrieben am Di.“ davor; ohne Eintrag „Noch kein Datum“; mit „Später“ „Später bis Sa.“. Marke `FriendLampBadge`: Kreis mit Haken „Alles gut“, Quadrat mit Uhr „Bald melden“, Dreieck mit Ausrufezeichen „Melde dich“, gestrichelter Kreis „Noch offen“, Pause-Zeichen „Pausiert“. Bei großer Schrift (`dynamicTypeSize.isAccessibilitySize`) steht die Marke unter dem Namen. Wischen nach rechts: „Heute gesehen“; die Zeile „Noch offen“ trägt die Taste sichtbar. VoiceOver: ein Element je Zeile („Jonas Weber, Melde dich, seit 7 Tagen dran“) mit den Aktionen der Wischgesten.

**„Heute gesehen“:** legt `met` für heute an und zeigt die Kapsel (`UndoCenter.Notice`, Überschrift „Heute gesehen“, Titel der Name, Hinweis „Entfernt den Eintrag wieder“); „Rückgängig“ löscht genau diesen Eintrag. Gibt es den Eintrag schon, sagt die Kapsel „Schon eingetragen“ ohne Taste.

**Blatt „Kontakt mit Jonas“** (`FriendContactSheet`, Kennungen `friendContact.kind`, `friendContact.save`): Art (drei Segmente), „Wann“ (Heute, Gestern, Vorgestern, „Datum …“ mit `DatePicker` bis heute), Notiz, Fußzeile „Wieder dran ab Mi., 16. Dez.“ aus `FriendLamp` mit dem Entwurfseintrag; bei „Geschrieben“ dazu „Eine Nachricht hält ein Viertel des Rhythmus (4 von 14 Tagen).“ „Sichern“ und „Abbrechen“.

**Personenseite** (`TasksDestination.friend(UUID)`): Kopf mit Bild, Name, „Enge Freunde · alle 2 Wochen“, Ampel mit Text; Tasten „Heute gesehen“ und „Kontakt festhalten …“; „Verlauf“ (drei neueste, „Alle n Einträge“ klappt auf; Wischen löscht einen Eintrag); „Notiz“ (ein Feld); „Kreis“ (Menü), „Eigener Rhythmus“ (Schalter und Schrittzähler in Tagen); „Geburtstag“; „Aus Kontakten aktualisieren“; „Person löschen“ mit Rückfrage. Ab S3 dazu „Als Aufgabe“, „Später (1 Woche)“, „Pausieren“/„Fortsetzen“.

**Import:** „Aus Kontakten auswählen …“ zeigt `ContactPickerView` (`UIViewControllerRepresentable` um `CNContactPickerViewController`, Delegat `contactPicker(_:didSelect: [CNContact])` für die Mehrfachauswahl). Danach Blatt „3 Personen übernehmen“ (`FriendImportSheet`): je Person Bild oder Initialen, Name und, falls geliefert, „Geburtstag 4. März“; „Kreis für alle“ (Vorgabe „Freunde“); „Übernehmen“. Abbildung `CNContact` → `PickedContact` in `ContactPickerView.swift`: Name aus Vor- und Nachname, sonst Firmenname; Bild aus `thumbnailImageData`, sonst `imageData`, verkleinert; Geburtstag aus `birthday` (Monat, Tag; Jahr wird verworfen). Sonst wird nichts gelesen.

**Einstellungen** (`SettingsDestination.friends`, Titel „Freunde“, Zeile in `SettingsView` bei „Routinen“): Abschnitt „Kreise“ (drei Zeilen mit Zahl der Personen und Zeitraum; Auswahl 1, 2, 3, 4, 6, 8, 12, 26 Wochen), Schalter „Vorschlag im Tagesstart“, „In der Abendroutine fragen“, „Vorschläge aus dem Kalender“, Fußtext „Freunde, Verlauf und Notizen bleiben auf diesem iPhone und in deiner Sicherung. Die KI-Funktionen sehen sie nicht.“, „Alle Freunde löschen“ mit Rückfrage. Einträge in `SettingsSearchIndex`.

**Tagesstart (S3):** Abschnitt „Heute melden bei“ nach „Dankbar für“, nur wenn `day == model.today`, der Schalter an ist, `friendSuggestionDoneDayKey` nicht heute ist und `FriendLamp.suggestion` jemanden nennt (ausgeschlossen: Personen mit offener übernommener Aufgabe). Inhalt: Zeile der Person, „Als Aufgabe übernehmen“ (`friendMorning.adopt`), „Später“ (`friendMorning.later`), Fußtext „Legt „Bei David melden“ für heute in deine Aufgaben. Ist die KI-Planung an, wird die Aufgabe wie jede andere mitgeplant.“ und, falls zutreffend, „3 weitere warten in „Freunde“.“ „Später“ schiebt die Person eine Woche, die nächste rückt nach. „Als Aufgabe übernehmen“ legt die Aufgabe an (A7), merkt `taskKey` und setzt `friendSuggestionDoneDayKey`; der Abschnitt zeigt dann „Aufgabe „Bei David melden“ angelegt.“

**Rückfrage nach dem Abhaken (S3):** `onCompletedItem` ruft `friends.taskCompleted(_ id: TaskID)`. Gehört die Aufgabe zu einer Person, setzt das Modell `contactPrompt` (Person, Vorgabe „Telefoniert“, heute, Quelle `task`) und löscht `taskKey`. `RootView` zeigt dafür `FriendContactSheet` mit dem Titel „Kontakt mit David festhalten?“, sobald kein anderes Blatt offen ist (Bedingung wie `RootView.swift:45`). „Abbrechen“ trägt nichts ein. Wird das Abhaken zurückgenommen (`TaskListModel.undoComplete`), verschwindet eine noch offene Rückfrage; ein schon gesicherter Eintrag bleibt und lässt sich im Verlauf löschen.

**Geburtstag (S3):** In der Zeile steht statt der zweiten Zeile „Geburtstag am Di., 15. Dez. · vorgestern gesehen“ mit dem Symbol `gift`; die Person steht in ihrem Abschnitt oben. Auf der Personenseite lässt sich der Geburtstag von Hand setzen und löschen (Monat und Tag). Das ist zugleich die Rückfallebene, falls die Kontaktauswahl keinen Geburtstag liefert.

**Abendroutine (S4):** Abschnitt „Wen hast du heute gesehen?“ nach der Checkliste, nur mit Personen und Schalter. Bis zu acht Chips in der Reihenfolge der Dringlichkeit (ohne Pausierte), dazu „Andere …“ (öffnet die Seite „Freunde“ nach dem Schließen des Blatts). Tippen trägt `met` für den Routinetag ein (Quelle `evening`) und markiert den Chip; erneutes Tippen entfernt den Eintrag. Kontextmenü (lange drücken; VoiceOver als Aktionen): „Telefoniert“, „Geschrieben“. Fußtext „Tippen trägt ein Treffen von heute ein. Lange drücken: telefoniert oder geschrieben.“

**Suche (S4):** Abschnitt „Freunde“ in der globalen Suche; Treffer nur über den Namen; Tippen öffnet die Personenseite (`environment.openFriend(_:)`: Tab „Aufgaben“, Pfad `[.friends, .friend(id)]`).

**Aktion „Freund gesehen“ (S4):** `LogFriendContactIntent` (Hintergrund), Parameter `friend: FriendEntity` („Wer?“) und `kind` (Vorgabe „getroffen“); Antwort „Treffen mit Jonas für heute festgehalten.“ Nicht in `TagwerkShortcuts`. Die Seite „Siri & Kurzbefehle“ bekommt einen Fußsatz: „In der Kurzbefehle-App gibt es außerdem die Aktion „Freund gesehen“.“

**Kalendervorschläge (S5):** Karte „Aus deinem Kalender“ oben auf der Seite „Freunde“, höchstens drei: „Am Sa., 5. Dez. Tim getroffen?“, darunter „Termin „Bouldern mit Tim“, 15:00–17:00“, Tasten „Als Treffen übernehmen“ (`friendSuggestion.accept`) und „Nein“ (`friendSuggestion.decline`), Fußtext „Tagwerk sucht in Terminen der letzten 14 Tage nach den Namen deiner Freunde. Nur auf diesem iPhone.“ Nur mit Vollzugriff auf den Kalender und Schalter.

## Barrierefreiheit

- Die Marke ist für VoiceOver Teil der Zeile; ihr Text wird vorgelesen, das Zeichen ist dekorativ.
- Alle Wischaktionen gibt es als Bedienungshilfen-Aktion und auf der Personenseite als Taste.
- Trefferflächen mindestens 44 pt (Chips der Abendroutine, Tasten der Karten).
- Große Schrift: Marke unter dem Namen, zweite Zeile ohne Zeilengrenze, Tasten untereinander statt nebeneinander.
- Jeder neue Bildschirm läuft durch den Audit in Standardgröße (alle Prüfungen) und in AX5/dunkel (`.textClipped`, `.contrast`). Ein Eintrag in `AuditAllowlist.swift` nur für einen Befund, der nach einer Messung mit `--repeat 4 --collect-all` nachweislich nicht behebbar ist. Ränder an Leisten (Kontrast an der Kante der Tab-Leiste) vor einem Eintrag durch Rollen prüfen.

## Demo-Daten für UI-Tests

Neu in `App/UITestMode.swift`: `friendsArgument = "-TagwerkUITestFriends"`, `isFriendsRequested`. `App/DemoData.swift` bekommt `seedFriends(_:)`; alle Tage relativ zu `UITestMode.now()`:

| Person | Kreis | Einträge (Tage vor heute) | Erwartung |
|---|---|---|---|
| Jonas Weber | Enge Freunde (14) | getroffen 21, geschrieben 33, getroffen 42 | Rot, T = −7, erster in „Jetzt melden“ (7 ÷ 14) |
| David Aksoy | Freunde (28) | getroffen 41 | Rot, T = −13 (13 ÷ 28) |
| Ben Schulte | Bekannte (84) | getroffen 100 | Rot, T = −16 (16 ÷ 84) |
| Nina Roth | Enge Freunde (14) | getroffen 16 | Rot, T = −2; steht hinter „1 weitere zeigen“ |
| Opa Karl (ohne Kontakt, eigener Rhythmus 7) | Enge Freunde | telefoniert 5 | Gelb, T = 2 (Telefonat zählt voll) |
| Lea Hoffmann (`contactIdentifier` „demo-lea“) | Freunde (28) | getroffen 24 | Gelb, T = 4 |
| Paul Lehmann, Geburtstag in 3 Tagen | Freunde (28) | getroffen 2 | Grün, oben in „Alles gut“ |
| Tim Krüger | Freunde (28) | getroffen 10 | Grün |
| Sophie Brandt | Bekannte | – | „Noch offen“ |
| Mara Vogel, pausiert | Freunde | getroffen 60 | „Pausiert“ |

Feste Auswahl für „Aus Kontakten auswählen …“ im UI-Test (A10): Mia Sommer (mit Vorschaubild und Geburtstag), Noah Berg (ohne beides), Lea Hoffmann („demo-lea“, neuer Nachname „Hoffmann-Berg“: ersetzt statt verdoppelt). Ab S5 zusätzlich ein Demo-Termin „Bouldern mit Tim“ vor 7 Tagen, 15:00–17:00, im Kalender „Demo Termine“, nur mit `-TagwerkUITestFriends`.

Gemeinsame Basis der UI-Tests (`TagwerkUITests/FriendsUITests.swift`): `class FriendsUITestCase: UITestCase` mit `extraLaunchArguments = ["-TagwerkUITestFriends"] + auditLaunchArguments` (fester Takt nur für Methoden mit „Audit“ im Namen, Muster `BibleReadingPlanUITests.swift:10`), `openFriends()` (über `-TagwerkUITestRoute friends` oder Tab „Aufgaben“ › `tasks.friends`), `row(_ name:)`.

## Tests und CI

Getestet wird der gepushte Commit. `--where auto` ist Standard; `--repeat` nur zum Messen.

| Kürzel | Befehl | Wann |
|---|---|---|
| `FAST` | `scripts/ci-remote-test.py BackupUITests --fast yes` | S1 nach jedem Task: Paket- und App-Unit-Tests, Katalogprüfung, dazu `BackupUITests` (125 s) als kurze UI-Auswahl. |
| `S2-NEU` | `scripts/ci-remote-test.py FriendsUITests FriendsManageUITests --fast yes` | S2 nach Task 2 bis 6. |
| `S2-BESTAND` | `scripts/ci-remote-test.py TaskFlowUITests BibleStudyTasksUITests ProjectProgressUITests SettingsNavigationUITests AccessibilityAuditUITests AccessibilityAuditLargeTextUITests UndoCapsuleUITests` | S2 nach Task 2 (neue Zeile am Kopf von „Aufgaben“) und am Ende. |
| `S3-NEU` | `scripts/ci-remote-test.py FriendsMorningUITests FriendsManageUITests --fast yes` | S3 nach jedem Task mit Oberfläche. |
| `S3-BESTAND` | `scripts/ci-remote-test.py RoutineUITests TaskFlowUITests UndoCapsuleUITests FriendsUITests` | S3 am Ende. |
| `S4-NEU` | `scripts/ci-remote-test.py FriendsEveningUITests --fast yes` | S4 nach jedem Task. |
| `S4-BESTAND` | `scripts/ci-remote-test.py RoutineUITests SearchUITests AccessibilityAuditEveningUITests SettingsNavigationUITests FriendsUITests` | S4 am Ende. |
| `S5-NEU` | `scripts/ci-remote-test.py FriendsCalendarUITests --fast yes` | S5 nach jedem Task. |
| `S5-BESTAND` | `scripts/ci-remote-test.py FriendsUITests SearchUITests PlanUITests` | S5 am Ende (neues Feld in `CalendarEvent`, neuer Demo-Termin). |
| `AX5` | `scripts/ci-remote-test.py <Klasse>LargeTextUITests` | Je Strang im letzten Task; die Klassen stehen in `nightly-only.txt`. |
| `MESSEN` | `scripts/ci-remote-test.py <Klasse> --repeat 4 --collect-all` | Vor jedem Eintrag in `AuditAllowlist.swift` und bei einem Wackeltest. |

Exit-Codes: 0 grün, 1 rot, 3 abgelehnt (Branch nicht gepusht), 4 Wartezeit abgelaufen (`--attach RUN_ID`). Pull Requests testet die CI vollständig; ein eigener voller Lauf davor ist nicht nötig.

## Stränge

Jeder Strang ist ein eigener Branch von `main` und ein eigener Pull Request gegen `main`. Voraussetzung: Der Dokumenten-Branch `feat/contact-visit-reminders` (Entwurf, Mockups, dieser Plan) ist vorher gemergt.

| Strang | Branch | Hängt ab von | Parallel erlaubt mit |
|---|---|---|---|
| S1 Kern | `feat/friends-core` | – | niemandem (allein) |
| S2 Liste und Erfassen | `feat/friends-list` | S1 gemergt | niemandem (allein) |
| S3 Tagesstart und Aufgabe | `feat/friends-morning-task` | S2 gemergt | S4, oder S5 sobald S4 gemergt ist |
| S4 Abendroutine, Suche, Aktion | `feat/friends-evening-search` | S2 gemergt | S3 |
| S5 Kalendervorschläge | `feat/friends-calendar-suggestions` | S4 gemergt | S3 |

Nie mehr als zwei Umsetzungsagenten zugleich. S1 legt alle Modelle, Einstellungsfelder und die Sicherung an, S2 alle Demo-Daten und die Einstellungsseite; S3 bis S5 ändern deshalb weder Schema noch Sicherung. Gemeinsam berührte Dateien von S3 und S4: `Localizable.xcstrings`, `scripts/translations/en.json` (Merge-Treiber), `FriendsModel.swift`, `ui-test-durations.txt`, `nightly-only.txt`. Wer als Zweiter merged, holt `main` vorher in seinen Branch.

Vor dem Pull Request jedes Strangs: `TODO.md` gegen die Änderungen prüfen, `t3gh ctx` und bei verknüpftem Projekt `t3gh sync --json`; nur mit aktuellem `TODO.md` synchronisieren.

---

### S1 Kern (`feat/friends-core`)

**Dateien.** Neu: `Packages/TagwerkCore/Sources/TagwerkCore/FriendLamp.swift`, `Packages/TagwerkCore/Tests/TagwerkCoreTests/FriendLampTests.swift`, `Tagwerk/Friends/FriendRecords.swift`, `Tagwerk/Friends/FriendsStore.swift`, `Tagwerk/Friends/PickedContact.swift`, `TagwerkTests/FriendsStoreTests.swift`. Geändert: `Packages/TagwerkCore/Sources/TagwerkCore/PlanDay.swift` (und `PlanDayTests`), `Tagwerk/Persistence/ModelContainerFactory.swift`, `Tagwerk/Persistence/AppSettings.swift`, `Tagwerk/Backup/BackupDTOs.swift`, `Tagwerk/Backup/BackupCoverage.swift`, `Tagwerk/Backup/BackupCoverageView.swift`, `TagwerkTests/BackupTests.swift`, `TagwerkTests/ReloadAfterRestoreTests.swift`, Kataloge.

#### Task 1.1: Fälligkeit und Stufe (`FriendLamp.status`)

- [ ] Tests in `FriendLampTests` schreiben (Kalender gregorianisch, UTC; `day(2026, 12, 12)` als Helfer), laufen lassen, rot sehen.
- [ ] `PlanDay.days(to:calendar:)`, die Typen und `restDays`, `warningDays`, `status` nach „Datenmodell“ umsetzen.
- [ ] `FAST`, Commit `feat: add the friend lamp rules to TagwerkCore`.

| Test | Eingabe | Erwartung |
|---|---|---|
| `weights_callCountsInFull` | – | `met.weightQuarters == 4`, `called == 4`, `wrote == 1` |
| `restDays_roundsUp` | R = 14 | `met` 14, `called` 14, `wrote` 4; R = 28: `wrote` 7; R = 1: `wrote` 1 |
| `warningDays_isAtLeastTwo` | R = 14, 28, 84, 7, 2, 1 | 4, 7, 21, 2, 2, 2 |
| `example_meetingThreeWeeksAgo_isRed` | R = 14, `met` 21. Nov., heute 12. Dez. | F = 5. Dez., T = −7, `red` |
| `example_messageToday_turnsYellow` | dazu `wrote` 12. Dez. | F = 16. Dez., T = 4, V = 4, `yellow` |
| `example_meetingToday_turnsGreen` | dazu `met` 12. Dez. | F = 26. Dez., T = 14, `green` |
| `example_callToday_turnsGreenLikeAMeeting` | statt Treffen `called` 12. Dez. | F = 26. Dez., `green` |
| `weakerContact_neverShortensTheRest` | R = 28, `met` 1. Dez., `wrote` 2. Dez. | F = 29. Dez. (vom Treffen) |
| `boundaries_fourWeeks` | R = 28, `met` Tag 0 | Tag 20 `green` (T = 8), Tag 21 `yellow` (T = 7), Tag 27 `yellow` (T = 1), Tag 28 `red` (T = 0) |
| `noContact_isOpen_evenWhenSnoozed` | keine Einträge, `snoozedUntil` gesetzt | `open`, `dueDay == nil` |
| `paused_winsOverEverything` | rot und pausiert | `paused` |
| `snooze_movesTheDueDay` | rot, `snoozedUntil` = heute + 7, R = 14 | F = heute + 7, `green`, `isSnoozed` |
| `snooze_earlierThanRest_isIgnored` | grün, `snoozedUntil` vor F | F unverändert, `isSnoozed == false` |
| `lastMet_ignoresCallsAndMessages` | `met` 1. Dez., `called` 10. Dez. | `lastMet` 1. Dez., `deciding.kind == .called` |
| `rhythm_isClamped` | R = 0 und R = 1000 | gerechnet mit 1 und 365 |
| `rhythm_customOverridesCircle` | `FriendRhythm().days(circle: .close, custom: 7)` | 7; ohne `custom` 14, 28, 84 |
| `yearEnd_countsCalendarDays` | R = 14, `met` 25. Dez. 2026, heute 5. Jan. 2027 | F = 8. Jan. 2027, T = 3, `yellow` |

#### Task 1.2: Reihenfolge, Abschnitte, Vorschlag, Geburtstag

- [ ] Tests, dann `sections`, `suggestion` und `birthdayInDays` (in `status`).
- [ ] `FAST`, Commit `feat: order friends by urgency and pick the daily suggestion`.

| Test | Erwartung |
|---|---|
| `sections_splitByLevel` | je eine Person pro Stufe landet in `now`, `soon`, `fine`, `open`, `paused` |
| `now_ordersByOverdueShareOfRhythm` | T = −7 bei R = 14 steht vor T = −13 bei R = 28 und vor T = −16 bei R = 84 |
| `soon_ordersBySmallestRest`, `fine_ordersByEarliestDueDay` | wie benannt |
| `ties_fallBackToSortName` | gleiche Werte: „Aksoy David“ vor „Weber Jonas“ |
| `birthdayWithinSevenDays_leadsItsSection` | grüne Person mit Geburtstag in 3 Tagen steht vor einer grünen mit früherem F |
| `birthday_todayAndInSevenDaysCount_eightDoesNot` | 0 und 7 gesetzt, 8 `nil` |
| `birthday_acrossNewYear` | heute 29. Dez., Geburtstag 2. Jan. → 4 |
| `birthday_leapDay_inCommonYear_isFebruary28` | heute 25. Feb. 2027, Geburtstag 29. Feb. → 3 |
| `suggestion_isFirstRed` | erste Person von `now` |
| `suggestion_skipsExcluded` | mit `excluding` die zweite; alle ausgeschlossen → `nil` |
| `suggestion_noneWithoutRed` | nur Gelb und Grün → `nil` |
| `suggestion_afterSnooze_nextMovesUp` | erste Person mit `snoozedUntil` = heute + 7 → die zweite |

#### Task 1.3: Modelle, Schema, Einstellungen, Speicher

- [ ] Tests in `FriendsStoreTests` (Container im Speicher, eigene Uhr; Aufbau wie `BibleReadingPlanStoreTests`), rot sehen.
- [ ] `FriendRecords.swift`, Schema-Eintrag, Felder in `AppSettings`, `PickedContact`, `FriendsStore` nach „Speicher in der App“.
- [ ] `FAST`, Commit `feat: persist friends and their contact history`.

Tests: `addFriend_trimsAndRejectsEmptyNames`; `logContact_storesDayKindAndSource`; `logContact_inTheFuture_isRefused`; `logContact_sameDayAndKindTwice_isRefused` (anderer Tag oder andere Art geht); `logContact_clearsSnooze`; `contacts_newestFirst`; `lampInputs_mapCircleCustomRhythmAndContacts` (eigener Wert 7 schlägt den Kreis; geänderte Kreiswerte aus `AppSettings` wirken); `lampInputs_skipUnreadableDayKeys`; `importContacts_addsUpdatesAndSkips` (neue Person; gleiche `contactIdentifier` ersetzt Name, Bild, Geburtstag und behält Kreis und Verlauf; Kontakt ohne Namen zählt als `skipped`); `snooze_andPause_roundTrip`; `taskKey_roundTripsAndFindsTheFriend`; `deleteFriend_removesHistoryAndDismissals`; `deleteAll_leavesNothing`; `dismissals_storeAndPrune`; `schema_containsTheThreeModels`; `settings_defaultsAre14_28_84_andSwitchesOn`.

#### Task 1.4: Sicherung

- [ ] Tests in `BackupTests` (neben den Fällen der Lesepläne) und `ReloadAfterRestoreTests`, rot sehen.
- [ ] `FriendBackup`, `FriendContactBackup`, Felder in `BackupEntities` und `AppSettingsBackup`, Ausnahme in `BackupCoverage`, Zeile in `BackupCoverageView` nach „Sicherung“.
- [ ] `FAST`, Commit `feat: include friends in the backup`.

Tests: `friends_roundTrip` (alle Felder, auch `thumbnail`, `taskKey`, `snoozedUntilKey`); `friendContacts_roundTrip`; `friends_areInTheDefaultBackup` (auch ohne private Inhalte); `friendSettings_roundTrip`; `restore_fileFromBeforeFriends_readsAndClearsFriends` (Schlüssel `friends` und `friendContacts` aus dem JSON entfernt; Datei lesbar, danach keine Person); `restore_reloadsFriends`; der vorhandene Vollständigkeitstest (`BackupTests.swift:283`) bleibt grün.

**Abnahme S1:** `FAST` grün; die App zeigt nichts Neues; die Beispiele aus Abschnitt 6 des Entwurfs stehen als Tests da, einschließlich Telefonat = 1; eine Sicherung von vor S1 lässt sich wiederherstellen.

---

### S2 Liste und Erfassen (`feat/friends-list`)

**Dateien.** Neu: in `Tagwerk/Friends/` `FriendsModel.swift`, `FriendText.swift`, `FriendLampBadge.swift`, `FriendAvatar.swift`, `FriendRow.swift`, `FriendsListPage.swift`, `FriendDetailPage.swift`, `FriendContactDraft.swift`, `FriendContactSheet.swift`, `FriendImportSheet.swift`, `ContactPickerView.swift`, `FriendsSettingsView.swift`; `TagwerkTests/FriendTextTests.swift`, `FriendsModelTests.swift`, `FriendContactDraftTests.swift`, `PickedContactTests.swift`; `TagwerkUITests/FriendsUITests.swift` (Basisklasse, `FriendsUITests`, `FriendsLargeTextUITests`), `TagwerkUITests/FriendsManageUITests.swift`. Geändert: `Tagwerk/Tasks/TasksEntrySection.swift`, `Tasks/TasksDestination.swift`, `Tasks/TaskListView.swift`, `App/AppEnvironment.swift`, `App/RootView.swift` (Route), `App/UITestMode.swift`, `App/DemoData.swift`, `Common/AccessibilityID.swift`, `Settings/SettingsDestination.swift`, `Settings/SettingsSearchIndex.swift`, `Settings/SettingsView.swift`, `Packages/TagwerkCore/Sources/TagwerkCore/AppRoute.swift` (und `AppRouteTests`), Kataloge, `en.json`, `ui-test-durations.txt`, `nightly-only.txt`.

#### Task 2.1 (vorgelagerte Prüfung): Kontaktauswahl und Blatt „Personen übernehmen“

Zuerst gebaut, damit der Besitzer am Gerät sieht, welche Felder die Auswahl ohne Berechtigung liefert, bevor der Rest darauf aufbaut.

- [ ] Tests `PickedContactTests`: `mapping_takesNameThumbnailAndBirthdayWithoutYear`, `mapping_fallsBackToOrganizationName`, `mapping_withoutAnyName_isNil`, `thumbnail_isScaledTo240Pixels`.
- [ ] `ContactPickerView`, Abbildung `CNContact` → `PickedContact`, `FriendImportSheet`; vorläufiger Einstieg: Route `friends` mit einer Seite, die nur „+“ und die übernommenen Personen als schlichte Liste zeigt (wird in Task 2.2 ersetzt). Feste Auswahl im UI-Testmodus (A10).
- [ ] `FAST`, Commit `feat: import friends through the system contact picker`, pushen.
- [ ] **Halt für den Besitzer (G1):** Die Hauptsitzung installiert den Stand auf dem iPhone; der Besitzer wählt drei Kontakte (einen mit Foto und Geburtstag, einen ohne Foto, einen Firmenkontakt). Ergebnis im Pull Request festhalten.

**Rückfallebene** (ohne weitere Entscheidung, je nach Ergebnis):

| Befund am Gerät | Folge |
|---|---|
| Foto und Geburtstag kommen an | weiter wie geplant |
| Foto fehlt (immer oder teilweise) | Initialen bleiben die Anzeige; „Aus Kontakten aktualisieren“ bleibt; kein weiterer Zugriff. Im Blatt entfällt der Platz für das Bild nicht, er zeigt Initialen. |
| Geburtstag fehlt | Geburtstag nur von Hand auf der Personenseite (S3 Task 3.3 ist dafür ohnehin geplant); der Text des Blatts nennt den Geburtstag nicht. |
| Kennung (`identifier`) fehlt oder wechselt | Abgleich zusätzlich über gleichen Vor- und Nachnamen; „Aus Kontakten aktualisieren“ fragt bei Namensgleichheit nach. |
| Auswahl liefert gar nichts oder verlangt eine Berechtigung | Strang anhalten, Besitzer fragen (KA2a wäre dann nicht haltbar; KA2b ist seine Entscheidung). |

Die Umsetzung der übrigen Tasks wartet nicht auf G1, außer im letzten Fall: Initialen und Geburtstag von Hand sind immer vorgesehen.

#### Task 2.2: Zeile in „Aufgaben“, Seite „Freunde“, Marke, Demo-Daten

- [ ] Tests `FriendTextTests` (Untertitel der Zeile in allen vier Zuständen, „noch 1 Tag“/„noch 4 Tage“, „seit 1 Tag dran“/„seit 7 Tagen dran“, „Zuletzt gesehen vor 6 Wochen“, „Telefoniert am …“ wenn ein Telefonat entscheidet, „Noch kein Datum“) und `FriendsModelTests` (`redCount`, höchstens drei sichtbar, „n weitere zeigen“).
- [ ] `FriendsModel` in `AppEnvironment`, `friendsRow`, `TasksDestination.friends`/`.friend(UUID)`, `FriendsListPage`, `FriendRow`, `FriendLampBadge`, `FriendAvatar`, `AppRoute.friends = "friends"` mit Behandlung in `RootView`, `-TagwerkUITestFriends` und `seedFriends`.
- [ ] UI-Tests `FriendsUITests`: `testEntryRowNamesTheMostUrgentAndCounts` (Untertitel beginnt mit „Jonas, David“, Zahl 4), `testListShowsSectionsAndCapsNowAtThree` (Jonas, David, Ben sichtbar, Nina erst nach `friends.showMore`), `testLampHasTextNotOnlyColour` (Marken „Melde dich“, „Bald melden“, „Alles gut“, „Noch offen“, „Pausiert“ als Text vorhanden), `testCallCountsInFull` (Opa Karl steht in „Bald“), `testEmptyStateWithoutFriends` (ohne Startargument: „Noch keine Freunde“), `testFriendsListAudit`.
- [ ] `S2-NEU`, `S2-BESTAND`; Commit `feat: show friends with their lamp at the top of the task list`.

#### Task 2.3: „Heute gesehen“ mit Rückgängig, Blatt „Kontakt festhalten“

- [ ] Tests `FriendContactDraftTests`: `consequence_namesTheNewDueDay` (R = 14, „Geschrieben“ heute → heute + 4), `consequence_keepsALaterRest`, `date_cannotBeInTheFuture`, `messageHint_namesQuarterOfRhythm` („4 von 14 Tagen“).
- [ ] `markSeenToday` mit Kapsel, Wischaktion und Taste, `FriendContactSheet`.
- [ ] UI-Tests: `testSeenTodayMovesFriendToFineAndUndoBringsItBack` (Jonas wechselt nach „Alles gut“, „Rückgängig“ holt ihn zurück), `testSeenTodayTwiceSaysAlreadyLogged`, `testContactSheetMessageTurnsRedIntoSoon` (David, „Geschrieben“, Fußzeile beginnt mit „Wieder dran ab“, danach in „Bald“), `testContactSheetAudit`.
- [ ] `S2-NEU`; Commit `feat: log contacts with one tap and undo`.

#### Task 2.4: Personenseite, „ohne Kontakt“, Import fertig, Löschen

- [ ] Personenseite nach „Oberfläche“ (ohne die drei Tasten aus S3); „Person ohne Kontakt anlegen“ (Blatt mit Name und Kreis); „Aus Kontakten aktualisieren“; „Person löschen“; Import-Blatt an die Seite „Freunde“ anschließen, vorläufige Seite aus Task 2.1 entfernen.
- [ ] UI-Tests `FriendsManageUITests`: `testAddPersonWithoutContact` (erscheint in „Noch offen“), `testImportAddsTwoAndUpdatesOne` (Mia und Noah neu, Lea heißt danach „Hoffmann-Berg“ und behält ihren Verlauf; Hinweis „2 übernommen, 1 aktualisiert“), `testDetailShowsHistoryAndDeletesAnEntry` (Jonas: drei Einträge, nach dem Löschen des jüngsten Treffens ändert sich die zweite Zeile), `testCustomRhythmChangesTheLamp` (Lea: eigener Rhythmus 14 Tage → „Melde dich“), `testDeleteFriendAsksAndRemoves`, `testDetailAudit`, `testImportSheetAudit`.
- [ ] `S2-NEU`; Commit `feat: add the friend page, manual entries and deletion`.

#### Task 2.5: Einstellungen

- [ ] `SettingsDestination.friends`, `FriendsSettingsView`, Suchindex, Zeile in `SettingsView`; „Alle Freunde löschen“.
- [ ] UI-Tests in `FriendsManageUITests`: `testCircleRhythmChangesTheLamp` (Kreis „Freunde“ auf 6 Wochen: David, vor 41 Tagen getroffen, wechselt von „Melde dich“ zu „Bald melden“), `testDeleteAllFriends`, `testFriendsSettingsAudit`; `SettingsNavigationUITests` deckt den neuen Fall über `CaseIterable` ab (prüfen, ggf. ergänzen).
- [ ] `S2-NEU`; Commit `feat: add the friends settings page`.

#### Task 2.6: Große Schrift, Messung, Abschluss

- [ ] `FriendsLargeTextUITests` (AX5, dunkel, fester Takt; Muster `ReminderDefaultsLargeTextUITests`): je eine Methode für Liste, Personenseite, Blatt „Kontakt“, Import-Blatt, Einstellungen (`…AuditLargestTextAndDark`, Bildschirmnamen mit „AX5/dark “ davor). Eintrag in `nightly-only.txt` mit Kommentarzeile.
- [ ] `AX5`, bei Befunden `MESSEN`; Befunde beheben. Gewichte in `ui-test-durations.txt` aus dem Lauf nachtragen.
- [ ] `S2-BESTAND`; Pull Request mit Verweis auf Mockups, diesen Plan, das Ergebnis von G1 und die Geräteliste G1–G9.

**Abnahme S2:** `S2-NEU`, `S2-BESTAND`, `AX5` grün; Zeile, Liste, Erfassen, Personenseite, Import und Einstellungen sind benutzbar; keine Farbe ohne Text; kein neuer Eintrag in der Info.plist (`grep -n Contacts app/project.yml` bleibt leer); G1 ist beantwortet.

---

### S3 Tagesstart und Aufgabe (`feat/friends-morning-task`)

**Dateien.** Neu: `Tagwerk/Friends/FriendMorningSection.swift`, `TagwerkTests/FriendSuggestionTests.swift`, `TagwerkUITests/FriendsMorningUITests.swift` (mit `FriendsMorningLargeTextUITests`). Geändert: `Tagwerk/Routines/MorningSheet.swift`, `Friends/FriendsModel.swift`, `Friends/FriendRow.swift`, `Friends/FriendsListPage.swift`, `Friends/FriendDetailPage.swift`, `Friends/FriendText.swift`, `App/AppEnvironment.swift` (Haken bei `:526`, `adoptFriendTask`), `App/RootView.swift` (Blatt der Rückfrage), `TagwerkUITests/FriendsManageUITests.swift`, Kataloge, `en.json`, `ui-test-durations.txt`, `nightly-only.txt`. Nicht geändert: `Persistence/LocalTask.swift` (A6).

#### Task 3.1: „Später“ und „Pausieren“

- [ ] Wischen nach links in der Liste („Später“, „Pausieren“), Tasten auf der Personenseite („Später (1 Woche)“, „Pausieren“/„Fortsetzen“), Text „Später bis …“.
- [ ] Tests `FriendTextTests`: `snoozed_saysUntilWhen`. UI-Tests in `FriendsManageUITests`: `testLaterMovesFriendOutOfNow` (Jonas verlässt „Jetzt melden“, Nina rückt nach), `testPauseAndResume` (Jonas in „Pausiert“, „Fortsetzen“ holt ihn zurück), `testSeenTodayEndsLater`.
- [ ] `S3-NEU`; Commit `feat: snooze and pause friends`.

#### Task 3.2: Vorschlag im Tagesstart und „Als Aufgabe übernehmen“

- [ ] Tests `FriendSuggestionTests` (Modell mit `FakeTaskProvider`): `suggestion_isFirstRedFriend`; `suggestion_hiddenWhenSwitchOff`; `suggestion_hiddenAfterAdoptingToday`; `suggestion_skipsFriendsWithOpenTask`; `staleTaskKey_isClearedAndDoesNotBlock` (Aufgabe gelöscht → Person wieder vorschlagbar, Review Focus 4); `adopt_createsLocalTaskDueTodayWithFirstName` („Bei Jonas melden“); `adopt_twice_createsOneTask`; `later_snoozesAndNextMovesUp`.
- [ ] `FriendMorningSection` in `MorningSheet` nach „Dankbar für“; `adoptFriendTask` in `AppEnvironment`.
- [ ] UI-Tests `FriendsMorningUITests`: `testMorningSuggestsOneFriend` (Abschnitt „Heute melden bei“ mit Jonas), `testAdoptCreatesTaskForToday` (danach in „Aufgaben“ eine Aufgabe, deren Titel mit „Jonas“ beginnt), `testLaterShowsNextFriend` (David), `testNoSectionWithSwitchOff`, `testMorningSectionAudit`.
- [ ] `S3-NEU`; Commit `feat: suggest one friend a day in the morning start`.

#### Task 3.3: Rückfrage nach dem Abhaken, Geburtstag

- [ ] Tests: `taskCompleted_setsPromptForLinkedFriend`; `taskCompleted_otherTask_setsNothing`; `prompt_save_logsCallFromTask` (Quelle `task`); `prompt_cancel_logsNothing`; `undoComplete_withdrawsOpenPrompt`; `FriendTextTests.birthdayLine_namesTheDay`.
- [ ] Haken in `onCompletedItem`, Blatt in `RootView`; Geburtstagszeile in `FriendRow`; Geburtstag setzen und löschen auf der Personenseite.
- [ ] UI-Tests: `testCompletingAdoptedTaskAsksForContact` (Aufgabe abhaken → Blatt „Kontakt mit Jonas festhalten?“, „Sichern“ → Jonas in „Alles gut“), `testDecliningThePromptLogsNothing`; in `FriendsManageUITests`: `testBirthdayMarkLeadsTheSection` (Paul oben in „Alles gut“, Zeile beginnt mit „Geburtstag“), `testSetBirthdayByHand`.
- [ ] `S3-NEU`; Commit `feat: ask for a contact entry after ticking off the task`.

#### Task 3.4: Große Schrift, Abschluss

- [ ] `FriendsMorningLargeTextUITests` (Tagesstart mit Abschnitt, Blatt der Rückfrage); `nightly-only.txt`, `ui-test-durations.txt`; `AX5`, `S3-BESTAND`; Pull Request mit G10–G14.

**Abnahme S3:** `S3-NEU`, `S3-BESTAND`, `AX5` grün; höchstens ein Vorschlag sichtbar, keiner nach dem Übernehmen; die Aufgabe ist eine normale lokale Aufgabe; ohne Freunde und mit Schalter aus sieht der Tagesstart aus wie vorher (`RoutineUITests` unverändert grün).

---

### S4 Abendroutine, Suche, Aktion (`feat/friends-evening-search`)

**Dateien.** Neu: `Tagwerk/Friends/FriendEveningSection.swift`, `TagwerkTests/FriendEveningTests.swift`, `TagwerkTests/FriendIntentTests.swift`, `TagwerkUITests/FriendsEveningUITests.swift` (mit `FriendsEveningLargeTextUITests`). Geändert: `Tagwerk/Routines/EveningSheet.swift`, `Friends/FriendsModel.swift`, `Packages/TagwerkCore/Sources/TagwerkCore/Search/SearchResults.swift`, `Search/SearchDocument.swift` und der Zusammenbau der Abschnitte samt Tests, `Tagwerk/Search/SearchModel.swift`, `Search/SearchRows.swift`, `Search/SearchSheet.swift`, `Search/SearchTexts.swift`, `App/AppEnvironment.swift` (`:1080`, `openFriend`), `Intents/TagwerkIntents.swift`, `Intents/IntentServices.swift`, `Settings/SiriShortcutsSettingsView.swift` (ein Fußsatz), Kataloge, `en.json`, `ui-test-durations.txt`, `nightly-only.txt`. Nicht geändert: `Intents/SiriPhraseCatalog.swift`, `AppShortcuts.xcstrings`, `TagwerkShortcuts`, `AI/`.

#### Task 4.1: Abschnitt in der Abendroutine

- [ ] Tests `FriendEveningTests`: `chips_areOrderedByUrgency_withoutPaused_atMostEight`; `tap_logsMeetingForTheRoutineDay` (Quelle `evening`, Tag = `eveningDay`); `secondTap_removesTheEntryOfThatDay`; `menu_logsCallOrMessage`; `section_hiddenWithoutFriendsOrWithSwitchOff`; `chip_isMarkedWhenAnyEntryExistsForTheDay`.
- [ ] `FriendEveningSection` in `EveningSheet` nach der Checkliste.
- [ ] UI-Tests `FriendsEveningUITests`: `testEveningAsksWhoYouSaw` (Chips beginnen mit Jonas), `testTapLogsMeetingAndSecondTapRemovesIt` (danach Liste „Freunde“ prüfen), `testOtherOpensFriendsPage`, `testEveningSectionAudit`; ohne Startargument bleibt der Tagesabschluss wie vorher (`RoutineUITests`, `AccessibilityAuditEveningUITests`).
- [ ] `S4-NEU`; Commit `feat: ask in the evening wrap-up who you saw`.

#### Task 4.2: Treffer in der Suche

- [ ] Kern: `SearchSectionKind.friends` (nach `notes`), `FriendSearchItem { id: UUID, name: String, detail: String }`, `SearchDocument(friendName:)`; Tests neben den vorhandenen Suchtests: `friends_matchByGivenAndFamilyName`, `friends_ignoreCaseAndDiacritics`, `friends_notMatchedByNote`.
- [ ] `SearchSources.friends: @MainActor () -> [FriendSearchItem] = { [] }`, gefüllt in `AppEnvironment.swift:1080`; Zeile und Abschnittstitel; `openFriend(_:)`. Test `AppToolsSearchTests` (oder der vorhandene Test der Assistentensuche): `assistantSearch_neverReceivesFriends`.
- [ ] UI-Test `testSearchFindsFriendAndOpensPage` (Suche „Jonas“ → Abschnitt „Freunde“ → Personenseite).
- [ ] `S4-NEU`; Commit `feat: find friends in the global search`.

#### Task 4.3: Aktion „Freund gesehen“

- [ ] Tests `FriendIntentTests`: `logFriendContact_logsMeetingForTodayWithSourceSiri`; `logFriendContact_unknownFriend_answersPolitely`; `logFriendContact_twiceToday_saysAlreadyLogged`; `friendEntities_listNonPausedFriends`; `shortcuts_stayAtTen` (`TagwerkShortcuts.appShortcuts.count == 10`).
- [ ] `FriendEntity`, `FriendEntityQuery`, `LogFriendContactIntent` (Muster `CheckHabitIntent`, `HabitEntity`), `IntentServices.logFriendContact(id:kind:)`, Fußsatz in `SiriShortcutsSettingsView`. `scripts/check-strings.py` muss grün bleiben (es vergleicht nur die Sätze der App-Kurzbefehle).
- [ ] `S4-NEU`; Commit `feat: add the shortcut action to log a contact with a friend`.

#### Task 4.4: Große Schrift, Abschluss

- [ ] `FriendsEveningLargeTextUITests` (Tagesabschluss mit Abschnitt, Takt `UITestCase.eveningClockArguments`); `nightly-only.txt`, `ui-test-durations.txt`; `AX5`, `S4-BESTAND`; Pull Request mit G15–G18.

**Abnahme S4:** `S4-NEU`, `S4-BESTAND`, `AX5` grün; die Suche des Assistenten liefert keine Freunde (Test); es bleiben zehn App-Kurzbefehle; die Aktion erscheint in der Kurzbefehle-App (G18).

---

### S5 Kalendervorschläge (`feat/friends-calendar-suggestions`)

**Dateien.** Neu: `Packages/TagwerkCore/Sources/TagwerkCore/FriendEventMatcher.swift`, `Packages/TagwerkCore/Tests/TagwerkCoreTests/FriendEventMatcherTests.swift`, `Tagwerk/Friends/FriendCalendarSuggestions.swift`, `TagwerkTests/FriendCalendarSuggestionTests.swift`, `TagwerkUITests/FriendsCalendarUITests.swift` (mit `FriendsCalendarLargeTextUITests`). Geändert: `Packages/TagwerkCore/Sources/TagwerkCore/CalendarEvent.swift`, `Packages/RemindersKit/Sources/RemindersKit/EventKitGateway.swift` (`calendarEvent(_:)`, `:708`), `Tagwerk/Friends/FriendsModel.swift`, `Friends/FriendsListPage.swift`, `App/DemoData.swift` (Demo-Termin), Kataloge, `en.json`, `ui-test-durations.txt`, `nightly-only.txt`.

#### Task 5.1: Abgleich im Kern (`FriendEventMatcher`)

```swift
public struct FriendName: Sendable, Hashable { public var id: UUID; public var givenName: String; public var familyName: String }
public struct FriendEventSuggestion: Sendable, Hashable, Identifiable {
    public var friendID: UUID; public var eventKey: String; public var day: PlanDay
    public var title: String; public var start: Date; public var end: Date
}
public struct FriendEventPair: Sendable, Hashable { public var eventKey: String; public var friendID: UUID }
public enum FriendEventMatcher {
    public static let lookbackDays = 14
    public static let limit = 3
    public static func suggestions(events: [CalendarEvent], friends: [FriendName], now: Date, calendar: Calendar,
                                   excludedCalendarIDs: Set<String>, dismissed: Set<FriendEventPair>,
                                   recorded: Set<FriendEventPair>, metDays: [UUID: Set<PlanDay>]) -> [FriendEventSuggestion]
}
```

Regeln: nur Termine, die vor `now` geendet haben und in den letzten 14 Tagen begannen; nicht aus `excludedCalendarIDs` (der Plan-Kalender `settings.planCalendarID`: Zeitblöcke tragen Aufgabentitel wie „Bei Jonas melden“); nicht abgesagt oder „frei“ (`isBusy == false`). Treffer, wenn Titel oder ein Teilnehmername den vollen Namen („Vorname Nachname“) als ganze Wörter enthält, oder den Vornamen als ganzes Wort und genau eine Person der Liste diesen Vornamen trägt. Vergleich ohne Groß- und Kleinschreibung und ohne diakritische Zeichen; Wortgrenzen sind alles außer Buchstaben und Ziffern. Ein Wort, dem unmittelbar ein Punkt und danach weiterer Text folgt, gilt als Abkürzung und zählt nicht („Max. Abgabe“; „Kino mit Max.“ am Ende des Titels zählt). Kein Vorschlag, wenn das Paar in `dismissed` oder `recorded` steht oder die Person an dem Tag schon ein Treffen hat. Je Termin und Person höchstens ein Vorschlag; neueste zuerst; höchstens drei.

- [ ] Tests, rot sehen, umsetzen. Die Klasse `FriendsCalendarUITests` entsteht erst in Task 5.3; bis dahin läuft `scripts/ci-remote-test.py FriendsUITests --fast yes`.
- [ ] Commit `feat: match past calendar events with friends' names`.

Tests: `fullName_inTitle_matches`; `uniqueGivenName_matchesAsWholeWord` („Bouldern mit Tim“); `givenName_insideAnotherWord_doesNotMatch` („Tim“ in „Timing“); `abbreviation_doesNotMatch` („Max“ in „Max. Abgabe“ nicht, in „Kino mit Max.“ doch); `givenName_sharedByTwoFriends_needsTheFullName` (Review Focus 3); `attendeeName_matches`; `caseAndDiacritics_areIgnored` („rené“ findet „René“); `futureOrRunningEvent_isIgnored`; `olderThanFourteenDays_isIgnored`; `planCalendar_isIgnored`; `freeOrDeclinedEvent_isIgnored`; `dismissedPair_isIgnored`; `recordedPair_isIgnored`; `dayWithMeeting_isIgnored`; `recurringEvent_suggestsEachOccurrenceOnce`; `limit_isThreeNewestFirst`; `emptyNames_neverMatch`.

#### Task 5.2: Teilnehmernamen in `CalendarEvent`

- [ ] `public var attendeeNames: [String] = []` in `CalendarEvent`; in `EventKitGateway.calendarEvent(_:)` aus `event.attendees` (ohne den eigenen Eintrag, nur nicht leere `name`). Test in `RemindersKitTests`, soweit die Abbildung dort ohne `EKEvent` prüfbar ist (nachlesen, sonst Test über `FriendCalendarSuggestionTests` mit `FakeCalendarStore`).
- [ ] Prüfen, dass nichts `CalendarEvent` für Vergleiche „hat sich etwas geändert“ nutzt, das durch das neue Feld häufiger auslöst (`grep -rn "== event\|events ==" app/Tagwerk`); Befund im Pull Request nennen.
- [ ] Commit `feat: read attendee names of calendar events`.

#### Task 5.3: Karte „Aus deinem Kalender“

- [ ] Tests `FriendCalendarSuggestionTests` (Modell mit einem `EventSearching`-Fake): `load_readsTheLastFourteenDaysOfTheSelectedCalendars`; `load_withoutAccessOrSwitchOff_isEmpty`; `accept_logsMeetingOnTheEventDayWithEventKey` (Quelle `calendar`); `accept_removesTheSuggestion`; `decline_storesDismissalAndRemovesTheSuggestion`; `load_prunesDismissalsOlderThanThirtyDays`.
- [ ] `FriendCalendarSuggestions` (lädt über `environment.eventSearcher` beim Erscheinen der Seite „Freunde“ und nach einer Änderung des Kalenders), Karte in `FriendsListPage`, Demo-Termin.
- [ ] UI-Tests `FriendsCalendarUITests`: `testSuggestionFromPastEvent` (Karte beginnt mit „Am“, enthält „Tim getroffen?“), `testAcceptLogsMeeting` (Karte weg, Tims Verlauf hat einen Eintrag mehr), `testDeclineIsRemembered` (nach Neustart der Seite keine Karte), `testNoCardWithSwitchOff`, `testSuggestionCardAudit`.
- [ ] `S5-NEU`; Commit `feat: suggest meetings from past calendar events`.

#### Task 5.4: Große Schrift, Abschluss

- [ ] `FriendsCalendarLargeTextUITests`; `nightly-only.txt`, `ui-test-durations.txt`; `AX5`, `S5-BESTAND`; Pull Request mit G19–G22.

**Abnahme S5:** `S5-NEU`, `S5-BESTAND`, `AX5` grün; nichts wird ohne Bestätigung eingetragen; „Nein“ bleibt gemerkt; ohne Kalenderzugriff oder mit Schalter aus fehlt die Karte; die Suche und „Planen“ verhalten sich wie vorher.

## Gerätetests für den Besitzer

Am iPhone, jeweils nach der Installation des genannten Strangs. Vor der ersten Installation von S1 eine Sicherung erstellen (neue Modelle im Schema).

| Nr. | Nach | Schritte | Erwartung |
|---|---|---|---|
| G1 | S2 Task 2.1 | Aufgaben › Freunde › „+“ › „Aus Kontakten auswählen …“. Drei Kontakte antippen: einen mit Foto und Geburtstag, einen ohne Foto, einen Firmenkontakt. „Fertig“. | Kein Berechtigungsdialog. Blatt „3 Personen übernehmen“ zeigt beim ersten Foto und Geburtstag, beim zweiten Initialen, beim dritten den Firmennamen. Bitte notieren, was davon fehlt. |
| G2 | S2 | Einstellungen von iOS › Datenschutz & Sicherheit › Kontakte | Tagwerk steht dort nicht. |
| G3 | S2 | Im Adressbuch den Nachnamen eines übernommenen Kontakts ändern. In Tagwerk auf der Personenseite „Aus Kontakten aktualisieren“, denselben Kontakt wählen. | Name ist ersetzt, keine zweite Person, Verlauf bleibt. |
| G4 | S2 | „Person ohne Kontakt anlegen“: „Opa Karl“, Kreis „Enge Freunde“. | Steht unter „Noch offen“ mit „Noch kein Datum“. |
| G5 | S2 | In der Liste auf einer Person nach rechts wischen: „Heute gesehen“. Dann in der Kapsel „Rückgängig“. | Person wechselt nach „Alles gut“ und wieder zurück; im Verlauf kein Eintrag. |
| G6 | S2 | Personenseite › „Kontakt festhalten …“: „Telefoniert“, „Gestern“, Notiz, „Sichern“. Dasselbe mit „Geschrieben“ bei einer roten Person. | Telefonat: „Wieder dran ab“ nennt gestern + ganzen Rhythmus. Nachricht: ein Viertel; die Person wird gelb, nicht grün. |
| G7 | S2 | Einstellungen › Freunde: „Freunde“ auf 8 Wochen stellen. Auf einer Personenseite „Eigener Rhythmus“ 7 Tage. | Ampeln der Liste folgen sofort. |
| G8 | S2 | VoiceOver einschalten, Liste „Freunde“ durchgehen; danach größte Schrift, hell und dunkel. | Jede Zeile nennt Name, Stufe als Text und Abstand; Aktionen „Heute gesehen“ vorhanden; kein Text abgeschnitten; Marke unter dem Namen. |
| G9 | S2 | Sicherung erstellen, eine Person löschen, Sicherung wiederherstellen. | Person, Verlauf, Notiz und Bild sind zurück. |
| G10 | S3 | Bei mindestens einer roten Person morgens den Tagesstart öffnen. | Abschnitt „Heute melden bei“ mit genau einer Person. |
| G11 | S3 | „Später“ tippen. | Die nächste rote Person erscheint; die erste steht in „Freunde“ mit „Später bis …“. |
| G12 | S3 | „Als Aufgabe übernehmen“. Tagesstart schließen, „Aufgaben“ öffnen. | Aufgabe „Bei … melden“ für heute; im Tagesstart kein weiterer Vorschlag an diesem Tag. |
| G13 | S3 | Die Aufgabe abhaken. Einmal „Sichern“, bei einer zweiten Person „Abbrechen“. Einmal „Rückgängig“ in der Kapsel der Aufgabe, bevor das Blatt beantwortet ist. | Blatt „Kontakt mit … festhalten?“ mit Vorgabe „Telefoniert“. Sichern: Person wird grün. Abbrechen: kein Eintrag. Rückgängig: Blatt verschwindet. |
| G14 | S3 | Auf einer Personenseite Geburtstag auf einen Tag in dieser Woche setzen; „Pausieren“ bei einer anderen Person. | Erste steht oben in ihrem Abschnitt mit „Geburtstag am …“; zweite unter „Pausiert“ und nie im Tagesstart. |
| G15 | S4 | Abends den Tagesabschluss öffnen. Eine Person antippen, eine zweite lange drücken › „Telefoniert“, die erste erneut antippen. | Abschnitt „Wen hast du heute gesehen?“; Einträge stehen im Verlauf; erneutes Tippen entfernt den Eintrag. |
| G16 | S4 | Tagesabschluss nach Mitternacht (vor 04:00) öffnen und eine Person antippen. | Der Eintrag trägt das Datum des Vortags. |
| G17 | S4 | Globale Suche: Vornamen eines Freundes. Danach den Assistenten fragen: „Wann habe ich … zuletzt gesehen?“ | Suche zeigt den Abschnitt „Freunde“ und öffnet die Personenseite. Der Assistent kennt die Person nicht. |
| G18 | S4 | Kurzbefehle-App › neue Aktion suchen: „Freund gesehen“, Person wählen, ausführen. Optional als Kurzbefehl benennen und per Siri sprechen. | Antwort „Treffen mit … für heute festgehalten.“; Eintrag im Verlauf. |
| G19 | S5 | Im Kalender einen Termin „Kaffee mit <Vorname eines Freundes>“ für gestern anlegen (gewählter Kalender). Aufgaben › Freunde. | Karte „Aus deinem Kalender“: „Am … <Vorname> getroffen?“. |
| G20 | S5 | „Als Treffen übernehmen“. | Karte weg, Eintrag mit dem Datum des Termins, Ampel grün. |
| G21 | S5 | Zweiten Termin anlegen, „Nein“ tippen, Seite verlassen und wieder öffnen. | Der Termin wird nicht wieder vorgeschlagen. |
| G22 | S5 | Termin mit einem Wort, das den Vornamen nur enthält (etwa „Timing“ bei „Tim“), und einen Zeitblock aus „Planen“ mit dem Namen im Titel. Schalter „Vorschläge aus dem Kalender“ aus. | Kein Vorschlag für beide; mit Schalter aus keine Karte. |

## Risiken

| Nr. | Risiko | Einschätzung | Gegenmaßnahme |
|---|---|---|---|
| R1 | Die Kontaktauswahl liefert Vorschaubild, Geburtstag oder Kennung nicht zuverlässig. | ungeprüft | Task 2.1 mit G1 vor dem Rest von S2; Rückfallebene dort. |
| R2 | Die Rückfrage nach dem Abhaken erscheint nicht, weil ein anderes Blatt offen ist oder die App im Hintergrund war (A8). | mittel | Blatt erst zeigen, wenn kein anderes offen ist; Tests für die Bedingung; G13. Zeigt sich das am Gerät als unzuverlässig, ersetzt eine Karte „Kontakt mit … festhalten?“ oben auf der Seite „Freunde“ das Blatt (eigene Entscheidung des Besitzers, offener Punkt O3). |
| R3 | „Später“ lässt eine überfällige Person eine Woche lang grün oder gelb erscheinen (A4). | sicher, folgt aus der Formel | Zusatz „Später bis …“ in der Zeile; G11. |
| R4 | Die neue Zeile verschiebt den Kopf von „Aufgaben“; bestehende UI-Tests und AX5-Audits dort ändern sich. | wahrscheinlich | `S2-BESTAND` direkt nach Task 2.2; Befunde beheben, nicht eintragen. |
| R5 | Fehltreffer bei Kalendervorschlägen (häufige Vornamen, Serientermine). | wahrscheinlich | Ganzwort-Regel, eindeutiger Vorname, höchstens drei, „Nein“ wird gemerkt, Schalter; Tests in Task 5.1. |
| R6 | Namen gelangen über den Aufgabentitel an die KI-Planung. | tritt ein, sobald „Als Aufgabe übernehmen“ genutzt wird und die KI-Planung an ist | Fußtext im Tagesstart; vom Besitzer so entschieden. |
| R7 | Die Aktion „Freund gesehen“ macht Vornamen und Namen für die Kurzbefehle-App und Siri auf dem Gerät sichtbar (`FriendEntity`). | sicher, auf dem Gerät | Nur Name, keine Notiz, kein Verlauf; im Pull Request von S4 nennen. |
| R8 | Eine unverschlüsselte Sicherung enthält Namen, Geburtstage, Notizen und Bilder. | sicher | Zeile in „Was wird gesichert?“; die Verschlüsselung der Sicherung ist vorhanden. Besitzer am 12.12.2026: bewusst akzeptiert, Bilder bleiben auch in unverschlüsselten Sicherungen. |
| R9 | Schema-Erweiterung um drei Modelle und sieben Einstellungsfelder. | gering (nur Neues mit Standardwerten) | Test mit Sicherung von vor S1; Sicherung vor der ersten Installation. |
| R10 | Neues Feld `attendeeNames` verändert Vergleiche von `CalendarEvent`. | gering | Prüfung in Task 5.2, `S5-BESTAND`. |
| R11 | Gewichte, Rhythmus und Vorwarnzeit sind ungeprüfte Setzungen. | sicher | Kreise einstellbar; nach einigen Wochen Nutzung prüfen. |
| R12 | Zu viel Rot bei vielen Personen. | wahrscheinlich ab etwa zehn Personen | Deckel von drei, „Später“, „Pausieren“, Start in Grau. |
| R13 | AX5-Audits der neuen Bildschirme (zweizeilige Zeilen, Chips, Karten). | mittel | Eigene Methode je Bildschirm, Messung vor einem Allowlist-Eintrag. |

## Offene Punkte

| Nr. | Punkt | Vorgabe im Plan |
|---|---|---|
| O1 | Siri-Satz für „Freund gesehen“. | Entschieden 12.12.: kein Siri-Satz, nur Aktion in der Kurzbefehle-App (A11). |
| O2 | Titel der übernommenen Aufgabe. | Entschieden 12.12.: „Bei … melden“ (A7). |
| O3 | Form der Rückfrage nach dem Abhaken (Blatt oder Karte), falls R2 eintritt. | Blatt. |
| O4 | ~~Bildunterschrift im Mockup zu KA3c nannte für das Telefonat die Hälfte.~~ | Erledigt: Mockup an die Entscheidung (Gewicht 1) angepasst. |
| O5 | Tracking. | Erledigt 12.12.: Epic #427; S1 #428, S2 #429, S3 #430, S4 #431, S5 #432. Pull Requests der Stränge mit `Refs #42x`, der letzte zusätzlich `Closes #427`. |
