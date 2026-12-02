# Kanban-Board im Projektfortschritt (#355) – Implementation Plan

> **Stand 02.12.2026**, Code-Grundlage Branch `chore/check-open-items` bei `c7ff835c` (Merge von #356). Plan von Fable; Pfade, Signaturen und Zeilennummern am Checkout nachgelesen, nichts gebaut oder getestet.

> **Entscheidungen:** keine. Das Issue besteht nur aus dem Titel „Projektübersicht über Kanban-Boards wie in Github Projects ergänzen“. Der Plan setzt die **Empfehlungen** aus den Mockups um (Variante C, Einstieg E-a, KB1–KB12 wie unten). Vor dem Start bestätigt der Nutzer Variante und offene Entscheidungen; der Abschnitt „Wenn eine andere Variante gewählt wird“ nennt die Unterschiede.

> **For agentic workers:** Task für Task, jeweils mit TDD, Schritte als Checkbox (`- [ ]`). Je Task ein Commit.

**Mockups:** `docs/superpowers/mockups/2026-12-02-kanban-board-mockups.html`

**Goal:**
- Jedes Projekt des Projektfortschritts (#332) hat ein Board: GitHub-Projekte mit den Optionen des Felds „Status“ als Spalten, alle anderen Quellen mit „Offen | Erledigt“.
- Die Projektseite zeigt eine Zeile „Board“ mit der Verteilung auf die Spalten; sie öffnet das Board als eigene Seite.
- Eine Karte lässt sich über ein Menü in eine andere Spalte verschieben. Bei GitHub-Projekten schreibt das den Status nach GitHub, auch für Issues, die nicht dem Nutzer zugewiesen sind. Bei Erinnerungen und lokalen Aufgaben erledigt bzw. öffnet es die Aufgabe.
- Das Board ist ohne Ziehen vollständig bedienbar, besteht die Audits (Standardgröße, AX5/dunkel) und hat für VoiceOver je Karte benannte Aktionen.

**Nicht im Umfang (Stufe 1):** Ziehen und Ablegen, waagerechtes Wischen zwischen Spalten, andere Felder als „Status“, eigene Spalten für Erinnerungen und lokale Aufgaben, Board über mehrere Projekte, Umsortieren innerhalb einer Spalte, Zwischenspeicher auf dem Gerät, Optionsfarben, Schließen oder Öffnen von Issues in Repository-Boards.

**Architecture:**
- **`TagwerkCore`, neu `ProjectBoard.swift`:** reine Regeln. Aus `[ProjectItemFact]` und einem `ProjectBoardLayout` entstehen die Spalten; dazu die Ziele eines Verschiebens und die sofortige Änderung der Fakten (optimistische Anzeige). Keine Texte, kein Netz.
- **`GitHubKit`:** `projectItems` liest zusätzlich die Item-ID. `GitHubTaskProvider.setProjectItemStatus` setzt den Status eines beliebigen Items über die vorhandene Mutation `GitHubWriter.updateMutation` (`updateProjectV2ItemFieldValue`); keine neue Mutation, kein neuer Scope (die Status-Schreibwege von #27 nutzen dieselbe).
- **App, `ProjectProgressStore`/`ProjectProgressSources`:** zwei neue Closures (`board`, `move`), damit Store, Tests und UI-Testmodus ohne Netz laufen. Das Board liest dieselben geladenen Fakten wie die Projektseite (kein zweiter Abruf, gleiche `maxAge` von 5 Minuten, gleicher veralteter Stand nach einem Fehler).
- **App, Ansichten:** neues Navigationsziel `TasksDestination.projectBoard`, `ProjectBoardView` (Spaltenleiste + Karten der gewählten Spalte), Zeile „Board“ in `ProjectProgressDetailView`.
- Kein neues SwiftData-Modell, keine neue Einstellung.

## Global Constraints

- **Strings:** Deutsch ist Quellsprache. Jeder neue Text steht in `app/Tagwerk/Localizable.xcstrings` (Paket-Texte im Katalog des Pakets) und in `scripts/translations/en.json`. Prüfen mit `scripts/sync-strings.sh --check --no-build --derived-data <dir>` und `scripts/check-strings.py --require-english`. Spaltennamen von GitHub („Ready“, „In progress“) werden **nicht** übersetzt (`Text(verbatim:)`).
- **Code:** Kommentare, Logs und Testnamen englisch. Neue Parameter öffentlicher Initialisierer haben Vorgabewerte (quellverträglich, Fixtures bleiben gültig).
- **Farben und Schrift:** nur die vorhandenen Töne (`.secondaryText`, `.orangeText`, siehe `Common/TextTones.swift`), keine festen Schriftgrößen, Tippziele mindestens 44 pt (`Common/MinimumTapTarget.swift` und `TouchTarget.swift` ansehen und verwenden). Zustand nie nur über Farbe.
- **Projektdatei:** `app/project.yml` (XcodeGen); `test-all.sh` ruft `xcodegen` selbst auf. Am Checkout prüfen, dass neue Dateien unter `Tagwerk/Projects` über die Ordner-Quelle aufgenommen werden.
- **Commits:** Conventional Commits auf Englisch, ohne Hinweis auf KI.
- **Tests:** nach jedem Task `TAGWERK_SKIP_UI_TESTS=1 app/test-all.sh`; UI-Tests gezielt mit `TAGWERK_UI_ONLY="ProjectBoardUITests" app/test-all.sh`; am Ende des Strangs der volle Lauf (lokal oder CI).
- **Tracking:** Issue #355 und `TODO.md` fasst der umsetzende Agent nicht an; das macht die Hauptsitzung.

## Befunde (Pfade unter `app/`)

### Was #332 schon liefert

- `Tagwerk/Projects/ProjectProgressStore.swift`: `ProjectProgressSources` (Closures `catalog`, `facts`, `time`, `activity`), `ProjectProgressStore` mit `states: [String: LoadState]`, `load(_:force:)`, `maxAge` 5 Minuten; `.failed(failure, stale:)` hält den älteren Stand. **Nur im Arbeitsspeicher**: nach einem Neustart ohne Netz gibt es keinen Stand.
- `Tagwerk/Projects/ProjectProgressSources+Live.swift:49–60`: GitHub-Projekte über `gitHub.api.projectItems(projectID:)` (alle Issues des Projekts, auch fremde, auch archivierte), Repositories über `repositoryIssues`; `:36–41` Erinnerungslisten (ohne die Einkaufsliste, nur gewählte Listen); `:42–44` „Lokal“.
- `Packages/TagwerkCore/Sources/TagwerkCore/ProjectProgress.swift:11–67`: `ProjectItemFact` mit `status`, `state`, `due`, `assignees`, `url`, `taskKey` (bei GitHub nur gesetzt, wenn Tagwerk die Aufgabe geladen hat), `estimateMinutes`, `isBlocked`, `isBlocker`. **Es fehlen** die Item-ID im Projekt und das Archiv-Kennzeichen.
- `Tagwerk/Projects/ProjectProgressSources+Demo.swift`: Demo-Projekte des UI-Testmodus. „Beispiel-Projekt“ hat offene Issues mit Status „In progress“, „Blocked“, „Ready“ (2×) und eines ohne Status; die geschlossenen haben keinen Status.
- `Tagwerk/Tasks/TasksDestination.swift`, `Tagwerk/Tasks/TaskListView.swift:116–127`: Navigationsziele `.projectProgressOverview`, `.projectProgress(reference)`.

### GitHub: Status lesen und schreiben

- `Packages/GitHubKit/Sources/GitHubKit/ProjectItems.swift`, Abfrage `ProjectsQuery.projectItems`: die Knoten lesen `isArchived`, `fieldValues`, `content`, **aber nicht `id`**. `ProgressItem` und `ProjectItemRecord` kennen die Item-ID deshalb nicht. Die Abfrage `assignedIssues` (`ProjectsQuery.swift`) liest `id` an der entsprechenden Stelle (`projectItems { nodes { id updatedAt isArchived … } }`); das Feld gibt es also.
- `ProjectsQuery.fieldsSelection` liest je Projekt die Felder mit `options { id name }` (Reihenfolge = Board-Reihenfolge). `GitHubMapping.statusOptions(in:)` gibt die Optionsnamen des Felds „Status“ (`GitHubMapping.statusField`) in dieser Reihenfolge; `ProjectInfo.canWrite` kommt aus `viewerCanUpdate`.
- `GitHubWriter.setField(_:fieldName:value:)` (`GitHubWriter.swift:32–53`) schreibt ein Feld eines Items. Für eine Auswahl löst es den Optionsnamen in die Options-ID auf und sendet `GitHubWriter.updateMutation`:

```graphql
mutation($project: ID!, $item: ID!, $field: ID!, $value: ProjectV2FieldValue!) {
  updateProjectV2ItemFieldValue(input: {projectId: $project, itemId: $item, fieldId: $field, value: $value}) {
    projectV2Item { id }
  }
}
```

  mit `value = { "singleSelectOptionId": "<Options-ID>" }`. **Achtung:** Fehlt das Feld oder die Option, kehrt `setField` still zurück; der neue Aufruf muss beides vorher prüfen und einen Fehler werfen.
- `GitHubTaskProvider.addToProject` (`GitHubTaskProvider.swift:271–290`) baut für ein frisches Item ein `ProjectPlacement(project:itemID:itemUpdatedAt:status:priority:due:estimateMinutes:)` von Hand und ruft `setField`. Dasselbe Muster trägt den neuen Aufruf.
- `GitHubTaskProvider.apply(_:to:expectedVersion:)` (`:144–180`, `write` ab `:370`) ist der Weg von #27 für **eigene** Issues: Versionsprüfung, Status je Projekt (`TaskEdit.statusChanges`), „Done“ in allen schreibbaren Projekten schließt das Issue, eine andere Stufe öffnet ein geschlossenes wieder. Aufgerufen über `TaskListModel.setStatus(_:subContainerID:to:)` (`Tagwerk/Tasks/TaskListModel.swift:256–269`), der auch das Aktivitätsprotokoll füllt (`logActivity`, `:541–545`).
- `GitHubTaskProvider.catalog(maxAge:)` (`:293–309`) liefert die Projekte mit Feldern aus dem gespeicherten Katalog (offline in jedem Alter) oder frisch.

### Aktivitätsprotokoll

- `Packages/TagwerkCore/Sources/TagwerkCore/TaskActivity.swift`: `TaskActivityEntry(kind: .statusChanged, taskKey:, title:, from:, to:, projectKeys:, occurredAt:)`; ein Statuswechsel gehört zu genau einem Projekt (`"gitHubProject:<id>"`, also `reference.key`). `Tagwerk/Persistence/TaskActivityRecord.swift:50`: `TaskActivityStore.record(_:)`. Der Abschnitt „Änderungen in Tagwerk“ der Projektseite wertet diese Einträge aus; ein Verschieben auf dem Board soll dort mitzählen.

### Tests und Audits

- `TagwerkUITests/ProjectProgressUITests.swift`: Basisklasse `ProjectProgressUITestCase` (`openOverview`, `openProject`, `row`, `scrollTo`), ab `:178` `auditProjectProgress(_:)` mit den Audit-Bildschirmen „Projektfortschritt“, „Projektseite“, „Projektseite Zeit“, „Projektseite Änderungen“; aufgerufen aus `AccessibilityAuditUITests.testAuditProjectProgress` (Standardgröße) und `AccessibilityAuditLargeTextUITests` (`:51`, AX5/dunkel, im PR-Satz).
- `TagwerkUITests/AuditAllowlist.swift:165–200`: Ausnahmen der Projektseiten (Abschnittstitel, Fußnoten). Neue Ausnahmen nur mit Beleg aus einem Sammel-Lauf (`TEST_RUNNER_AUDIT_COLLECT_FILE`), nie vorsorglich.
- `TagwerkUITests/ui-test-durations.txt`: Gewichte der Shards; `ProjectProgressUITests 483`, `ProjectProgressPageUITests 482` (zusammen 965 s für 14 Tests, rund 69 s je Test).

## Regeln

1. **Board je Projekt.** Ein Board gehört zu einer `ProjectProgressReference`.
2. **Layout „Status“** gilt für ein GitHub-Projekt, dessen Feld „Status“ mindestens eine Option hat. Spalten: die Optionen in Board-Reihenfolge, auch leere. Davor „Ohne Status“, **nur wenn** es Karten ohne Status gibt. Karten, deren Status keiner Option entspricht (umbenannte Option, veralteter Katalog), bekommen am Ende eine eigene Spalte mit diesem Namen; sie ist kein Ziel.
3. **Layout „Erledigung“** gilt für Erinnerungslisten, „Lokal“, Repositories und GitHub-Projekte ohne Feld „Status“. Spalten: „Offen“ (`state == .open`) und „Erledigt“ (`.completed`). `.closedNotPlanned` erscheint in diesem Layout nicht; ein Satz unter dem Board nennt die Anzahl.
4. **Geschlossene Issues im Layout „Status“** stehen wie auf GitHub in der Spalte ihres Status und tragen einen Haken (auch „nicht geplant“).
5. **Archivierte Items** fehlen auf dem Board (wie auf GitHub). Für die Zahlen des Projektfortschritts zählen sie weiter.
6. **Reihenfolge in einer Spalte:** erst offene Karten (Frist aufsteigend, ohne Frist danach; bei Gleichstand neuestes Anlagedatum zuerst, dann Titel), dann geschlossene (Schlussdatum absteigend, ohne Datum zuletzt).
7. **Begrenzung:** Von den geschlossenen Karten einer Spalte werden 20 gezeigt (`ProjectBoardRules.closedPageSize`), „Weitere zeigen“ jeweils 20 mehr. Offene Karten werden nie gekürzt. Die Anzahl in der Leiste ist die volle Anzahl.
8. **Verschiebbar** ist eine Karte, wenn
   - Layout „Status“: das Projekt schreibbar ist (`canWrite`), die Karte eine Item-ID hat und der Stand nicht wegen fehlender Verbindung veraltet ist;
   - Erinnerungsliste oder „Lokal“: immer (kein Netz nötig);
   - Repository oder GitHub-Projekt ohne „Status“: nie (Stufe 1, KB12).

   Ziele sind alle Spalten außer der aktuellen, außer „Ohne Status“ und den Spalten aus Regel 2, letzter Satz.
9. **Schreibweg im Layout „Status“:**
   - Karte ist eine in Tagwerk geladene, offene Aufgabe (`taskKey != nil` und in `taskList.items`): `TaskListModel.setStatus` (Weg von #27 mit Versionsprüfung, Protokoll und den Folgen für die Aufgabenliste; „Done“ in allen schreibbaren Projekten schließt das Issue).
   - sonst: `GitHubTaskProvider.setProjectItemStatus` setzt nur das Feld; ob GitHub das Issue schließt oder öffnet, entscheiden die Workflows des Projekts. Tagwerk schreibt selbst einen Protokolleintrag `.statusChanged`.
10. **Schreibweg im Layout „Erledigung“** (Erinnerung, lokal): nach „Erledigt“ über `TaskListModel.complete(_:)`, nach „Offen“ über `provider.task(id:)` und `TaskListModel.reopen(_:)` (Muster: `Search/SearchSheet.swift:244`).
11. **Sofortige Anzeige:** Die Karte wechselt die Spalte, bevor die Antwort da ist, und trägt bis dahin eine Fortschrittsanzeige; ihr Menü ist so lange gesperrt. Scheitert das Schreiben, kehrt sie zurück und ein Hinweis nennt den Grund. Nach Erfolg wird **nicht** neu geladen (ein Projekt kostet eine Abfrage je 100 Items); der nächste reguläre Abruf (Alter über 5 Minuten, Ziehen zum Aktualisieren) gleicht ab.
12. **Tippen auf eine Karte:** in `taskList.items` vorhanden → Editor (`AppTaskEditorSheet`, `App/EntrySheets.swift:7`, Aufruf wie `SearchSheet.swift:83`); sonst mit `url` → Link; sonst keine Aktion.

## Texte

Neue Schlüssel (Deutsch → Englisch). Vor dem Anlegen im Katalog suchen, ob es den Schlüssel schon gibt (`"Offen"`, `"Erledigt"`, `"Weitere zeigen"`, `"Auf GitHub öffnen"`, `"Erneut laden"` gibt es im Code).

| Deutsch | Englisch | Ort |
|---|---|---|
| `Board` | `Board` | Zeile der Projektseite |
| `Spalte` | `Column` | Auswahl bei großer Schrift |
| `Ohne Status` | `No status` | Spaltenname |
| `%lld Karte(n)` (Plural: „%lld Karte“ / „%lld Karten“) | `%lld card` / `%lld cards` | VoiceOver-Wert eines Leisteneintrags |
| `Verschieben nach` | `Move to` | Menütitel |
| `Verschieben …` | `Move …` | Knopf bei großer Schrift, Beschriftung von „•••“ |
| `Nach „%@“ verschieben` | `Move to “%@”` | VoiceOver-Aktion |
| `Nach „%@“ verschoben` | `Moved to “%@”` | VoiceOver-Ansage |
| `Spalte %@` | `Column %@` | Ende der VoiceOver-Beschriftung einer Karte |
| `nicht zugewiesen` | `unassigned` | Kartenzeile |
| `Keine Karten in „%@“` | `No cards in “%@”` | leere Spalte |
| `Wähle bei einer Karte „Verschieben nach“, um sie hierher zu legen.` | `Choose “Move to” on a card to put it here.` | leere Spalte, nur wenn verschiebbar |
| `Dieses Projekt hat kein Feld „Status“. Das Board zeigt offene und erledigte Issues.` | `This project has no “Status” field. The board shows open and completed issues.` | Hinweis |
| `Ein Repository hat keinen Status. Das Board zeigt offene und erledigte Issues.` | `A repository has no status. The board shows open and completed issues.` | Hinweis |
| `%lld nicht geplante(s) Issue(s) ausgeblendet` (Plural) | `%lld issue closed as not planned is hidden` / `%lld issues closed as not planned are hidden` | Hinweis |
| `Nur lesbar: In diesem Projekt darfst du keine Einträge ändern.` | `Read-only: you may not change items in this project.` | Hinweis |
| `Verschieben geht erst wieder mit Verbindung.` | `Moving works again once you are connected.` | Zusatz zum Offline-Hinweis |
| `Verschieben nicht möglich` | `Could not move the card` | Titel des Hinweises |
| `Keine Verbindung. Die Karte wurde nicht verschoben.` | `No connection. The card was not moved.` | Hinweis |
| `Die Karte wurde nicht verschoben.` | `The card was not moved.` | Hinweis ohne genaueren Grund |

Der Untertitel der Zeile „Board“ („Ready 2 · In progress 1 · Done 4“) ist aus Spaltenname und Anzahl zusammengesetzt (nur Spalten mit Karten) und braucht keinen eigenen Schlüssel. Die Pluralform in `en.json` folgt dem Muster der vorhandenen Einträge (Objekt mit `one`/`other`, siehe `"%lld Aufgabe(n) ohne Uhrzeit · %@"`).

## Datenmodell

### `TagwerkCore/ProjectProgress.swift`

`ProjectItemFact` bekommt zwei Felder mit Vorgabewert am Ende des Initialisierers:

- `projectItemID: String? = nil` – Kommentar: „The item of the issue in the GitHub Project (node ID), needed to write a project field; nil for every other source.“
- `isArchived: Bool = false`

### `TagwerkCore/ProjectBoard.swift` (neu)

```swift
/// How the board of a project is laid out and whether its cards may be moved.
public struct ProjectBoardLayout: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// The options of the Status field of a GitHub Project, in board order.
        case status(options: [String])
        /// Open and completed: every source without a Status field.
        case completion
    }
    public var kind: Kind
    /// The source takes moves at all (writable project, reminders, local tasks).
    public var canMove: Bool
    public init(kind: Kind, canMove: Bool)
}

public struct ProjectBoardColumn: Sendable, Hashable, Identifiable {
    public enum Key: Sendable, Hashable {
        case noStatus
        case status(String)
        case open
        case done
    }
    public var key: Key
    /// Whether a card can be moved into the column.
    public var isTarget: Bool
    public var open: [ProjectItemFact]
    public var closed: [ProjectItemFact]
    public var count: Int { open.count + closed.count }
    /// "noStatus", "status:<name>", "open" or "done".
    public var id: String
}

public enum ProjectBoardRules {
    public static let closedPageSize = 20
    public static func columns(facts: [ProjectItemFact], layout: ProjectBoardLayout) -> [ProjectBoardColumn]
    /// The column of an item; nil for an item that is not on the board (archived, or not planned in the completion layout).
    public static func key(of fact: ProjectItemFact, layout: ProjectBoardLayout) -> ProjectBoardColumn.Key?
    public static func targets(for fact: ProjectItemFact, in columns: [ProjectBoardColumn]) -> [ProjectBoardColumn.Key]
    /// The facts as they stand once the item sits in the target column (shown before the source answers). The date is the
    /// completion time of a move to the done column.
    public static func moving(_ id: String, to key: ProjectBoardColumn.Key, in facts: [ProjectItemFact], now: Date) -> [ProjectItemFact]
    public static func hiddenNotPlanned(facts: [ProjectItemFact], layout: ProjectBoardLayout) -> Int
}
```

`moving`: `.status(name)` setzt `status`; `.done` setzt `state = .completed`, `closedAt = now`; `.open` setzt `state = .open`, `closedAt = nil`; `.noStatus` ist kein Ziel und lässt die Fakten unverändert.

### `GitHubKit`

- `ProjectItemRecord`: neu `itemID: String?` (Parameter mit Vorgabewert `nil`).
- `ProjectsQuery.projectItems`: `nodes { id isArchived … }`; `ProgressItem` bekommt `let id: String?` (optional, damit handgeschriebene Fixtures ohne `id` weiter dekodieren) und den Schlüssel in `CodingKeys`; `ProgressIssue.record(item:)` reicht `item?.id` durch.
- `GitHubTaskProvider`, neu:

```swift
/// Sets the Status of one item of a project, whoever the issue is assigned to (board of the project progress, #355). Only the
/// field is written; the issue is neither closed nor reopened. Throws TaskWriteError.
public func setProjectItemStatus(projectID: String, itemID: String, to status: String) async throws
```

  Ablauf: Projekt in `(await catalog(maxAge: .infinity))?.projects ?? projects` suchen (`.infinity`: der gespeicherte Katalog reicht, die Options-IDs ändern sich selten) → fehlt es oder ist `canWrite == false`: `TaskWriteError.failed` mit dem vorhandenen Text „Der Status lässt sich in diesem Projekt nicht ändern.“ (`resolveStatusChanges`) → Option über `GitHubMapping.statusOption(named:in:)`, sonst `missingStatus` → `ProjectPlacement` wie in `addToProject` bauen → `setField(placement, fieldName: GitHubMapping.statusField, value: .singleSelect(option))` über den Writer, wie ihn die Klasse sonst erzeugt → Fehler durch `Self.taskError`. Schlägt die Mutation mit einem GraphQL-Fehler fehl, einmal mit frischem Katalog (`catalog(maxAge: 0)`) wiederholen (veraltete Options-ID); weitere Wiederholungen nicht.

### App (`ProjectProgressStore.swift`)

```swift
/// Why a card could not be moved.
enum ProjectMoveFailure: Error, Equatable {
    case offline
    case notAllowed
    case other(String?)
}

struct ProjectProgressSources {
    // existing closures …
    /// The layout of the board of a project, read from what is stored on the device where possible.
    var board: @MainActor (ProjectProgressReference) async -> ProjectBoardLayout = { _ in ProjectBoardLayout(kind: .completion, canMove: false) }
    /// Writes the move of one card. Throws ProjectMoveFailure.
    var move: @MainActor (ProjectProgressReference, ProjectItemFact, ProjectBoardColumn.Key) async throws -> Void = { _, _, _ in throw ProjectMoveFailure.notAllowed }
}
```

`ProjectProgressStore` neu: `private(set) var layouts: [String: ProjectBoardLayout]`, `private(set) var movingIDs: Set<String>`, `func loadLayout(_:force:) async`, `func layout(of:) -> ProjectBoardLayout?`, `func move(_ fact: ProjectItemFact, in reference: ProjectProgressReference, to key: ProjectBoardColumn.Key) async -> ProjectMoveFailure?`. Regel 11: Fakten in `states[key]` über `ProjectBoardRules.moving` ersetzen, `fetchedAt` und `isTruncated` behalten; bei Fehler **nur diese Karte** auf ihren vorherigen Stand zurücksetzen, nicht den ganzen Stand, damit ein zwischenzeitlicher Abruf nicht überschrieben wird.

## Tasks

### Task 1: Board-Regeln in `TagwerkCore`

Dateien: `Packages/TagwerkCore/Sources/TagwerkCore/ProjectProgress.swift` (zwei Felder), neu `…/ProjectBoard.swift`, neu `Packages/TagwerkCore/Tests/TagwerkCoreTests/ProjectBoardTests.swift`.

- [ ] Tests zuerst (Swift Testing, Muster `ProjectProgressTests.swift`):

| Test | Eingabe | Erwartung |
|---|---|---|
| `statusLayout_columnsFollowTheBoardOrder` | Optionen Backlog, Ready, In progress, Done; Fakten in Ready (2) und In progress (1) | vier Spalten in dieser Reihenfolge, Backlog und Done leer, alle `isTarget` |
| `statusLayout_noStatusColumnOnlyWithCards` | ein Fakt ohne Status / keiner | Spalte `.noStatus` vorn, `isTarget == false` / keine solche Spalte |
| `statusLayout_unknownStatusGetsItsOwnColumn` | Status „Later“, nicht in den Optionen | Spalte `.status("Later")` am Ende, kein Ziel |
| `statusLayout_closedIssuesStayInTheirStatus` | geschlossenes Issue mit Status „Done“, eines „nicht geplant“ mit „Ready“ | in `closed` der jeweiligen Spalte |
| `archivedItemsAreNotOnTheBoard` | `isArchived == true` | in keiner Spalte, `key(of:)` ist `nil` |
| `completionLayout_openAndDone` | offen, erledigt, nicht geplant | Spalten `.open`, `.done`; nicht geplant fehlt, `hiddenNotPlanned == 1` |
| `order_openByDueThenNewest_closedByClosingDate` | Regel 6 mit Gleichständen | genaue Reihenfolge der IDs |
| `targets_excludeCurrentNoStatusAndUnknown` | Karte in Ready | alle Optionen außer Ready |
| `moving_setsTheStatus`, `moving_toDoneCompletes`, `moving_toOpenReopens`, `moving_toNoStatusChangesNothing` | je ein Fakt | geänderte Felder wie im Datenmodell |

- [ ] Umsetzen; `TAGWERK_SKIP_UI_TESTS=1 app/test-all.sh`.
- [ ] Commit: `feat(core): add the board rules of the project progress`.

### Task 2: `GitHubKit` – Item-ID lesen, Status eines beliebigen Items setzen

Dateien: `Packages/GitHubKit/Sources/GitHubKit/ProjectItems.swift`, `GitHubTaskProvider.swift`; Tests `Tests/GitHubKitTests/ProjectItemsTests.swift`, neu `Tests/GitHubKitTests/ProjectItemStatusTests.swift`, `Fixtures.swift`.

- [ ] Tests: `projectItems_readsTheItemID` (Fixture mit `"id": "PVTI_1"`; dazu eine Prüfung, dass die Abfrage `id` auf der Item-Ebene anfordert, robust gegen Leerraum); `projectItems_withoutItemIDStillDecode` (bestehende Fixtures).
- [ ] Tests für `setProjectItemStatus` (Aufbau wie `GitHubStatusWriteTests`: `StubTransport`, `MemoryGitHubCache`, ein `GitHubCatalogStore` im Speicher mit einem Projekt `PVT_1` und dem Feld „Status“ samt Optionen):
  - `writesTheOptionIDOfTheStatus`: genau eine Anfrage mit `updateProjectV2ItemFieldValue`, im Body `"project":"PVT_1"`, `"item":"PVTI_1"`, die Feld-ID und `"singleSelectOptionId"` der Option (Variablennamen wie in `GitHubWriter.FieldUpdate`); **kein** PATCH auf das Issue.
  - `matchesTheOptionWithoutRegardToCase`.
  - `unknownStatusThrows`, `readOnlyProjectThrows`, `unknownProjectThrows`: je `TaskWriteError.failed`, keine Mutation gesendet.
  - `networkErrorIsOffline`: `TaskWriteError.offline`.
  - `graphQLErrorRetriesOnceWithAFreshCatalog`.
- [ ] Umsetzen wie im Abschnitt „Datenmodell“. Neue deutsche Texte im Paket nur, wenn kein vorhandener passt (Katalog `Packages/GitHubKit/Sources/GitHubKit/Resources/Localizable.xcstrings`).
- [ ] Commit: `feat(github): read project item ids and set the status of any item`.

### Task 3: Quellen und Store

Dateien: `Tagwerk/Projects/ProjectProgressStore.swift`, `ProjectFactsMapping.swift`, `ProjectProgressSources+Live.swift`, `ProjectProgressSources+Demo.swift`, `Tagwerk/App/AppEnvironment.swift:510–520`, `Tagwerk/Tasks/TaskListModel.swift`; Tests `TagwerkTests/ProjectProgressStoreTests.swift`, `ProjectFactsMappingTests.swift`, neu `TagwerkTests/ProjectBoardMoveTests.swift`.

- [ ] `ProjectFactsMapping.fact(_ record: ProjectItemRecord, …)`: `projectItemID: record.itemID`, `isArchived: record.isArchived`. Test ergänzen.
- [ ] `TaskListModel`: `setStatus` gibt die geschriebene Aufgabe zurück (`@discardableResult func setStatus(…) async -> TaskItem?`; Verhalten sonst unverändert, Aufrufer prüfen: `grep -rn "setStatus(" app/Tagwerk`). Neu `func takeLastError() -> String?` (gibt `lastError` zurück und leert ihn; `lastError` ist `private(set)`), damit das Board den Grund zeigt und die Aufgabenliste ihn nicht ein zweites Mal meldet. Tests in der vorhandenen Testdatei von `TaskListModel`.
- [ ] `ProjectProgressSources.live`: neuer Parameter `recordActivity: @escaping @MainActor ([TaskActivityEntry]) -> Void` (in `AppEnvironment`: `{ taskActivity.record($0) }`).
  - `board`: `.gitHubProject` → Projekt im Katalog (`gitHub.catalog(maxAge: AppEnvironment.catalogMaxAge)`, sonst `gitHub.projects`) suchen; Optionen = `GitHubMapping.statusOptions(in:)`; leer oder Projekt unbekannt → `.completion`, `canMove: false`; sonst `.status(options:)`, `canMove: project.canWrite && taskList.provider(for: .github) != nil`. `.gitHubRepository` → `.completion`, `canMove: false`. `.remindersList` → `.completion`, `canMove: reminderStore.accessState == .fullAccess`. `.local` → `.completion`, `canMove: true`.
  - `move`, Layout „Status“ (Regel 9): Ist `fact.taskKey` gesetzt und die Aufgabe in `taskList.items`, dann `taskList.setStatus(id, subContainerID: reference.id, to: name)`; `nil` → `throw ProjectMoveFailure.other(taskList.takeLastError())`. Sonst `guard let itemID = fact.projectItemID` (sonst `.notAllowed`), `try await gitHub.setProjectItemStatus(projectID: reference.id, itemID: itemID, to: name)`, danach `recordActivity([TaskActivityEntry(kind: .statusChanged, taskKey: TaskID(source: .github, rawValue: fact.id).key, title: fact.title, from: fact.status, to: name, projectKeys: [reference.key], occurredAt: now())])`. Fehlerabbildung: `TaskWriteError.offline` → `.offline`; `.failed(text)` → `.other(text)`; `.signedOut` → `.notAllowed`; Rest → `.other(nil)`.
  - `move`, Layout „Erledigung“ (Regel 10): `TaskID` aus Quelle und `fact.id` bilden (so, wie `ProjectFactsMapping` den `taskKey` baut). `.done`: `await taskList.complete(id)`; Erfolg am Code festmachen (z. B. `lastCompleted?.id == id`). Eine wiederkehrende Aufgabe bleibt offen und rückt weiter: kein Fehler, aber der Store lädt das Projekt danach neu, damit die Karte wieder unter „Offen“ steht. `.open`: `try await provider.task(id:)`, dann `taskList.reopen(item)`; `nil` → Fehler mit `takeLastError()`.
- [ ] Die Wahl des Schreibwegs als reine Funktion herausziehen (`ProjectBoardMove.route(kind:fact:target:loadedTaskKeys:) -> Route` mit `.taskListStatus`, `.projectItem(itemID:)`, `.complete`, `.reopen`, `.none`) und in `ProjectBoardMoveTests` für jede Kombination aus Quelle, Ziel und „geladen/nicht geladen“ testen, ebenso die Fehlerabbildung; die Closures selbst bleiben dünn.
- [ ] `ProjectProgressSources.demo`: Optionen des „Beispiel-Projekts“ `["Backlog", "Ready", "In progress", "Blocked", "Review", "Done"]`, `canMove: true`; die übrigen Demo-Projekte `.completion`, `canMove: true`. Die geschlossenen Demo-Issues t1, t2, t3, t9 bekommen `status: "Done"`; t4 („nicht geplant“) bleibt ohne Status, damit „Ohne Status“ eine offene (#240) und eine geschlossene Karte (#322) hat. `move` gelingt immer, außer für die Karte `t10` nach `"Blocked"`: `throw ProjectMoveFailure.offline` (fester Fehlerfall für den UI-Test, im Kommentar benennen). **Prüfen**, dass die Erwartungen der bestehenden Tests (`ProjectProgressUITests`, `ProjectProgressPageUITests`, `ProjectProgressTextsTests`, `ProjectProgressStoreTests`) davon unberührt bleiben.
- [ ] `ProjectProgressStore`: `loadLayout`, `layout(of:)`, `move`. Tests (Muster `Recorder` und `Gate` in `ProjectProgressStoreTests`):
  - `move_showsTheCardInTheTargetAtOnce` (während die Quelle wartet, steht der Fakt schon im Ziel und die ID in `movingIDs`);
  - `move_keepsFetchedAtAndTruncation`;
  - `move_failureRestoresTheCardAndReturnsTheReason`;
  - `move_failureKeepsAReloadThatArrivedMeanwhile`;
  - `move_whileTheCardIsMovingIsIgnored`;
  - `move_withoutLoadedFactsReturnsNotAllowed`;
  - `layout_isLoadedOncePerProjectAndAgainWithForce`.
- [ ] Commit: `feat(projects): load board layouts and move cards through the progress store`.

### Task 4: Board-Seite (Variante C) und Einstieg

Dateien: neu `Tagwerk/Projects/ProjectBoardView.swift`, `ProjectBoardColumnBar.swift`, `ProjectBoardCard.swift`, `ProjectBoardTexts.swift`; geändert `Tagwerk/Tasks/TasksDestination.swift`, `Tagwerk/Tasks/TaskListView.swift:116–127`, `Tagwerk/Projects/ProjectProgressDetailView.swift` (`headerSection`), `Tagwerk/Common/AccessibilityID.swift`, `Tagwerk/Localizable.xcstrings`, `scripts/translations/en.json`; Tests neu `TagwerkTests/ProjectBoardTextsTests.swift`.

- [ ] `TasksDestination`: `case projectBoard(ProjectProgressReference)` mit Kommentar; Ziel in `TaskListView` → `ProjectBoardView(reference:)`. Weitere `switch` über `TasksDestination` suchen (`grep -rn "projectProgressOverview" app/Tagwerk`).
- [ ] `AccessibilityID.ProjectBoard` (neues `enum` hinter `ProjectProgress`):

```swift
enum ProjectBoard {
    /// The row "Board" on the page of a project.
    static let entryRow = "projectBoard.entryRow"
    /// The bar of the columns, one entry of it, and the picker that replaces the bar at accessibility text sizes.
    static let columnBar = "projectBoard.columnBar"
    static func column(_ id: String) -> String { "projectBoard.column.\(id)" }
    static let columnPicker = "projectBoard.columnPicker"
    /// A card and its move menu; the title makes them unique.
    static func card(_ title: String) -> String { "projectBoard.card.\(title)" }
    static func cardMenu(_ title: String) -> String { "projectBoard.cardMenu.\(title)" }
    /// The sentence of an empty column, the notes of the board and "Weitere zeigen".
    static let emptyColumn = "projectBoard.emptyColumn"
    static let note = "projectBoard.note"
    static let showMore = "projectBoard.showMore"
}
```

- [ ] `ProjectBoardTexts` (reine Funktionen, getestet): `columnTitle(_ key:)` („Ohne Status“, „Offen“, „Erledigt“ lokalisiert; Statusnamen unverändert), `cardMeta(_ fact:kind:)` („#332 · melvinmng · 4 h“; höchstens zwei Namen, dann „+1“; ohne Zugewiesene bei GitHub „nicht zugewiesen“; Schätzung über die vorhandene Dauerformatierung in `ProjectProgressTexts`), `cardTags(_ fact:now:calendar:)` (Frist über `DueText`, „blockiert“, „blockiert andere“ – die Schlüssel aus `ProjectProgressTexts.itemDetail` wiederverwenden), `cardAccessibilityLabel`, `entrySubtitle(columns:)`, `failureText(_ failure: ProjectMoveFailure)`, `layoutNote(…)`.
- [ ] `ProjectBoardColumnBar`: `ScrollView(.horizontal)` mit `ScrollViewReader` (gewählter Eintrag rollt in Sicht), je Spalte ein `Button` mit Name und Anzahl, Mindesthöhe 44 pt, gewählter Eintrag gefüllt **und** mit `.accessibilityAddTraits(.isSelected)`; Beschriftung „Ready“, Wert „2 Karten“. Bei `dynamicTypeSize.isAccessibilitySize` stattdessen `Picker("Spalte", selection:)` mit `.pickerStyle(.menu)` und Einträgen „Ready (2)“.
- [ ] `ProjectBoardCard`: Titel (`.body.weight(.semibold)`, höchstens drei Zeilen, bei `isAccessibilitySize` unbegrenzt), Zeile `cardMeta` (`.caption`, `.secondaryText`), Marken als Text in einer umbrechenden Zeile (bei großer Schrift untereinander), Haken-Symbol vor dem Titel bei geschlossenen (im VoiceOver-Label „erledigt“). Rechts `Menu` mit `Label("Verschieben …", systemImage: "ellipsis")` (nur Symbol; bei `isAccessibilitySize` als Textknopf unter dem Inhalt), darin Abschnitt „Verschieben nach“ mit den Zielen und bei vorhandener `url` „Auf GitHub öffnen“. Zusätzlich `.contextMenu` mit denselben Einträgen. Die Karte ist ein VoiceOver-Element (Label aus `cardAccessibilityLabel`) mit `.accessibilityAction(named:)` „Nach „Ready“ verschieben“ je Ziel (Muster `SearchSheet.swift:510`). Während `movingIDs` die Karte enthält: `ProgressView` statt Menü. Ohne Ziel (nur lesbar, offline): kein Menü, keine Aktionen.
- [ ] `ProjectBoardView`: `List` mit den Karten der gewählten Spalte, Spaltenleiste in `.safeAreaInset(edge: .top)` mit einem Hintergrund, durch den rollende Karten nicht scheinen. Zustand: `selected` (Start: erste Spalte mit Karten, die nicht „Ohne Status“ ist; sonst die erste), `shownClosed: [String: Int]`, `failure: ProjectMoveFailure?`, `editing: TaskItem?`. `.task` lädt Fakten und Layout, `.refreshable` beides mit `force`. Zustände wie die Projektseite: kein Stand und Fehler → `ProjectProgressTexts.failureText` + „Erneut laden“ (`AccessibilityID.ProjectProgress.retry`); Stand und Fehler → oranger Hinweis über den Karten, bei `.offline` mit „Verschieben geht erst wieder mit Verbindung.“ und ohne Menüs für GitHub-Karten; leere Spalte → Text in der Liste (kein Vollbild, die Leiste bleibt bedienbar). Fußnoten wie auf der Projektseite (`listRowBackground(Color.clear)`, `.footnote`): Hinweis zum Layout, Anzahl ausgeblendeter Einträge, „Stand: …“. Nach erfolgreichem Verschieben `AccessibilityNotification.Announcement` mit „Nach „…“ verschoben“; bei Fehler `.alert("Verschieben nicht möglich", …)`. Titel der Seite: `reference.title`, inline. Das „+“ der Projektseite (`NewTaskDestination`) nur übernehmen, wenn es ohne Umbau geht; sonst weglassen und im Bericht nennen.
- [ ] `ProjectProgressDetailView.headerSection`: nach dem Zahlenblock eine Zeile `NavigationLink(value: TasksDestination.projectBoard(reference))` mit Titel „Board“, Untertitel `entrySubtitle` und einem schmalen Verteilungsbalken (`accessibilityHidden(true)`); `AccessibilityID.ProjectBoard.entryRow`. Der Zahlenblock ist heute mit `.accessibilityElement(children: .combine)` zusammengefasst; die neue Zeile steht **außerhalb** dieses Elements.
- [ ] Tests `ProjectBoardTextsTests`: jede Funktion mit den Fällen der Tabelle „Aufbau einer Karte“ der Mockups; `cardAccessibilityLabel` nennt Titel, Nummer, Zugewiesene, Frist, Schätzung, Zustand und Spalte in dieser Reihenfolge.
- [ ] Strings: alle neuen Schlüssel in `Localizable.xcstrings` und `en.json` (Tabelle „Texte“); `scripts/sync-strings.sh` schreibt die Schlüssel aus dem Build in den Katalog, danach `--check` und `check-strings.py --require-english`.
- [ ] Commit: `feat(projects): add the board page with a column bar and a move menu`.

### Task 5: UI-Tests

Dateien: neu `TagwerkUITests/ProjectBoardUITests.swift` (`final class ProjectBoardUITests: ProjectProgressUITestCase`), `TagwerkUITests/ui-test-durations.txt`.

- [ ] Hilfen in der neuen Datei: `openBoard(_ project:)` (über `openOverview`, `openProject`, `scrollTo` der Zeile `ProjectBoard.entryRow`), `column(_ id:)`, `card(_ title:)`, `move(_ title:to:)` (Menü über `cardMenu`, Eintrag über die Beschriftung).
- [ ] Tests:
  1. `testBoardOpensFromTheProjectPageAndListsTheStatusColumns`: Leiste zeigt „Ohne Status“, „Backlog“, „Ready“, „In progress“, „Blocked“, „Review“, „Done“; „Ready“ ist gewählt und zeigt „Sprachmodell wechseln“ und „Widget-Größen prüfen“.
  2. `testChoosingAColumnShowsItsCards`: „In progress“ → „Projektfortschritt“; „Review“ → Satz der leeren Spalte.
  3. `testMovingACardChangesBothColumns`: „Sprachmodell wechseln“ nach „In progress“ → Wert von „Ready“ enthält „1“, von „In progress“ „2“; die Karte steht in „In progress“.
  4. `testAFailedMoveReturnsTheCardAndSaysWhy`: „Widget-Größen prüfen“ nach „Blocked“ (fester Fehlerfall der Demo-Quelle) → Hinweis „Verschieben nicht möglich“, Karte wieder in „Ready“.
  5. `testReminderListHasOpenAndDone`: Board von „Privat & Haushalt“ zeigt „Offen“ und „Erledigt“; eine Karte lässt sich nach „Erledigt“ verschieben.
  6. `testClosedIssuesShowInDone`: „Done“ zeigt „Begrüßung überarbeiten“.
- [ ] Zeilen nur über die vorhandenen Hilfen ansteuern (`dragUntilExistsAndHittable`, `waitUntilGone`); keine festen Wartezeiten.
- [ ] `ui-test-durations.txt`: Zeile `ProjectBoardUITests 410`, alphabetisch einsortiert, im Kommentarblock als Schätzung vermerkt („est.“: 6 Tests × rund 69 s, abgeleitet aus 965 s für die 14 Tests der beiden `ProjectProgress…`-Klassen). `scripts/ui-test-shards.py plan 2 --set pr` ausführen und die Aufteilung im Bericht nennen. Nach dem ersten CI-Lauf durch den gemessenen Wert ersetzen.
- [ ] Commit: `test(ui): cover the project board`.

### Task 6: Audits

Dateien: `TagwerkUITests/ProjectProgressUITests.swift` (`auditProjectProgress`, ab `:178`), bei Bedarf `TagwerkUITests/AuditAllowlist.swift`, `ui-test-durations.txt`.

- [ ] In `auditProjectProgress` nach „Projektseite Änderungen“ und vor dem Wechsel zu „Lokal“: die Zeile „Board“ über `dragUntilExistsAndHittable` ansteuern (sie liegt oberhalb, also zurückrollen), antippen, `waitUntilScreenIsStable()`, `try audit("Projekt-Board")`; dann die Spalte „Done“ wählen (bei AX5 über `ProjectBoard.columnPicker`, sonst über die Leiste; die Hilfsfunktion prüft, welches Element existiert), `try audit("Projekt-Board Erledigt")`; zurück zur Projektseite.
- [ ] Sammel-Lauf vor jeder Ausnahme: `TEST_RUNNER_AUDIT_COLLECT_FILE=<Datei> TAGWERK_UI_ONLY="AccessibilityAuditUITests/testAuditProjectProgress AccessibilityAuditLargeTextUITests" app/test-all.sh`. Befunde zuerst beheben (Kontrast: Primärfarbe statt Grau auf gruppiertem Grund, wie `ProgressSectionHeader`; abgeschnittener Text: Umbruch statt einzeiliger Begrenzung). Wahrscheinlichster Befund ist ein am rechten Rand angeschnittener Leisteneintrag („Text abgeschnitten“); Gegenmittel: der gewählte Eintrag rollt in Sicht und der Audit-Schritt prüft den Anfang der Leiste. Nur was sich nicht beheben lässt, kommt mit Lauf-Nummer und Begründung in `AuditAllowlist.swift`, als eigene `Entry` mit `screens: ["Projekt-Board", "Projekt-Board Erledigt"]`.
- [ ] `ui-test-durations.txt`: `AccessibilityAuditUITests` und `AccessibilityAuditLargeTextUITests` erst nach einem gemessenen Lauf anpassen (zwei Audit-Bildschirme mehr; Größenordnung je 60–120 s, **geschätzt**). Wird `testAuditProjectProgress` zu lang (Audit-Zeitlimit der CI-Läufer, siehe Kopfkommentar von `AccessibilityAuditUITests.swift`), das Board in einen eigenen Test `testAuditProjectBoard` legen.
- [ ] Commit: `test(ui): audit the project board at default and largest text size`.

### Task 7: Abschluss

- [ ] `README.md`: gibt es einen Abschnitt zum Projektfortschritt (`grep -n "Projektfortschritt" README.md`), dort zwei Sätze zum Board (was die Spalten bedeuten, was Verschieben schreibt); sonst nichts ergänzen und im Bericht nennen.
- [ ] Voller Lauf `app/test-all.sh` oder CI; UI-Tests, die erst im zweiten Versuch bestehen, im Bericht nennen.
- [ ] Gerätetest-Liste für den Nutzer (nicht automatisierbar): VoiceOver-Aktionen einer Karte, Ansage nach dem Verschieben, AX5 mit langen Titeln, Verschieben eines fremden Issues in einem echten Projekt (Status auf github.com prüfen), Verhalten im Flugmodus, nur lesbares Projekt.

### Stufe 2 (eigener Plan, erst nach Rückmeldung)

- Ziehen einer Karte auf einen Eintrag der Spaltenleiste (`.draggable`/`.dropDestination` mit einem kleinen `Transferable`, das Projekt-Schlüssel und Karten-ID trägt; Ziel hervorgehoben; nicht bei `isAccessibilitySize`, dort gibt es keine Leiste).
- Waagerechtes Wischen zwischen Spalten, nur wenn es am Gerät die Zurück-Geste nicht stört.
- Erweiterungen je nach Entscheidung KB4, KB5, KB7, KB10, KB12.

## Offline- und Cache-Verhalten

| Lage | Board | Verschieben |
|---|---|---|
| verbunden, Stand jünger als 5 Minuten | aus dem Store, kein Abruf | ja |
| verbunden, Stand älter | Abruf beim Öffnen, bis dahin der alte Stand | ja |
| Abruf scheitert, älterer Stand vorhanden | alter Stand mit orangem Hinweis und Zeitpunkt | GitHub: nein; Erinnerungen, lokal: ja |
| Abruf scheitert, kein Stand (z. B. nach Neustart) | Fehlertext und „Erneut laden“ | nein |
| Verbindung reißt beim Verschieben ab | Karte kehrt zurück, Hinweis | – |
| Spalten (Optionen) | aus dem gespeicherten Katalog (`GitHubCatalogStore`), offline in jedem Alter | – |

Es gibt **keine Warteschlange** für Schreibvorgänge ohne Netz; das entspricht dem Editor, der GitHub-Aufgaben offline nur lesbar zeigt (`respectsOffline` in `AppTaskEditorSheet`).

## Wenn eine andere Variante gewählt wird

Tasks 1–3 (Regeln, GitHubKit, Store) und die Texte bleiben in jeder Variante gleich. Es ändern sich Task 4 (Ansicht), Teile von Task 5 und das Audit-Risiko in Task 6.

- **Variante A (Spalten zum Blättern):** `ProjectBoardColumnBar` entfällt. `ProjectBoardView` wird ein waagerechtes `ScrollView` mit `.scrollTargetBehavior(.viewAligned)` und einer senkrechten Kartenliste je Spalte, dazu eine Seitenanzeige. Zusätzlich nötig: Spalten außerhalb des Bildschirms für die Bedienungshilfen ausblenden (sonst meldet der Audit voraussichtlich angeschnittene Texte der Nachbarspalte), eine Regel für `isAccessibilitySize` (volle Breite, keine hervorschauende Spalte), Prüfung der Zurück-Geste am linken Rand, „Ziehen zum Aktualisieren“ je Spalte. UI-Tests wechseln Spalten durch Wischen statt Tippen (langsamer, höheres Gewicht in `ui-test-durations.txt`). Ziehen und Ablegen (Stufe 2) braucht selbstgebautes Weiterblättern am Rand. Aufwand deutlich höher; mit mindestens einem zusätzlichen Sammel-Lauf der Audits ist zu rechnen (Schätzung).
- **Variante B (Abschnitte untereinander):** `ProjectBoardColumnBar` entfällt, `ProjectBoardView` wird eine `List` mit einem einklappbaren Abschnitt je Spalte (Zustand wie `expandedGroups` der Projektseite), Karten bekommen zusätzlich `.swipeActions` für die nächste Spalte. `AccessibilityID.ProjectBoard.column` benennt die Abschnittsköpfe, `columnPicker` entfällt. Geringster Aufwand; Regel 7 (20 geschlossene Karten) wird wichtiger, weil alle Spalten in einer Liste stehen.
- **Einstieg E-b** statt E-a: kein neues Navigationsziel; `ProjectProgressDetailView` bekommt einen Umschalter und zeigt wahlweise den bisherigen Inhalt oder das Board. Die Audit-Schritte der Projektseite müssen den Umschalter berücksichtigen.

## Offene Entscheidungen

| Kürzel | Frage | Optionen | Empfehlung (im Plan umgesetzt) |
|---|---|---|---|
| KB1 | Was heißt „Projektübersicht“ im Titel: Board je Projekt oder ein Board über alle Projekte? | a) je Projekt · b) über alle | **a**. Spalten verschiedener Projekte und Quellen haben keine gemeinsame Bedeutung; b bräuchte eine erfundene Zuordnung. |
| KB2 | Nur lesen oder verschieben? | a) nur lesen · b) verschieben mit Rückfrage · c) verschieben ohne Rückfrage, mit Rücknahme bei Fehler | **c**. Ein Board ohne Verschieben ist die Gruppierung, die die Projektseite schon hat; der Schreibweg existiert seit #27. |
| KB3 | Verschieben nach „Done“ (und heraus): Issue schließen bzw. öffnen? | a) eigene Aufgaben wie #27, fremde nur Feld · b) immer nur Feld · c) immer auch schließen/öffnen | **a**. Hält die Regeln von #27 für eigene Aufgaben; bei fremden Issues tut Tagwerk nicht mehr, als GitHub selbst beim Verschieben tut. Nachteil: zwei Verhaltensweisen. |
| KB4 | Spalten für Erinnerungslisten und lokale Aufgaben | a) „Offen / Erledigt“ · b) eigene Tagwerk-Spalten je Aufgabe (neues Modell, in Erinnerungen nicht sichtbar) · c) Spalten nach Frist, nur lesbar · d) kein Board für diese Quellen | **a** für Stufe 1. b ist die einzige Option mit echtem Kanban-Nutzen, kostet aber ein Datenmodell, Sicherung und Wiederherstellung und eine Antwort darauf, was „In Arbeit“ für „Planen“ bedeutet. |
| KB5 | Andere Auswahlfelder als „Status“ als Spalten (z. B. „Priority“)? | a) nein · b) ja, Auswahl im Board | **a**. Lesen wäre günstig (`fieldValuesSelection` liefert alle Auswahlwerte), aber `ProjectItemRecord` müsste alle Werte tragen und das Schreiben je Feld geprüft werden. |
| KB6 | „Done“-Spalte und archivierte Einträge | a) 20 neueste + „Weitere zeigen“, archivierte aus · b) alles · c) „Done“ auf einen Zeitraum begrenzen | **a**. |
| KB7 | Board-Stand auf dem Gerät speichern (offline nach Neustart)? | a) nein · b) ja | **a**. Beträfe den ganzen Projektfortschritt, nicht nur das Board; eigenes Thema. |
| KB8 | Ziehen und Ablegen | a) Stufe 2 · b) gleich · c) nie | **a**. Das Menü ist die barrierefreie Grundlage und muss ohnehin da sein. |
| KB9 | Reihenfolge in einer Spalte | a) Frist, dann neueste · b) Reihenfolge der GitHub-Abfrage | **a**. Dass die Abfrage die Handreihenfolge einer GitHub-Ansicht nicht liefert, ist eine Annahme und nicht geprüft. |
| KB10 | Optionsfarben von GitHub (`options { color }`) | a) nein · b) als Punkt neben dem Namen | **a**. Schmuck; kostet ein Feld im gespeicherten Katalog und ein Kontrastrisiko. |
| KB11 | Einstieg | E-a Zeile auf der Projektseite · E-b Umschalter · E-c zusätzlich Knopf in der Übersicht | **E-a**. |
| KB12 | Repositories und Projekte ohne „Status“: verschieben = schließen/öffnen? | a) nur lesen · b) für eigene Aufgaben · c) für alle Issues | **a** für Stufe 1. |

## Annahmen und Ungeprüftes

- **Annahme:** „Projektübersicht“ meint den Projektfortschritt von #332 (KB1).
- **Nicht geprüft:** Verhalten der Audits auf der Spaltenleiste; Zusammenspiel von `safeAreaInset` und `List` unter der Navigationsleiste; ob `TaskListModel.complete` für jede offene Karte einer Erinnerungsliste die Aufgabe in `items` findet.
- **Nicht geprüft:** dass GitHub eine Statusänderung am Item eines **fremden** Issues mit dem vorhandenen Token zulässt. Erwartet, weil die Mutation am Projekt hängt (`viewerCanUpdate`) und nicht am Issue; der Gerätetest in Task 7 belegt oder widerlegt es.
- Die Dauern für `ui-test-durations.txt` und die Aufwandsreihenfolge der Varianten sind Schätzungen.
- Nichts in diesem Plan ist gebaut oder ausgeführt worden.
