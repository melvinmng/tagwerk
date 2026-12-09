# Kanban-Board im Projektfortschritt (#355) – Implementation Plan

> **Stand 02.12.2026**, Code-Grundlage Branch `feature/project-kanban-board` (Worktree `kanban-board-355`) auf `c7ff835c` (Merge von #356). Pfade, Signaturen und Zeilennummern am Checkout nachgelesen, die GitHub-Fakten in der offiziellen Dokumentation geprüft (Abschnitt „Geprüfte GitHub-Fakten“). **Nichts gebaut, nichts getestet.**

> **For agentic workers:** Drei Stränge nacheinander auf diesem Branch, je Strang ein Agent. Task für Task mit TDD (Test zuerst, rot, umsetzen, grün), Schritte als Checkbox (`- [ ]`), **je Task ein Commit**. Ein Strang beginnt erst, wenn die Abnahmekriterien des vorherigen erfüllt sind.

**Mockups:** `docs/superpowers/mockups/2026-12-02-kanban-board-mockups.html`

## Entscheidungen (Eigentümer, 02.12.2026, verbindlich)

| Kürzel | Entschieden |
|---|---|
| Mockups | Einstieg **E-a**; **Variante C** mit C1, C2, C3, C4, C5; Q1, Q2; Z1, Z2, Z3, Z4 |
| KB1 | Board **je Projekt**. Anders als die Aufgabenübersicht zeigt es auch fremde und nicht zugewiesene Issues. |
| KB2 | Verschieben **ohne Rückfrage**, sofortige Anzeige, bei Fehler Rücknahme mit Meldung. |
| KB3 | Verschieben nach „Done“ **schließt das Issue direkt**, Verschieben aus „Done“ heraus **öffnet es wieder** – für eigene **und** fremde Issues. Das **setzt für Board-Verschiebungen die Regel von #27 außer Kraft** („schließen erst, wenn in allen schreibbaren Projekten Done“). Gilt nur, wenn das Spaltenfeld das Feld „Status“ ist. |
| KB4 | Erinnerungslisten und „Lokal“: „Offen \| Erledigt“ (Q1). |
| KB5 | „Alle Kästchen, die auch auf GitHub angezeigt werden“: Das Board **spiegelt die Board-Ansicht des Projekts** – deren Spaltenfeld (`verticalGroupByFields`; auch ein anderes Auswahlfeld oder eine Iteration) und die Felder, die ihre Karten zeigen (`fields`). Ohne Board-Ansicht: Feld „Status“ und die bisherigen Kartenfelder. Mehrere Board-Ansichten: die **erste nach Nummer** (eine Auswahl ist später möglich). |
| KB6 | 20 neueste geschlossene Karten je Spalte, „Weitere zeigen“; archivierte Einträge ausgeblendet. |
| KB7 | Der Stand des Projektfortschritts wird **auf dem Gerät gespeichert**; Board und Projektseiten funktionieren nach einem Neustart ohne Netz. Z2 gilt nur noch, wenn nie etwas gespeichert wurde. |
| KB8 | Ziehen einer Karte auf die Spaltenleiste ist in **Stufe 1** (folgt aus C3). Das Menü „Verschieben nach“ bleibt die barrierefreie Grundlage; bei Bedienungshilfen-Schriftgrößen (Leiste wird zur Auswahl) gibt es kein Ziehen. |
| KB9 | Reihenfolge in einer Spalte: **Frist, dann Priorität** (Feld „Priority“ des Projekts), **dann neueste zuerst**. |
| KB10 | Optionsfarben von GitHub werden übernommen: nur als **Punkt** neben Spaltennamen und Feldwerten, nie als farbiger Text. |
| KB11 | Einstieg E-a (Zeile „Board“ auf der Projektseite). |
| KB12 | Q2 wie gezeichnet: Repositories und Projekte ohne Spaltenfeld sind **nur lesbar**. |

Aus den Entscheidungen abgeleitet (nicht vom Eigentümer entschieden, im Plan festgelegt; Einwände vor Strang 1 klären):

- **A1 – Reihenfolge beim Schließen.** Nach „Done“: erst Issue schließen, dann Status schreiben. Aus „Done“: erst Status schreiben, dann Issue öffnen. Das weicht vom Beispiel in der Entscheidung ab („Status geschrieben, Schließen scheitert → Status zurück“), aus zwei Gründen: (1) Der wahrscheinlichste Fehler ist das fehlende Recht im Repository; scheitert das Schließen als **erster** Schritt, ist noch nichts geschrieben und nichts zurückzunehmen. (2) Es entsteht nie der Zwischenzustand „offen und Done“, den `GitHubTaskProvider.write` (#27) aus demselben Grund vermeidet (ein solches Issue verschwindet aus der Aufgabenliste, obwohl es offen ist). Die Rücknahme bei Teilfehlern steht in Regel 10.
- **A2 – Fehlt das Recht zum Schließen oder Öffnen,** wird die Karte **gar nicht** verschoben (keine Schreibanfrage), mit Meldung. Ein Status „Done“ an einem offenen Issue wäre das Gegenteil von KB3.
- **A3 – Ein Schreibweg für alle GitHub-Karten.** Auch eigene, in Tagwerk geladene Issues laufen über den neuen Board-Schreibweg und nicht mehr über `TaskListModel.setStatus` (dessen Regel KB3 außer Kraft setzt). Geschrieben wird nur das Feld **dieses** Projekts; der Status desselben Issues in anderen Projekten bleibt unberührt (anders als beim Erledigen in der Aufgabenliste, das „Done“ in allen schreibbaren Projekten setzt).
- **A4 – Wieder öffnen nur beim Verlassen von „Done“.** Ein geschlossenes Issue, das in einer anderen Spalte steht und in eine dritte verschoben wird, bleibt geschlossen. Ein offenes Issue, das schon in „Done“ steht, wird durch Verschieben nicht berührt, solange es „Done“ nicht verlässt.
- **A5 – Der Filter der GitHub-Ansicht wird nicht angewendet** (KB1: alle Issues des Projekts). Das Board kann deshalb mehr Karten zeigen als die Ansicht auf GitHub.

**Goal:**
- Jedes Projekt des Projektfortschritts (#332) hat ein Board. Ein GitHub-Projekt zeigt die Spalten und Kartenfelder seiner ersten Board-Ansicht (ohne Board-Ansicht: Feld „Status“); Erinnerungslisten, „Lokal“, Repositories und Projekte ohne Spaltenfeld zeigen „Offen | Erledigt“.
- Die Projektseite hat eine Zeile „Board“ mit der Verteilung auf die Spalten; sie öffnet das Board als eigene Seite (Variante C: Spaltenleiste und eine Spalte).
- Eine Karte lässt sich über das Menü, über VoiceOver-Aktionen und durch Ziehen auf die Spaltenleiste verschieben. Das schreibt das Spaltenfeld nach GitHub, auch für fremde und nicht zugewiesene Issues; ist das Spaltenfeld „Status“, schließt „Done“ das Issue und das Verlassen von „Done“ öffnet es. Bei Erinnerungen und lokalen Aufgaben erledigt bzw. öffnet das Verschieben die Aufgabe.
- Der geladene Stand der GitHub-Projekte und Repositories liegt auf dem Gerät; Projektübersicht, Projektseiten und Board zeigen ihn nach einem Neustart ohne Netz.
- Das Board besteht die Audits (Standardgröße, AX5/dunkel) und ist ohne Ziehen vollständig bedienbar.

**Nicht im Umfang:**
- Board über mehrere Projekte; Auswahl zwischen mehreren Board-Ansichten (es gilt die erste nach Nummer).
- Filter, ausgeblendete Spalten, Spaltenlimits, Zeilengruppierung (`groupByFields`) und Sortierung (`sortByFields`) der GitHub-Ansicht; die Handreihenfolge der Karten auf GitHub (KB9 legt die Reihenfolge fest).
- Umsortieren innerhalb einer Spalte; waagerechtes Wischen zwischen Spalten; Ziehen bei Bedienungshilfen-Schriftgrößen; Weiterrollen der Leiste während des Ziehens.
- Verschieben in die Spalte „Ohne …“ (Feldwert löschen) und in Spalten, die es im Feld nicht mehr gibt.
- Schreiben in Repository-Boards und in Projekten ohne Spaltenfeld (KB12); eigene Spalten für Erinnerungen und lokale Aufgaben (KB4).
- Feldtypen ohne Entsprechung bei Issues oder ohne lesbaren Wert: „Reviewers“, „Tracks“, „Tracked by“, Mehrfachauswahl. Sie erscheinen nicht auf der Karte. Label-Farben (frei wählbare Hex-Werte ohne dunkle Variante) werden nicht übernommen.
- Pull Requests und Entwürfe (Draft Issues) des Projekts; sie fehlen wie im Projektfortschritt von #332.
- Warteschlange für Schreibvorgänge ohne Netz.
- Aufnahme des gespeicherten Stands in die Datensicherung (bewusst ausgenommen, Begründung in Strang 1, Task 1).

**Architecture:**
- **`GitHubKit`:** `projectItems` liest je Item zusätzlich die Item-ID, alle Feldwerte der projekt-eigenen Feldtypen, die Issue-Angaben für Kartenfelder und die Rechte `viewerCanClose`/`viewerCanReopen`. Neu: `GitHubAPI.projectBoardConfig(projectID:)` (Felder mit Optionsfarben und Iterationen, Ansichten mit Layout, Spaltenfeld und sichtbaren Feldern, `viewerCanUpdate`) und `GitHubTaskProvider.moveProjectItem(_:)` (Feld schreiben, Issue schließen/öffnen, Rücknahme bei Teilfehlern). Kein neuer Scope: Die Anmeldung fordert `repo project offline_access` an (`DeviceFlowClient.scope`).
- **`TagwerkCore`, neu `ProjectBoard.swift`:** reine Regeln – Spalten aus dem Spaltenfeld, Reihenfolge (KB9), Ziele, Zustandswechsel (KB3), Rechteprüfung, sofortige Änderung der Fakten, Kartenfelder. Keine Texte, kein Netz.
- **App, Persistenz:** neues SwiftData-Modell `CachedProjectProgress` (je Projekt ein Datensatz: Fakten, Board-Layout, Zeitpunkt) hinter dem Protokoll `ProjectProgressCache`; `ProjectProgressStore` liest daraus beim ersten Zugriff und schreibt nach jedem Abruf und jeder gelungenen Verschiebung.
- **App, Quellen:** `ProjectProgressSources.facts` liefert das Board-Layout mit (kein eigener Abruf beim Öffnen des Boards); neue Closure `move`. Demo-Quelle für den UI-Testmodus mit festen Fehlerfällen.
- **App, Ansichten:** Navigationsziel `TasksDestination.projectBoard`, `ProjectBoardView` (Spaltenleiste bzw. Auswahl, Karten der gewählten Spalte), Zeile „Board“ in `ProjectProgressDetailView`.
- Keine neue Einstellung.

## Global Constraints

- **Arbeitsort:** nur der Worktree `/Users/melvin/.t3/worktrees/tagwerk/kanban-board-355`, Branch `feature/project-kanban-board`. Kein Push, kein Pull Request, keine Änderungen an Issues oder `TODO.md` (das macht die Hauptsitzung).
- **Strings:** Deutsch ist Quellsprache. Jeder neue Text steht in `app/Tagwerk/Localizable.xcstrings` und in `scripts/translations/en.json`. Prüfen mit `scripts/sync-strings.sh --check --no-build --derived-data <dir>` und `scripts/check-strings.py --require-english`. Namen von GitHub (Spalten, Felder, Optionen, Iterationen, Labels, Ansichten) werden **nicht** übersetzt (`Text(verbatim:)`).
- **Code:** Kommentare, Logs und Testnamen englisch. Neue Parameter öffentlicher Initialisierer haben Vorgabewerte (quellverträglich, Fixtures bleiben gültig).
- **Farben und Schrift:** Text nur in den vorhandenen Tönen (`.secondaryText`, `.orangeText`, siehe `Common/TextTones.swift`), keine festen Schriftgrößen, Tippziele mindestens 44 pt (`Common/MinimumTapTarget.swift`, `TouchTarget.swift`). Zustand nie nur über Farbe. Optionsfarben (KB10) nur als Punkt, nie als Textfarbe oder Texthintergrund.
- **Projektdatei:** `app/project.yml` (XcodeGen); `test-all.sh` ruft `xcodegen` selbst auf. Am Checkout prüfen, dass neue Dateien unter `Tagwerk/Projects` und `Tagwerk/Persistence` über die Ordner-Quelle aufgenommen werden.
- **Gemeinsame Dateien:** Alle drei Stränge ändern `Localizable.xcstrings`, `scripts/translations/en.json`, `Common/AccessibilityID.swift` und `TagwerkUITests/ui-test-durations.txt`. Deshalb laufen die Stränge **nacheinander**, nie parallel.
- **Commits:** Conventional Commits auf Englisch, ohne Hinweis auf KI, je Task einer.
- **Tests:** nach jedem Task `TAGWERK_SKIP_UI_TESTS=1 app/test-all.sh`; UI-Tests gezielt mit `TAGWERK_UI_ONLY="<Klasse oder Klasse/Test>" app/test-all.sh`; der volle Lauf `app/test-all.sh` einmal am Ende von Strang 2 und von Strang 3 (Regel „UI-Tests je Strang, nicht je Commit“). Höchstens drei Simulatoren gleichzeitig; selbst angelegte Simulatoren danach löschen.

## Geprüfte GitHub-Fakten (02.12.2026)

Quelle für die Typen ist das öffentliche Schema der Dokumentation, <https://docs.github.com/public/fpt/schema.docs.graphql> (am 02.12.2026 geladen und durchsucht), gegengelesen auf den Referenzseiten. Der Anker `docs.github.com/en/graphql/reference/objects#projectv2view` führt inzwischen auf eine Übersichtsseite; die Projekt-Typen stehen unter <https://docs.github.com/en/graphql/reference/projects>.

| Fakt | Beleg |
|---|---|
| `ProjectV2.views(first:after:orderBy:)` (Vorgabe `{field: POSITION, direction: ASC}`), `ProjectV2.view(number:)`, `ProjectV2.viewerCanUpdate` | Schema; <https://docs.github.com/en/graphql/reference/projects> |
| `ProjectV2View`: `id`, `number: Int!`, `name: String!`, `layout: ProjectV2ViewLayout!`, `filter: String`, `verticalGroupByFields` („The view's vertical-group-by field“), `groupByFields`, `fields` („The view's visible fields“), `sortByFields`; die drei Feld-Verbindungen sind `ProjectV2FieldConfigurationConnection`. `verticalGroupBy`, `groupBy`, `sortBy`, `visibleFields` sind veraltet. | wie oben |
| `ProjectV2ViewLayout`: `BOARD_LAYOUT`, `ROADMAP_LAYOUT`, `TABLE_LAYOUT` | wie oben |
| `ProjectV2FieldConfiguration` = `ProjectV2Field` \| `ProjectV2IterationField` \| `ProjectV2MultiSelectField` \| `ProjectV2SingleSelectField`; alle tragen über `ProjectV2FieldCommon` `id`, `name`, `dataType` | Schema |
| `ProjectV2FieldType`: `ASSIGNEES`, `CLOSED`, `CREATED`, `DATE`, `ISSUE_TYPE`, `ITERATION`, `LABELS`, `LINKED_PULL_REQUESTS`, `MILESTONE`, `MULTI_SELECT`, `NUMBER`, `PARENT_ISSUE`, `REPOSITORY`, `REVIEWERS`, `SINGLE_SELECT`, `SUB_ISSUES_PROGRESS`, `TEXT`, `TITLE`, `TRACKED_BY`, `TRACKS`, `UPDATED` | Schema |
| `ProjectV2SingleSelectField.options` → `ProjectV2SingleSelectFieldOption { id: String!, name, color: ProjectV2SingleSelectFieldOptionColor!, description }`; Farben `BLUE`, `GRAY`, `GREEN`, `ORANGE`, `PINK`, `PURPLE`, `RED`, `YELLOW` | Schema; Referenzseite |
| `ProjectV2IterationField.configuration` → `iterations` und `completedIterations`, je `ProjectV2IterationFieldIteration { id: String!, title, startDate: Date!, duration: Int! }` | Schema |
| Feldwerte eines Items (`ProjectV2ItemFieldValue`): u. a. `…SingleSelectValue { name, optionId, color }`, `…IterationValue { title, iterationId, startDate, duration }`, `…NumberValue { number }`, `…DateValue { date }`, `…TextValue { text }`; jeweils `field: ProjectV2FieldConfiguration!` | Schema |
| `updateProjectV2ItemFieldValue` nimmt `ProjectV2FieldValue { date, iterationId, multiSelectOptionIds, number, singleSelectOptionId, text }`; `Assignees`, `Labels`, `Milestone`, `Repository` lassen sich damit **nicht** ändern | Schema; <https://docs.github.com/en/issues/planning-and-tracking-with-projects/automating-your-project/using-the-api-to-manage-projects> |
| Scopes: `read:project` für Abfragen, `project` für Abfragen und Mutationen | dieselbe Seite |
| `closeIssue(input: CloseIssueInput!)` mit `issueId: ID!`, `stateReason: IssueClosedStateReason` (`COMPLETED`, `DUPLICATE`, `NOT_PLANNED`), Rückgabe `issue`; `reopenIssue(input: ReopenIssueInput!)` mit `issueId: ID!` | Schema; <https://docs.github.com/en/graphql/reference/issues> (dort `closeIssue` und `Closable` gelesen; `reopenIssue` nur im Schema belegt, die Seite war im Abruf gekürzt) |
| `Issue` implementiert `Closable` (`viewerCanClose: Boolean!`, `viewerCanReopen: Boolean!` – „can be closed/reopened by the viewer“) und `Updatable` (`viewerCanUpdate`); `Repository.viewerPermission: RepositoryPermission` (`ADMIN`, `MAINTAIN`, `MODERATE`, `READ`, `TRIAGE`, `WRITE`) | Schema |
| „Close, reopen, and assign all issues and pull requests“: ab Rolle Triage; Rolle Read darf nur selbst eröffnete Issues schließen | <https://docs.github.com/en/organizations/managing-user-access-to-your-organizations-repositories/managing-repository-roles/repository-roles-for-an-organization> |
| REST `PATCH /repos/{owner}/{repo}/issues/{issue_number}` (heutiger Weg von `GitHubWriter.updateIssue`): „Issue owners and users with push access or Triage role can edit an issue“; `state`: `open`/`closed`, `state_reason`: `completed`/`not_planned`/`duplicate`/`reopened` | <https://docs.github.com/en/rest/issues/issues#update-an-issue> |
| `Issue` hat `labels`, `milestone`, `issueType`, `parent`, `subIssuesSummary`, `closedByPullRequestsReferences` | Schema |

**Folgerungen für den Plan:**
- Die Rechteprüfung nutzt `Issue.viewerCanClose` und `Issue.viewerCanReopen` je Karte, nicht `Repository.viewerPermission`: Die beiden Felder beantworten genau die Frage (auch für selbst eröffnete Issues bei Rolle Read) und kosten keine zusätzliche Verbindung. `ProjectV2.viewerCanUpdate` entscheidet weiter, ob das Feld geschrieben werden darf.
- Geschlossen und geöffnet wird über die GraphQL-Mutationen `closeIssue`/`reopenIssue`: Sie brauchen nur die Node-ID des Issues, die `ProjectItemFact.id` schon trägt (der REST-Weg bräuchte Repository und Nummer).
- `ProjectV2View` hat **kein** Feld für ausgeblendete Spalten oder Spaltenlimits; das lässt sich nicht spiegeln.

**Nicht geprüft (nur am echten Projekt zu klären, Gerätetest in Strang 3):**
1. Ob `verticalGroupByFields` einer Board-Ansicht, deren Spaltenfeld nie geändert wurde, das Feld „Status“ liefert oder leer ist. Der Plan behandelt „leer“ wie „Status“.
2. Ob `ProjectV2View.fields` einer Board-Ansicht genau die Felder sind, die die Karten auf github.com zeigen (die Dokumentation sagt nur „visible fields“).
3. Was `closeIssue` auf ein schon geschlossenes und `reopenIssue` auf ein offenes Issue antwortet (Regel 10 fängt beide Fälle ab).
4. Ob `viewerCanClose` für ein fremdes Issue bei Rolle Triage `true` ist (erwartet nach der Rollentabelle; die Feldbeschreibung nennt keine Rolle).
5. Wie die eingebauten Projekt-Workflows („Item closed“, „Item reopened“, „Auto-close issue“) mit den eigenen Schreibschritten zusammenspielen: Sie können den Status nach dem Öffnen überschreiben. Deshalb lädt der Store nach jeder Verschiebung mit Zustandswechsel neu (Regel 11).
6. Die Kosten der erweiterten Abfragen im Rate-Limit. Schätzung nach der dokumentierten Zählweise (Anfragen je Verbindung / 100): `projectItems` rund 5 Punkte je Seite von 100 Items statt bisher rund 2, `projectBoardConfig` rund 1 Punkt.

## Befunde am Code (Pfade unter `app/`)

### Projektfortschritt (#332)

- `Tagwerk/Projects/ProjectProgressStore.swift`: `ProjectProgressSources` (Closures `catalog`, `facts`, `time`, `activity`); `ProjectProgressStore` mit `states: [String: LoadState]` (`.idle`, `.loading`, `.loaded`, `.failed(_, stale:)`), `load(_:force:)`, `maxAge` 5 Minuten. **Nur im Arbeitsspeicher**; `.loading` trägt keinen älteren Stand.
- `Tagwerk/Projects/ProjectProgressSources+Live.swift`: GitHub-Projekte über `gitHub.api.projectItems(projectID:)` (alle Issues, auch fremde, auch archivierte), Repositories über `repositoryIssues`; Erinnerungslisten und „Lokal“ werden auf dem Gerät gelesen. Die Projektliste (`catalog`) kommt für GitHub aus dem gespeicherten `GitHubCatalog` (offline in jedem Alter).
- `Packages/TagwerkCore/Sources/TagwerkCore/ProjectProgress.swift`: `ProjectItemFact` (`Sendable, Hashable, Identifiable`, **nicht** `Codable`) mit `status`, `state`, `due`, `assignees`, `url`, `taskKey`, `estimateMinutes`. Es fehlen Item-ID, Archiv-Kennzeichen, Priorität, Feldwerte, Rechte.
- `Tagwerk/Projects/ProjectProgressSources+Demo.swift`: Demo-Projekte des UI-Testmodus („Beispiel-Projekt“ mit t1–t10, „Privat & Haushalt“, „Studium“, „Lokal“).
- `Tagwerk/Tasks/TasksDestination.swift`, `Tagwerk/Tasks/TaskListView.swift:116–127`: Navigationsziele `.projectProgressOverview`, `.projectProgress(reference)`.

### GitHub lesen und schreiben

- `Packages/GitHubKit/Sources/GitHubKit/ProjectItems.swift`: Abfrage `ProjectsQuery.projectItems` liest je Knoten `isArchived`, `fieldValuesSelection` und `content` (`progressIssueSelection`), **nicht `id`**. `ProgressIssue.record(item:)` wertet nur „Status“, „Due date“ und die Schätzfelder aus.
- `ProjectsQuery.fieldValuesSelection` (`ProjectsQuery.swift`): `fieldValues(first: 20)` mit Datum, Einzelauswahl (`name`) und Zahl; wird auch von `assignedIssues` und `issueNode` genutzt. **Nicht ändern** (Kosten der Aufgabenliste); das Board bekommt eine eigene Auswahl.
- `ProjectsQuery.fieldsSelection`: `fields(first: 30)` mit `options { id name }`; steckt in `viewerProjects`, `assignedIssues` und `issueNode`. **Nicht ändern**; Farben, Iterationen und Ansichten liest die neue Abfrage `projectBoardConfig` je Projekt.
- `GitHubWriter` (`GitHubWriter.swift`): `updateMutation` (`updateProjectV2ItemFieldValue`), `clearMutation`, `FieldValue` (`date`, `singleSelectOptionId`, `number`), `updateIssue` (REST, `IssuePatch` mit `state`). `setField` löst Optionsnamen über `ProjectPlacement` auf und **kehrt still zurück**, wenn Feld oder Option fehlen.
- `GitHubTaskProvider.write` (`GitHubTaskProvider.swift`, ab `:370`): Regel von #27 – schließt, wenn alle schreibbaren Projekte „Done“ sind; öffnet nach dem Status („The status is written first, so a failure never leaves an open issue that is Done everywhere“). `taskError(_:)` bildet Fehler auf `TaskWriteError` ab.
- `GitHubMapping`: `statusField = "Status"`, `priorityField = "Priority"`, `dueField = "Due date"`, Schätzfelder, `isDone(_:)` (Vergleich mit „Done“ ohne Groß-/Kleinschreibung), `priority(fromOption:)` („P1“ … „P5“).
- `DeviceFlowClient.scope = "repo project offline_access"`.

### Persistenz und Sicherung

- `Tagwerk/Persistence/ModelContainerFactory.swift`: `schema` zählt alle Modelle auf; Container ohne Migrationsplan (ein zusätzliches Modell ist eine leichte Migration).
- `Tagwerk/Persistence/SwiftDataGitHubCatalogStore.swift`, `CachedGitHubIssue.swift`: Muster für einen Zwischenspeicher (JSON in `payload`, Schreiben in einem eigenen `ModelContext`, `clear()`).
- `Tagwerk/Backup/BackupCoverage.swift`: Jedes Modell des Schemas ist entweder in der Sicherung oder steht mit Begründung in `excluded`; ein Vollständigkeitstest (`TagwerkTests/BackupTests.swift`) erzwingt die Entscheidung. `CachedGitHubIssue`, `CachedGitHubCatalog`, `GitHubSyncState` sind ausgenommen.
- `Tagwerk/App/AppEnvironment.swift`: `:510–520` baut den `ProjectProgressStore`; `:524–525` und `:629–630` leeren beim Abmelden `cache` und `catalogStore`.

### Aktivitätsprotokoll, Aufgabenliste

- `Packages/TagwerkCore/Sources/TagwerkCore/TaskActivity.swift`: `TaskActivityKind` (`completed`, `reopened`, `statusChanged`, …), `TaskActivityEntry(kind:taskKey:title:from:to:projectKeys:occurredAt:)`. `TaskListModel.logActivity` (`Tagwerk/Tasks/TaskListModel.swift:541`) zeigt, wie die Einträge heute gebaut werden.
- `TaskListModel`: `reload(only:)` (`:146`), `complete(_:)` (`:243`), `reopen(_:)` (`:315`), `lastError` (`private(set)`).

### Tests und Audits

- `TagwerkUITests/ProjectProgressUITests.swift`: Basisklasse `ProjectProgressUITestCase` (`openOverview`, `openProject`, `row`, `scrollTo`), ab `:178` `auditProjectProgress(_:)`; aufgerufen aus `AccessibilityAuditUITests.testAuditProjectProgress` und `AccessibilityAuditLargeTextUITests` (AX5/dunkel, im PR-Satz).
- `TagwerkUITests/AuditAllowlist.swift:165–200`: Ausnahmen der Projektseiten. Neue Ausnahmen nur mit Beleg aus einem Sammel-Lauf (`TEST_RUNNER_AUDIT_COLLECT_FILE`), nie vorsorglich.
- `TagwerkUITests/ui-test-durations.txt`: `ProjectProgressUITests 483`, `ProjectProgressPageUITests 482` (965 s für 14 Tests, rund 69 s je Test), `AccessibilityAuditUITests 873`, `AccessibilityAuditLargeTextUITests 775`.

## Regeln

1. **Board je Projekt** (KB1). Ein Board gehört zu einer `ProjectProgressReference` und zeigt alle Issues des Projekts, auch fremde und nicht zugewiesene.
2. **Welche Ansicht** (KB5). Für ein GitHub-Projekt gilt die Board-Ansicht (`layout == BOARD_LAYOUT`) mit der **kleinsten Nummer**. Ihr Spaltenfeld ist das erste Feld aus `verticalGroupByFields`, sofern es eine Einzelauswahl oder eine Iteration ist; fehlt es, gilt das Feld „Status“. Ohne Board-Ansicht: Feld „Status“ und die bisherigen Kartenfelder (Zugewiesene, Frist, Schätzung). Hat das Projekt weder ein nutzbares Spaltenfeld noch „Status“, gilt Regel 4.
3. **Layout „Feld“.** Spalten sind die Optionen des Spaltenfelds in der Reihenfolge von GitHub, auch leere; bei einer Iteration die Einträge aus `iterations` (laufende und geplante) in ihrer Reihenfolge. Davor steht „Ohne <Feldname>“, **nur wenn** es Karten ohne Wert gibt. Karten, deren Wert keiner Spalte entspricht (gelöschte Option, abgeschlossene Iteration, veralteter Stand), bekommen am Ende eine eigene Spalte mit dem Namen des Werts. „Ohne …“ und solche Spalten sind kein Ziel.
4. **Layout „Erledigung“** (KB4, KB12) gilt für Erinnerungslisten, „Lokal“, Repositories und GitHub-Projekte ohne Spaltenfeld. Spalten: „Offen“ (`state == .open`) und „Erledigt“ (`.completed`). `.closedNotPlanned` erscheint hier nicht; ein Satz unter dem Board nennt die Anzahl.
5. **Geschlossene Issues im Layout „Feld“** stehen wie auf GitHub in der Spalte ihres Werts und tragen einen Haken (auch „nicht geplant“). **Archivierte Items** fehlen auf dem Board (KB6); für die Zahlen des Projektfortschritts zählen sie weiter.
6. **Reihenfolge in einer Spalte** (KB9). Erst die offenen Karten: Frist aufsteigend (ohne Frist danach), dann Priorität (wichtigste zuerst, ohne Priorität danach), dann Anlagedatum absteigend (ohne Datum danach), zuletzt Titel. Danach die geschlossenen: Schlussdatum absteigend, ohne Datum zuletzt. Priorität ist bei GitHub die Stelle der Option im Feld „Priority“ des Projekts (erste Option = wichtigste; ohne Feld der Rang aus `GitHubMapping.priority(fromOption:)`), bei Erinnerungen die EventKit-Priorität (1 = höchste, 0 = keine), bei lokalen Aufgaben `Priority.rawValue`.
7. **Begrenzung** (KB6). Von den geschlossenen Karten einer Spalte werden 20 gezeigt (`ProjectBoardRules.closedPageSize`), „Weitere zeigen“ jeweils 20 mehr. Offene Karten werden nie gekürzt. Die Anzahl in der Leiste ist die volle Anzahl.
8. **Verschiebbar** ist eine Karte, wenn
   - Layout „Feld“: das Projekt schreibbar ist (`viewerCanUpdate`), die Karte eine Item-ID hat und der Stand frisch geladen ist (Zustand `.loaded`; nicht während eines Abrufs und nicht mit veraltetem Stand ohne Verbindung, Z1);
   - Erinnerungsliste oder „Lokal“: immer (kein Netz nötig);
   - Repository oder GitHub-Projekt ohne Spaltenfeld: nie (KB12).

   Ziele sind alle Spalten außer der aktuellen und außer den Spalten ohne Ziel aus Regel 3.
9. **Zustandswechsel** (KB3) gibt es nur, wenn das Spaltenfeld „Status“ heißt (`GitHubMapping.statusField`):
   - Ziel ist die Option „Done“ (`isDone`) und das Issue ist offen → **schließen** (`stateReason: COMPLETED`).
   - Die Karte verlässt „Done“ und das Issue ist geschlossen (erledigt oder nicht geplant) → **öffnen**.
   - Sonst nur das Feld.

   Das gilt für eigene und fremde Issues und **ersetzt für Verschiebungen auf dem Board die Regel von #27**; in der Aufgabenliste und im Editor gilt #27 unverändert. Fehlt das Recht (`canClose` bzw. `canReopen` der Karte ist falsch), wird **nichts** geschrieben und die Meldung nennt das Repository (A2). Bei jedem anderen Spaltenfeld (z. B. „Priority“, Iteration) schreibt das Verschieben nur das Feld über dieselbe Mutation (`singleSelectOptionId` bzw. `iterationId`).
10. **Reihenfolge der Schreibschritte und Rücknahme** (A1):

    | Fall | Schritt 1 | Schritt 2 | Schritt 2 scheitert | Rücknahme scheitert auch |
    |---|---|---|---|---|
    | nur Feld | Feld schreiben | – | – | – |
    | nach „Done“ | `closeIssue` | Feld auf „Done“ | `reopenIssue`; Fehler melden | Meldung „geschlossen, steht aber noch in …“; Projekt neu laden |
    | aus „Done“ | Feld auf das Ziel | `reopenIssue` | Feld zurück auf den vorherigen Wert; Fehler melden | Meldung „steht in …, ist aber noch geschlossen“; Projekt neu laden |

    Scheitert Schritt 1, ist nichts geschrieben. Antwortet GitHub auf `closeIssue`/`reopenIssue` mit einem GraphQL-Fehler (kein Netzfehler), liest der Schreibweg den Zustand des Issues nach (`node(id:) { ... on Issue { state } }`); hat es den Zielzustand schon (ein Workflow oder eine andere Person war schneller), gilt der Schritt als gelungen.
11. **Sofortige Anzeige** (KB2). Die Karte wechselt die Spalte (und bei Regel 9 den Haken), bevor die Antwort da ist, trägt bis dahin eine Fortschrittsanzeige und ist für weitere Verschiebungen gesperrt. Scheitert das Schreiben, kehrt **nur diese Karte** auf ihren vorherigen Stand zurück und ein Hinweis nennt den Grund. Nach Erfolg ohne Zustandswechsel wird nicht neu geladen (ein Projekt kostet eine Abfrage je 100 Items); nach einem Zustandswechsel lädt der Store das Projekt neu, weil Workflows des Projekts den Status ändern können. Der geänderte Stand wird sofort auf dem Gerät gespeichert.
12. **Folgen außerhalb des Boards.** Jede gelungene Verschiebung im Layout „Feld“ mit Spaltenfeld „Status“ schreibt einen Protokolleintrag `.statusChanged` (`projectKeys: [reference.key]`), ein Zustandswechsel zusätzlich `.completed` bzw. `.reopened` (Aufbau wie `TaskListModel.logActivity`). Ist das Issue dem angemeldeten Konto zugewiesen, lädt die Aufgabenliste die GitHub-Aufgaben neu (`taskList.reload(only: [.github])`), ohne dass das Board darauf wartet.
13. **Schreibweg im Layout „Erledigung“** (Erinnerung, lokal): nach „Erledigt“ über `TaskListModel.complete(_:)`, nach „Offen“ über `provider.task(id:)` und `TaskListModel.reopen(_:)` (Muster: `Search/SearchSheet.swift:244`).
14. **Kartenfelder** (KB5). Die Karte zeigt die sichtbaren Felder der Ansicht in deren Reihenfolge, ohne Titel und ohne das Spaltenfeld:

    | Feldtyp (`dataType`) | Anzeige | Quelle |
    |---|---|---|
    | `ASSIGNEES` | Namen in der zweiten Zeile (höchstens zwei, dann „+1“; ohne: „nicht zugewiesen“) | `assignees` |
    | `REPOSITORY` | „owner/name“ in der zweiten Zeile | `repository` |
    | `LABELS` | je Label eine Marke (Text, ohne Farbe) | `labels` |
    | `MILESTONE`, `ISSUE_TYPE` | „Feldname: Wert“ | `milestone`, `issueType` |
    | `PARENT_ISSUE` | „Feldname: #12 Titel“ | `parent` |
    | `SUB_ISSUES_PROGRESS` | „Feldname: 3 von 5“ | `subIssues` |
    | `LINKED_PULL_REQUESTS` | „Feldname: #41, #44“ | `linkedPullRequests` |
    | `SINGLE_SELECT` | Farbpunkt und „Feldname: Option“ | `values` |
    | `ITERATION` | „Feldname: Titel“ | `values` |
    | `NUMBER`, `TEXT` | „Feldname: Wert“ (Zahl in der Schreibweise des Geräts) | `values` |
    | `DATE` | „Feldname: 12. Dez.“ | `values` |
    | Feld „Due date“ | wie bisher „Frist 12. Dez.“, überfällig in Orange **mit** Text | `due` |
    | Felder „Estimate (h)“, „Estimate (MDs)“ | wie bisher „4 h“ in der zweiten Zeile | `estimateMinutes` |
    | `TITLE`, `REVIEWERS`, `TRACKS`, `TRACKED_BY`, `MULTI_SELECT`, `CREATED`, `UPDATED`, `CLOSED` | nicht gezeigt | – |

    Felder ohne Wert entfallen auf der Karte. Unabhängig von der Ansicht bleiben die Nummer, der Haken geschlossener Karten, die Frist (Nachtrag 03.12.2026: die Karten sind nach Frist sortiert, also muss sie sichtbar sein) und die Marken „Blockiert“ und „blockiert n andere“ (Zustand, kein Feld). Im Layout „Erledigung“ und ohne Board-Ansicht gelten die bisherigen Felder: Zugewiesene (nur GitHub), Frist, Schätzung.
15. **Farben** (KB10). Die acht Farbnamen von GitHub werden auf Systemfarben abgebildet, die ihre dunkle Variante selbst mitbringen: `GRAY` → `systemGray`, `BLUE` → `systemBlue`, `GREEN` → `systemGreen`, `YELLOW` → `systemYellow`, `ORANGE` → `systemOrange`, `RED` → `systemRed`, `PINK` → `systemPink`, `PURPLE` → `systemPurple`. Gezeigt wird ein gefüllter Kreis (Größe an die Schrift gebunden, `@ScaledMetric`) vor dem Spaltennamen in der Leiste und vor dem Wert einer Einzelauswahl auf der Karte; er ist für Bedienungshilfen ausgeblendet (der Name steht daneben). Kein farbiger Text, kein farbiger Hintergrund hinter Text. Die Auswahl „Spalte“ bei großer Schrift (C4) und das Menü „Verschieben nach“ zeigen keine Punkte. Unbekannte Farbnamen und Iterationen haben keinen Punkt.
16. **Tippen auf eine Karte:** in `taskList.items` vorhanden → Editor (`AppTaskEditorSheet`, `App/EntrySheets.swift:7`, Aufruf wie `SearchSheet.swift:83`); erledigte Karte (auch ein erledigtes GitHub-Issue) oder Karte ohne Link → die Quelle liefert die Aufgabe, der Editor öffnet (dort steht „Auf GitHub öffnen“); lässt sie sich nicht lesen (offline, verschwunden), öffnet der Link; sonst mit `url` → Link; sonst keine Aktion. Die Entscheidung steht in `ProjectBoardOpening`.
17. **Ziehen** (KB8, C3). Eine verschiebbare Karte lässt sich auf einen Eintrag der Spaltenleiste ziehen; der Eintrag unter dem Finger ist umrandet, wenn er ein Ziel ist. Ablegen löst dieselbe Verschiebung aus wie das Menü (Regeln 9–12). Kein Ziehen, wenn die Leiste eine Auswahl ist (`dynamicTypeSize.isAccessibilitySize`), wenn die Karte nicht verschiebbar ist oder gerade geschrieben wird. Die Leiste rollt beim Ziehen nicht weiter; für Ziele außerhalb des sichtbaren Teils bleibt das Menü.
18. **Gespeicherter Stand** (KB7). Gespeichert werden je GitHub-Projekt und Repository die Fakten, das Board-Layout, das Kürzungs-Kennzeichen und der Zeitpunkt des Abrufs. Erinnerungslisten und „Lokal“ werden nicht gespeichert (sie werden ohnehin auf dem Gerät gelesen). Der gespeicherte Stand wird wie ein älterer Stand behandelt: Er ist sofort sichtbar, ein Abruf läuft, wenn er älter als 5 Minuten ist, und scheitert der Abruf, bleibt er mit Hinweis und Zeitpunkt stehen (Z1). Beim Abmelden von GitHub wird er gelöscht; Einträge von Projekten, die nicht mehr in der Projektliste stehen, werden beim Laden der Liste entfernt. Im UI-Testmodus gibt es keinen gespeicherten Stand.

## Texte

Neue Schlüssel (Deutsch → Englisch). Vor dem Anlegen im Katalog suchen, ob es den Schlüssel schon gibt (`"Offen"`, `"Erledigt"`, `"Weitere zeigen"`, `"Auf GitHub öffnen"`, `"Erneut laden"`, die Marken aus `ProjectProgressTexts.itemDetail` gibt es im Code).

| Deutsch | Englisch | Ort |
|---|---|---|
| `Board` | `Board` | Zeile der Projektseite, Titel der Seite |
| `Spalte` | `Column` | Auswahl bei großer Schrift (C4) |
| `Ohne %@` | `No %@` | Spaltenname für Karten ohne Wert; `%@` ist der Feldname („Ohne Status“) |
| `%lld Karte(n)` (Plural: „%lld Karte“ / „%lld Karten“) | `%lld card` / `%lld cards` | VoiceOver-Wert eines Leisteneintrags |
| `Verschieben nach` | `Move to` | Menütitel |
| `Verschieben …` | `Move …` | Knopf bei großer Schrift, Beschriftung von „•••“ |
| `Nach „%@“ verschieben` | `Move to “%@”` | VoiceOver-Aktion |
| `Nach „%@“ verschoben` | `Moved to “%@”` | VoiceOver-Ansage |
| `Nach „%@“ verschoben, Issue geschlossen` | `Moved to “%@”, issue closed` | VoiceOver-Ansage (Regel 9) |
| `Nach „%@“ verschoben, Issue wieder geöffnet` | `Moved to “%@”, issue reopened` | VoiceOver-Ansage (Regel 9) |
| `Spalte %@` | `Column %@` | Ende der VoiceOver-Beschriftung einer Karte |
| `nicht zugewiesen` | `unassigned` | Kartenzeile |
| `%lld von %lld` | `%lld of %lld` | Fortschritt der Unter-Issues |
| `Keine Karten in „%@“` | `No cards in “%@”` | leere Spalte (Z3) |
| `Ziehe eine Karte auf die Spalte oder wähle „Verschieben nach“.` | `Drag a card onto the column or choose “Move to”.` | leere Spalte, verschiebbar, Leiste sichtbar (Z3) |
| `Wähle bei einer Karte „Verschieben nach“, um sie hierher zu legen.` | `Choose “Move to” on a card to put it here.` | leere Spalte, verschiebbar, große Schrift |
| `Spalten und Felder wie in der Ansicht „%@“ auf GitHub.` | `Columns and fields as in the view “%@” on GitHub.` | Fußnote, wenn eine Board-Ansicht gespiegelt wird |
| `Dieses Projekt hat kein Feld „Status“. Das Board zeigt offene und erledigte Issues.` | `This project has no “Status” field. The board shows open and completed issues.` | Hinweis (Q2) |
| `Ein Repository hat keinen Status. Das Board zeigt offene und erledigte Issues.` | `A repository has no status. The board shows open and completed issues.` | Hinweis (Q2) |
| `%lld nicht geplante(s) Issue(s) ausgeblendet` (Plural) | `%lld issue closed as not planned is hidden` / `%lld issues closed as not planned are hidden` | Hinweis, Layout „Erledigung“ |
| `Nur lesbar: In diesem Projekt darfst du keine Einträge ändern.` | `Read-only: you may not change items in this project.` | Hinweis (Z4) |
| `Verschieben geht erst wieder mit Verbindung.` | `Moving works again once you are connected.` | Zusatz zum Offline-Hinweis (Z1) |
| `Board nicht geladen` | `Board not loaded` | Titel ohne Stand (Z2) |
| `Keine Verbindung. Dieses Projekt wurde auf diesem Gerät noch nicht geladen.` | `No connection. This project has not been loaded on this device yet.` | Text ohne Stand (Z2) |
| `Verschieben nicht möglich` | `Could not move the card` | Titel des Hinweises |
| `Keine Verbindung. Die Karte wurde nicht verschoben.` | `No connection. The card was not moved.` | Hinweis |
| `Die Karte wurde nicht verschoben.` | `The card was not moved.` | Hinweis ohne genaueren Grund (ein Text von GitHub wird angehängt) |
| `Zum Schließen dieses Issues fehlt dir das Recht im Repository „%@“. Die Karte wurde nicht verschoben.` | `You lack the permission to close this issue in the repository “%@”. The card was not moved.` | Hinweis (A2) |
| `Zum Öffnen dieses Issues fehlt dir das Recht im Repository „%@“. Die Karte wurde nicht verschoben.` | `You lack the permission to reopen this issue in the repository “%@”. The card was not moved.` | Hinweis (A2) |
| `Das Issue ist geschlossen, steht aber noch in „%@“. Bitte prüfe es auf GitHub.` | `The issue is closed but still sits in “%@”. Please check it on GitHub.` | Hinweis, Rücknahme gescheitert (Regel 10) |
| `Das Issue steht in „%@“, ist aber noch geschlossen. Bitte prüfe es auf GitHub.` | `The issue sits in “%@” but is still closed. Please check it on GitHub.` | Hinweis, Rücknahme gescheitert (Regel 10) |

Der Untertitel der Zeile „Board“ („Ready 2 · In progress 1 · Done 4“) und die Feldzeilen der Karte („Priority: P1“) sind aus Namen und Werten zusammengesetzt und brauchen keinen eigenen Schlüssel. Die Pluralform in `en.json` folgt dem Muster der vorhandenen Einträge (Objekt mit `one`/`other`, siehe `"%lld Aufgabe(n) ohne Uhrzeit · %@"`). Die Typografie (Anführungszeichen, Auslassungspunkte, geschützte Leerzeichen) folgt den vorhandenen Einträgen; die nächtlichen Tests prüfen schmale Leerzeichen per Muster.

## Datenmodell

### `TagwerkCore/ProjectProgress.swift`

`ProjectItemFact` wird `Codable` (ebenso `ProjectItemState`, schon vorhanden) und bekommt Felder mit Vorgabewert am Ende des Initialisierers:

| Feld | Typ | Bedeutung |
|---|---|---|
| `projectItemID` | `String? = nil` | Node-ID des Items im GitHub-Projekt; nötig, um ein Feld zu schreiben |
| `isArchived` | `Bool = false` | archiviert: nicht auf dem Board, zählt im Fortschritt weiter |
| `priorityRank` | `Int? = nil` | Rang der Priorität, kleiner = wichtiger (Regel 6) |
| `values` | `[ProjectCardValue] = []` | Werte der projekt-eigenen Felder (Einzelauswahl, Iteration, Zahl, Datum, Text) |
| `repository` | `String? = nil` | „owner/name“ |
| `labels` | `[String] = []` | Label-Namen |
| `milestone`, `issueType` | `String? = nil` | Titel des Meilensteins, Name des Issue-Typs |
| `parent` | `ProjectIssueLink? = nil` | übergeordnetes Issue (`number`, `title`) |
| `subIssues` | `ProjectSubIssueProgress? = nil` | `total`, `completed`; `nil` ohne Unter-Issues |
| `linkedPullRequests` | `[Int] = []` | Nummern der verknüpften Pull Requests |
| `canClose`, `canReopen` | `Bool = false` | `viewerCanClose`, `viewerCanReopen` des Issues |

```swift
/// The named colours GitHub offers for the options of a single-select field.
public enum ProjectOptionColor: String, Sendable, Hashable, Codable, CaseIterable {
    case gray, blue, green, yellow, orange, red, pink, purple
}

/// The value of one project field of an item. Fields that live on the issue (labels, assignees, milestone) are properties of the fact.
public struct ProjectCardValue: Sendable, Hashable, Codable {
    public enum Content: Sendable, Hashable, Codable {
        case option(id: String, name: String, color: ProjectOptionColor?)
        case iteration(id: String, title: String)
        case number(Double)
        case date(DueDate)
        case text(String)
    }
    /// Node ID of the project field.
    public var fieldID: String
    public var content: Content
}
```

`status` bleibt (der Fortschritt von #332 rechnet damit); `moving` hält es mit `values` gleich, wenn das Spaltenfeld „Status“ ist.

### `TagwerkCore/ProjectBoard.swift` (neu)

```swift
/// How the board of a project is laid out: its columns, the fields its cards show and whether cards may be moved.
public struct ProjectBoardLayout: Sendable, Hashable, Codable {
    public enum Kind: Sendable, Hashable, Codable {
        /// The options of a single-select field or the iterations of an iteration field, in the order of the source.
        case field(ProjectBoardColumnField)
        /// Open and completed: every source without a column field.
        case completion
    }
    public var kind: Kind
    /// The source takes moves at all (writable project, reminders, local tasks).
    public var canMove: Bool
    /// The fields a card shows, in the order of the view.
    public var cardFields: [ProjectBoardCardField]
    /// Name of the GitHub view the board mirrors; nil for the fallback layouts.
    public var viewName: String?
}

public struct ProjectBoardColumnField: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable { case singleSelect, iteration }
    public var id: String
    public var name: String
    public var kind: Kind
    /// The column field is the Status field: moving into and out of "Done" closes and reopens the issue.
    public var isStatus: Bool
    public var options: [ProjectBoardOption]
}

public struct ProjectBoardOption: Sendable, Hashable, Codable {
    public var id: String
    public var name: String
    public var color: ProjectOptionColor?
}

public struct ProjectBoardCardField: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case assignees, repository, labels, milestone, issueType, parentIssue, subIssuesProgress, linkedPullRequests, due, estimate
        /// A field of the project whose value is looked up in ProjectItemFact.values by fieldID.
        case value
    }
    public var kind: Kind
    public var name: String
    public var fieldID: String?
}

public struct ProjectBoardColumn: Sendable, Hashable, Identifiable {
    public enum Key: Sendable, Hashable {
        case noValue
        case option(id: String)
        /// A value that is no column of the field any more; the associated value is its name.
        case unknown(String)
        case open
        case done
    }
    public var key: Key
    /// Name as the source spells it; nil for noValue, open and done (the app localises those).
    public var name: String?
    public var color: ProjectOptionColor?
    public var isTarget: Bool
    public var open: [ProjectItemFact]
    public var closed: [ProjectItemFact]
    public var count: Int { open.count + closed.count }
    /// "noValue", "option:<id>", "unknown:<name>", "open" or "done".
    public var id: String
}

/// One move of a card, checked and ready to be written.
public struct ProjectBoardMove: Sendable, Hashable {
    public enum StateChange: Sendable, Hashable { case close, reopen }
    public var fact: ProjectItemFact
    public var from: ProjectBoardColumn.Key
    public var to: ProjectBoardColumn.Key
    public var stateChange: StateChange?
}

public enum ProjectBoardMoveDenial: Error, Sendable, Hashable {
    case readOnly, noItem, notATarget, cannotClose, cannotReopen
}

public enum ProjectBoardRules {
    public static let closedPageSize = 20
    public static let doneName = "Done"
    public static func isDone(_ name: String?) -> Bool
    public static func columns(facts: [ProjectItemFact], layout: ProjectBoardLayout) -> [ProjectBoardColumn]
    /// The column of an item; nil for an item that is not on the board (archived, or not planned in the completion layout).
    public static func key(of fact: ProjectItemFact, layout: ProjectBoardLayout) -> ProjectBoardColumn.Key?
    public static func targets(for fact: ProjectItemFact, in columns: [ProjectBoardColumn], layout: ProjectBoardLayout) -> [ProjectBoardColumn.Key]
    /// Checks a move and decides whether it closes or reopens the issue (rule 9). Throws ProjectBoardMoveDenial.
    public static func move(_ fact: ProjectItemFact, to key: ProjectBoardColumn.Key, layout: ProjectBoardLayout) throws -> ProjectBoardMove
    /// The facts as they stand once the move is written (shown before the source answers).
    public static func applying(_ move: ProjectBoardMove, to facts: [ProjectItemFact], layout: ProjectBoardLayout, now: Date) -> [ProjectItemFact]
    public static func hiddenNotPlanned(facts: [ProjectItemFact], layout: ProjectBoardLayout) -> Int
}
```

`applying`: `.option(id)` ersetzt bzw. ergänzt den Wert des Spaltenfelds in `values` (Einzelauswahl mit Name und Farbe der Option, Iteration mit Titel) und setzt bei `isStatus` auch `status`; `.close` setzt `state = .completed`, `closedAt = now`; `.reopen` setzt `state = .open`, `closedAt = nil`; `.done`/`.open` (Layout „Erledigung“) setzen Zustand und Datum entsprechend.

### `GitHubKit`

- `ProjectItemRecord`: neu `itemID: String?`, `priority: String?` (Optionsname des Felds „Priority“), `priorityOptionID: String?`, `fieldValues: [ProjectItemFieldRecord]` (`fieldID`, `fieldName`, Inhalt wie `ProjectCardValue.Content`, Farbe als Rohtext von GitHub), `labels`, `milestone`, `issueType`, `parentNumber`/`parentTitle`, `subIssuesTotal`/`subIssuesCompleted`, `linkedPullRequests`, `viewerCanClose`, `viewerCanReopen` – alle mit Vorgabewert.
- `ProjectsQuery.projectItems`: `nodes { id isArchived \(boardFieldValuesSelection) content { … } }`. Neue Auswahl nur für diese Abfrage:

```graphql
fieldValues(first: 50) { nodes {
  ... on ProjectV2ItemFieldDateValue { date field { ... on ProjectV2FieldCommon { id name } } }
  ... on ProjectV2ItemFieldSingleSelectValue { name optionId color field { ... on ProjectV2FieldCommon { id name } } }
  ... on ProjectV2ItemFieldNumberValue { number field { ... on ProjectV2FieldCommon { id name } } }
  ... on ProjectV2ItemFieldTextValue { text field { ... on ProjectV2FieldCommon { id name } } }
  ... on ProjectV2ItemFieldIterationValue { title iterationId field { ... on ProjectV2FieldCommon { id name } } }
} }
```

  `progressIssueSelection` bekommt `viewerCanClose viewerCanReopen labels(first: 10) { nodes { name } } milestone { title } issueType { name } parent { number title } subIssuesSummary { total completed } closedByPullRequestsReferences(first: 5) { nodes { number } }`. `ProgressItem` bekommt `let id: String?` (optional, damit handgeschriebene Fixtures ohne `id` weiter dekodieren); alle neuen Felder von `ProgressIssue` sind optional. Labels, Zugewiesene, Meilenstein, Repository und verknüpfte Pull Requests kommen bewusst vom Issue und nicht aus `fieldValues`: Verbindungen innerhalb von `fieldValues` würden die Kosten der Abfrage vervielfachen (Schätzung: rund 90 statt 5 Punkte je Seite).
- Neu `ProjectBoardConfig` (`Sendable, Equatable`) und `GitHubAPI.projectBoardConfig(projectID:) async throws -> ProjectBoardConfig`:

```graphql
query($id: ID!) { node(id: $id) { ... on ProjectV2 {
  viewerCanUpdate
  fields(first: 50) { nodes {
    ... on ProjectV2FieldCommon { id name dataType }
    ... on ProjectV2SingleSelectField { options { id name color } }
    ... on ProjectV2IterationField { configuration { iterations { id title } completedIterations { id title } } }
  } }
  views(first: 20) { nodes {
    id number name layout
    verticalGroupByFields(first: 1) { nodes { ... on ProjectV2FieldCommon { id name dataType } } }
    fields(first: 50) { nodes { ... on ProjectV2FieldCommon { id name dataType } } }
  } }
} } }
```

```swift
public struct ProjectBoardConfig: Sendable, Equatable {
    public struct Option: Sendable, Equatable { public let id: String; public let name: String; public let color: String? }
    public struct Field: Sendable, Equatable {
        public let id: String
        public let name: String
        /// ProjectV2FieldType as GitHub spells it, e.g. "SINGLE_SELECT".
        public let dataType: String
        /// Options of a single-select field or the open iterations of an iteration field, in the order of GitHub.
        public let options: [Option]
    }
    public struct View: Sendable, Equatable {
        public let number: Int
        public let name: String
        /// ProjectV2ViewLayout as GitHub spells it.
        public let layout: String
        public let columnFieldID: String?
        public let fieldIDs: [String]
    }
    public let canWrite: Bool
    public let fields: [Field]
    public let views: [View]
    /// The board view with the lowest number, or nil.
    public var boardView: View? { get }
}
```

  Grenzen: höchstens 50 Felder (das Limit von GitHub je Projekt) und 20 Ansichten je Projekt; eine Board-Ansicht jenseits der zwanzigsten wird nicht gefunden.
- `GitHubWriter`: `FieldValue` bekommt `case iteration(String)` (kodiert als `iterationId`); neu `setFieldValue(projectID:itemID:fieldID:value:)` und `clearFieldValue(projectID:itemID:fieldID:)` (ohne `ProjectPlacement`, mit IDs), `closeIssue(id:)`, `reopenIssue(id:)`, `issueIsOpen(id:) -> Bool?`:

```graphql
mutation($id: ID!) { closeIssue(input: {issueId: $id, stateReason: COMPLETED}) { issue { id } } }
mutation($id: ID!) { reopenIssue(input: {issueId: $id}) { issue { id } } }
query($id: ID!) { node(id: $id) { ... on Issue { state } } }
```

- `GitHubTaskProvider`, neu:

```swift
/// One move of a card on the board of a project (#355): the column field of the item and, for the Status field, the state of the issue.
public struct ProjectItemMove: Sendable, Equatable {
    public enum Value: Sendable, Equatable { case singleSelectOption(String), iteration(String) }
    public let projectID: String
    public let itemID: String
    public let issueID: String
    public let fieldID: String
    public let value: Value
    /// The value before the move, to take a half-written move back; nil when the item had none.
    public let previous: Value?
    /// .close or .reopen; nil writes the field only.
    public let stateChange: IssueStateChange?
}

/// A move that was written half and could not be taken back.
public enum ProjectItemMoveError: Error, Equatable {
    case closedButNotMoved
    case movedButStillClosed
}

/// Writes the move in the order of rule 10 of the plan and takes a half-written move back. This deliberately does not follow the
/// rule of apply(_:to:expectedVersion:) ("close only when Done in every writable project"): a move on the board closes and reopens
/// directly. Throws TaskWriteError, or ProjectItemMoveError when the rollback failed as well.
public func moveProjectItem(_ move: ProjectItemMove) async throws
```

### App

- `ProjectFactsLoad` (`ProjectProgressStore.swift`): wird `Codable`, neu `layout: ProjectBoardLayout = ProjectBoardLayout(kind: .completion, canMove: false, cardFields: [], viewName: nil)`.
- `ProjectProgressStore.LoadState`: `.loading` wird `.loading(stale: ProjectFactsLoad?)`; `load` liefert auch dafür den älteren Stand.
- Neu `ProjectProgressCache` (Protokoll, `@MainActor`): `load(key:) -> ProjectFactsLoad?`, `store(_:key:)`, `remove(key:)`, `keys() -> Set<String>`, `clear()`. Umsetzungen: `SwiftDataProjectProgressCache` (`Tagwerk/Persistence`) und eine im Arbeitsspeicher für Tests (`TagwerkTests/Fakes`).
- Neu `@Model final class CachedProjectProgress`: `@Attribute(.unique) var key: String`, `@Attribute(.externalStorage) var payload: Data` (JSON von `ProjectFactsLoad`), `var fetchedAt: Date`. Ein nicht dekodierbarer Datensatz (ältere App-Version, geändertes Modell) gilt als nicht vorhanden und wird beim nächsten Abruf überschrieben.
- `ProjectProgressSources`, neu:

```swift
/// Why a card could not be moved.
enum ProjectMoveFailure: Error, Equatable {
    case offline
    case notAllowed
    case cannotClose
    case cannotReopen
    /// Written half and not taken back: the issue is closed but still in its old column, or moved but still closed.
    case closedButNotMoved
    case movedButStillClosed
    case other(String?)
}

/// Writes the move of one card. Throws ProjectMoveFailure.
var move: @MainActor (ProjectProgressReference, ProjectBoardMove, ProjectBoardLayout) async throws -> Void
    = { _, _, _ in throw ProjectMoveFailure.notAllowed }
```

- `ProjectProgressStore`, neu: `private(set) var movingIDs: Set<String>`, `func layout(of:) -> ProjectBoardLayout?`, `func move(_ fact: ProjectItemFact, in reference: ProjectProgressReference, to key: ProjectBoardColumn.Key) async -> ProjectMoveFailure?`; Initialisierer mit `cache: ProjectProgressCache? = nil`; `func clearGitHub()` (Abmelden).

## Offline- und Speicher-Verhalten

| Lage | Übersicht, Projektseite, Board | Verschieben |
|---|---|---|
| verbunden, Stand jünger als 5 Minuten | aus dem Store, kein Abruf | ja |
| verbunden, Stand älter (auch: nach Neustart vom Gerät gelesen) | sofort der gespeicherte Stand, Abruf läuft, danach der neue | GitHub: erst nach dem gelungenen Abruf (währenddessen gesperrt); Erinnerungen, lokal: ja |
| Abruf scheitert, Stand vorhanden (Arbeitsspeicher oder Gerät) | Stand mit orangem Hinweis und Zeitpunkt (Z1) | GitHub: nein; Erinnerungen, lokal: ja |
| Abruf scheitert, nie etwas gespeichert | Fehlertext und „Erneut laden“ (Z2) | nein |
| Verbindung reißt beim Verschieben ab | Karte kehrt zurück, Hinweis; bei halb geschriebenem Zustandswechsel Hinweis nach Regel 10 und Abruf bei der nächsten Gelegenheit | – |
| nach gelungener Verschiebung | geänderter Stand sofort auf dem Gerät | – |
| Abmelden von GitHub | gespeicherter Stand aller GitHub-Projekte und Repositories gelöscht | – |
| Erinnerungslisten, „Lokal“ | immer frisch vom Gerät, nichts gespeichert | ja |
| Spalten, Kartenfelder, Farben | Teil des gespeicherten Stands (`layout`) | – |
| Datensicherung und Wiederherstellung | gespeicherter Stand **nicht** enthalten; nach einer Wiederherstellung lädt der erste Abruf neu | – |

Es gibt **keine Warteschlange** für Schreibvorgänge ohne Netz; das entspricht dem Editor, der GitHub-Aufgaben offline nur lesbar zeigt (`respectsOffline` in `AppTaskEditorSheet`).

## Strang 1 – Datenschicht (6 Tasks)

Ein Sonnet-Agent, TDD, je Task ein Commit. Keine Ansicht, kein neuer UI-Text außer dem, was Task 1 an den vorhandenen Projektseiten anfasst. Testbefehl nach jedem Task: `TAGWERK_SKIP_UI_TESTS=1 app/test-all.sh`. Am Ende des Strangs zusätzlich `TAGWERK_UI_ONLY="ProjectProgressUITests ProjectProgressPageUITests" app/test-all.sh` (die Projektseiten dürfen sich nicht verändert haben).

### Task 1.1: Stand des Projektfortschritts auf dem Gerät (KB7)

Dateien: `Packages/TagwerkCore/Sources/TagwerkCore/ProjectProgress.swift` (`Codable`), `Tagwerk/Projects/ProjectProgressStore.swift`, neu `Tagwerk/Persistence/CachedProjectProgress.swift` (Modell und `SwiftDataProjectProgressCache`), `Tagwerk/Persistence/ModelContainerFactory.swift`, `Tagwerk/Backup/BackupCoverage.swift`, `Tagwerk/App/AppEnvironment.swift` (`:510–520`, `:524–525`, `:629–630`), `Tagwerk/Projects/ProjectProgressDetailView.swift`, `ProjectProgressOverviewView.swift`; Tests `TagwerkTests/ProjectProgressStoreTests.swift`, neu `TagwerkTests/ProjectProgressCacheTests.swift`, `TagwerkTests/Fakes/MemoryProjectProgressCache.swift`, `Packages/TagwerkCore/Tests/TagwerkCoreTests/ProjectProgressTests.swift`.

- [ ] Tests zuerst:
  - Core: `itemFact_roundTripsThroughJSON` (alle Felder, auch `due` mit und ohne Uhrzeit).
  - Cache (SwiftData im Arbeitsspeicher, Muster `GitHubPersistenceTests`): `storesAndLoadsOneProject`, `storeReplacesTheEarlierEntry`, `undecodablePayloadCountsAsMissing`, `removeAndClear`, `keysListsStoredProjects`.
  - Store: `load_showsTheStoredStateBeforeTheSourceAnswers` (während die Quelle wartet: `.loading(stale:)` mit dem gespeicherten Stand), `load_keepsAStoredStateYoungerThanMaxAgeWithoutARequest`, `load_failureKeepsTheStoredState` (`.failed(.offline, stale:)`), `load_failureWithoutAnyStateHasNone`, `load_successIsStored`, `load_doesNotStoreRemindersAndLocal`, `reloadCatalog_removesStoredProjectsThatLeftTheCatalog` (nur wenn `gitHubConnected`), `clearGitHub_dropsStatesAndStoredEntries`, `withoutACacheTheStoreBehavesAsBefore`.
  - Sicherung: Der vorhandene Vollständigkeitstest in `BackupTests` muss mit dem neuen Modell grün sein.
- [ ] `ProjectItemFact`, `ProjectFactsLoad`: `Codable` (synthetisiert; prüfen, dass `DueDate` `Codable` ist – `ProjectPlacement` nutzt es schon so).
- [ ] `LoadState.loading(stale:)`; alle Stellen anpassen, die `.loading` vergleichen oder zuweisen (`grep -rn "\.loading" app/Tagwerk/Projects app/TagwerkTests | grep -i project`). Die Projektseite und die Übersicht zeigen während des Abrufs den älteren Stand statt der Ladeanzeige, wenn es einen gibt.
- [ ] `ProjectProgressStore`: beim ersten `load` eines Projekts (Zustand `.idle`, Art `.gitHubProject` oder `.gitHubRepository`) den gespeicherten Stand lesen; nach Erfolg speichern; `reloadCatalog` räumt auf; `clearGitHub()`.
- [ ] `SwiftDataProjectProgressCache`: Schreiben in einem eigenen `ModelContext` ohne Autosave (Muster `SwiftDataGitHubCatalogStore.store`); ein Schreibfehler wird verworfen (Zwischenspeicher).
- [ ] `ModelContainerFactory.schema`: `CachedProjectProgress.self` ergänzen. **Sicherung: bewusst ausnehmen** – Eintrag in `BackupCoverage.excluded`: `"CachedProjectProgress": "Cache of the project progress of GitHub projects and repositories; loaded again after the next sync."` Begründung: Der Stand ist eine Kopie von GitHub, lässt sich jederzeit neu laden und wäre nach einer Wiederherstellung veraltet; er folgt damit `CachedGitHubIssue` und `CachedGitHubCatalog`. Erinnerungen und lokale Aufgaben sind nicht betroffen.
- [ ] `AppEnvironment`: Store mit `cache:` bauen (im UI-Testmodus `nil`); beim Abmelden `projectProgress.clearGitHub()` an beiden Stellen.
- [ ] Commit: `feat(projects): keep the project progress on the device`.

### Task 1.2: `GitHubKit` – Items vollständig lesen

Dateien: `Packages/TagwerkCore/Sources/TagwerkCore/ProjectProgress.swift` (neue Felder und Typen aus „Datenmodell“), `Packages/GitHubKit/Sources/GitHubKit/ProjectItems.swift`, `ProjectsQuery.swift` (nur die neue Auswahl), `Tagwerk/Projects/ProjectFactsMapping.swift`; Tests `Packages/GitHubKit/Tests/GitHubKitTests/ProjectItemsTests.swift`, `Fixtures.swift`, `TagwerkTests/ProjectFactsMappingTests.swift`.

- [ ] Tests zuerst:
  - `projectItems_readsTheItemID`; dazu eine Prüfung, dass die Abfrage `id` auf der Item-Ebene anfordert (robust gegen Leerraum).
  - `projectItems_readsEveryFieldValueType` (Fixture mit Einzelauswahl samt `optionId` und `color`, Iteration, Zahl, Datum, Text; erwartet `fieldValues` mit Feld-ID und Feldname).
  - `projectItems_readsThePriorityOption`, `projectItems_readsIssueSideFields` (Labels, Meilenstein, Issue-Typ, übergeordnetes Issue, Unter-Issues, verknüpfte Pull Requests), `projectItems_readsClosePermissions`.
  - `projectItems_oldFixturesStillDecode` (ohne `id` und ohne die neuen Felder), `repositoryIssues_readIssueSideFieldsWithoutItemValues`.
  - `assignedIssuesQuery_isUnchanged`: `ProjectsQuery.fieldValuesSelection` und `fieldsSelection` enthalten weder `optionId` noch `views` (Schutz vor teureren Abfragen der Aufgabenliste).
  - Mapping: `fact_carriesItemIDArchivedValuesAndPermissions`, `fact_priorityRankFollowsTheOptionOrderOfTheProject`, `fact_priorityRankFallsBackToThePNumber`, `fact_mapsKnownColoursAndDropsUnknownOnes`; für Erinnerungen und lokale Aufgaben `fact_priorityRankOfRemindersAndLocalTasks`.
- [ ] Umsetzen wie in „Datenmodell“. `ProjectFactsMapping.fact(_:loadedTaskKeys:priorityOptionIDs:)` bekommt die Options-IDs des Felds „Priority“ in Reihenfolge (Vorgabe leer). Die Auswertung von „Status“, „Due date“ und den Schätzfeldern in `ProgressIssue.record` bleibt unverändert.
- [ ] Commit: `feat(github): read item ids, field values and close permissions of project items`.

### Task 1.3: `GitHubKit` – Board-Ansicht, Optionsfarben, Iterationen

Dateien: neu `Packages/GitHubKit/Sources/GitHubKit/ProjectBoardConfig.swift` (Typ, Abfrage, Antwortformen, `GitHubAPI.projectBoardConfig`); Tests neu `Tests/GitHubKitTests/ProjectBoardConfigTests.swift`, `Fixtures.swift`.

- [ ] Tests zuerst: `readsFieldsWithOptionColoursAndDataTypes`, `readsOpenIterationsAsOptions` (`completedIterations` nicht), `readsViewsWithLayoutColumnFieldAndVisibleFields`, `boardView_isTheBoardLayoutWithTheLowestNumber` (Antwort in Positionsreihenfolge, Nummern unsortiert, eine Tabelle davor), `boardView_isNilWithoutABoardLayout`, `columnFieldID_isNilWhenTheViewHasNone`, `readsViewerCanUpdate`, `missingNodeThrowsDecoding`, `networkErrorIsNetwork`.
- [ ] Umsetzen mit der Abfrage aus „Datenmodell“. Unbekannte `layout`- und `dataType`-Werte bleiben als Text erhalten (kein Dekodierfehler bei neuen Werten von GitHub).
- [ ] Commit: `feat(github): read the board view, option colours and iterations of a project`.

### Task 1.4: `GitHubKit` – Karte verschieben, Issue schließen und öffnen (KB3)

Dateien: `Packages/GitHubKit/Sources/GitHubKit/GitHubWriter.swift`, `GitHubTaskProvider.swift`; Tests neu `Tests/GitHubKitTests/ProjectItemMoveTests.swift` (Aufbau wie `GitHubStatusWriteTests`: `StubTransport`, `MemoryGitHubCache`).

- [ ] Tests zuerst (jeweils die gesendeten Anfragen in Reihenfolge prüfen):

| Test | Erwartung |
|---|---|
| `fieldOnly_writesTheOptionID` | genau eine Anfrage `updateProjectV2ItemFieldValue` mit Projekt-, Item-, Feld-ID und `singleSelectOptionId`; kein `closeIssue`, kein REST-Aufruf |
| `fieldOnly_writesTheIterationID` | `iterationId` im Wert |
| `close_closesFirstThenWritesTheField` | `closeIssue` mit `stateReason: COMPLETED`, danach das Feld |
| `close_failingFirstStepWritesNothingElse` | `closeIssue` scheitert (GraphQL-Fehler, Issue laut Nachlesen offen) → `TaskWriteError.failed`, keine Feld-Anfrage |
| `close_alreadyClosedCountsAsDone` | `closeIssue` scheitert, Nachlesen meldet `CLOSED` → Feld wird geschrieben, kein Fehler |
| `close_fieldFailureReopensTheIssue` | Feld scheitert → `reopenIssue`, Fehler der Feld-Anfrage wird geworfen |
| `close_fieldAndRollbackFailureIsClosedButNotMoved` | `ProjectItemMoveError.closedButNotMoved` |
| `reopen_writesTheFieldFirstThenReopens` | Feld, danach `reopenIssue` |
| `reopen_failureWritesThePreviousValueBack` | `reopenIssue` scheitert → Feld mit `previous`; ohne `previous` `clearProjectV2ItemFieldValue` |
| `reopen_alreadyOpenCountsAsDone` | Nachlesen meldet `OPEN` → kein Fehler, keine Rücknahme |
| `reopen_rollbackFailureIsMovedButStillClosed` | `ProjectItemMoveError.movedButStillClosed` |
| `networkErrorInTheFirstStepIsOffline` | `TaskWriteError.offline`, nichts weiter gesendet |
| `signedOutIsSignedOut` | `TaskWriteError.signedOut` |

- [ ] Umsetzen wie in „Datenmodell“ und Regel 10. Die Methode liest weder Katalog noch `records`; sie arbeitet nur mit den übergebenen IDs. Der Kommentar an `moveProjectItem` nennt die Abweichung von #27 (siehe Signatur). Keine neuen Texte im Paket (die App bildet die Fehler ab).
- [ ] Commit: `feat(github): move a project item and close or reopen its issue`.

### Task 1.5: Board-Regeln in `TagwerkCore`

Dateien: neu `Packages/TagwerkCore/Sources/TagwerkCore/ProjectBoard.swift`, neu `Packages/TagwerkCore/Tests/TagwerkCoreTests/ProjectBoardTests.swift` (Swift Testing, Muster `ProjectProgressTests.swift`).

- [ ] Tests zuerst:

| Test | Eingabe | Erwartung |
|---|---|---|
| `fieldLayout_columnsFollowTheOptionOrder` | Optionen Backlog, Ready, In progress, Done; Fakten in Ready (2) und In progress (1) | vier Spalten in dieser Reihenfolge mit Name und Farbe, leere dabei, alle `isTarget` |
| `fieldLayout_matchesByOptionID` | Wert mit bekannter Options-ID, aber anderem Namen (umbenannte Option) | Spalte der Option |
| `fieldLayout_noValueColumnOnlyWithCards` | ein Fakt ohne Wert / keiner | Spalte `.noValue` vorn, kein Ziel / keine solche Spalte |
| `fieldLayout_unknownValueGetsItsOwnColumn` | Wert „Later“, keine Option | Spalte `.unknown("Later")` am Ende, kein Ziel |
| `fieldLayout_iterationColumns` | Iterationsfeld mit zwei Einträgen, ein Fakt in einer abgeschlossenen Iteration | zwei Spalten ohne Farbe, dazu `.unknown(Titel)` |
| `fieldLayout_closedIssuesStayInTheirColumn` | geschlossen in „Done“, „nicht geplant“ in „Ready“ | in `closed` der jeweiligen Spalte |
| `archivedItemsAreNotOnTheBoard` | `isArchived == true` | in keiner Spalte, `key(of:)` ist `nil` |
| `completionLayout_openAndDone` | offen, erledigt, nicht geplant | Spalten `.open`, `.done`; `hiddenNotPlanned == 1` |
| `order_dueThenPriorityThenNewest` | Regel 6 mit Gleichständen auf jeder Stufe, Karten ohne Frist, ohne Priorität, ohne Datum | genaue Reihenfolge der IDs |
| `order_closedByClosingDate` | drei geschlossene, eine ohne Datum | absteigend, ohne Datum zuletzt |
| `targets_excludeCurrentNoValueAndUnknown` | Karte in Ready | alle Optionen außer Ready |
| `targets_emptyWhenReadOnlyOrWithoutItemID` | `canMove == false` / `projectItemID == nil` | leer |
| `move_toDoneClosesAnOpenIssue` | Status-Feld, offen, `canClose` | `stateChange == .close` |
| `move_outOfDoneReopensAClosedIssue` | in Done, erledigt bzw. nicht geplant, `canReopen` | `.reopen` |
| `move_betweenOtherColumnsKeepsTheState` | geschlossen in Ready → In progress; offen in Done → Done nicht verlassen | `nil` |
| `move_toDoneOfAClosedIssueKeepsTheState` | geschlossen in Ready → Done | `nil` |
| `move_withoutPermissionIsDenied` | `canClose == false` / `canReopen == false` | `.cannotClose` / `.cannotReopen` |
| `move_nonStatusFieldNeverChangesTheState` | Spaltenfeld „Priority“ mit Option „Done“ | `nil` |
| `move_deniedForReadOnlyNoItemAndNonTargets` | je ein Fall | `.readOnly`, `.noItem`, `.notATarget` |
| `applying_setsValueStatusAndState` | Feld-Layout: nur Feld; mit `.close`; mit `.reopen`; Iteration | `values`, `status`, `state`, `closedAt` wie in „Datenmodell“ |
| `applying_completionLayout` | `.done`, `.open` | Zustand und Datum |
| `isDone_ignoresCase` | „done“, „DONE“, „Done “ | wahr, wahr, falsch |

- [ ] Umsetzen. In `TagwerkTests` ein Paritätstest `boardDoneNameMatchesGitHubMapping` (`ProjectBoardRules.doneName == GitHubMapping.doneStatus`).
- [ ] Commit: `feat(core): add the board rules of the project progress`.

### Task 1.6: Quellen und Store – Layout laden, Karte verschieben

Dateien: `Tagwerk/Projects/ProjectProgressStore.swift`, `ProjectFactsMapping.swift`, `ProjectProgressSources+Live.swift`, `ProjectProgressSources+Demo.swift`, `Tagwerk/App/AppEnvironment.swift`, `Tagwerk/Tasks/TaskListModel.swift`; Tests `TagwerkTests/ProjectProgressStoreTests.swift`, `ProjectFactsMappingTests.swift`, neu `TagwerkTests/ProjectBoardMoveTests.swift`.

- [ ] `ProjectFactsMapping.layout(_ config: ProjectBoardConfig) -> ProjectBoardLayout` (reine Funktion, Tests zuerst): `layout_mirrorsTheFirstBoardView` (Spaltenfeld, Optionen mit Farben, `viewName`, Kartenfelder in Ansichtsreihenfolge ohne Titel und Spaltenfeld), `layout_columnFieldMayBeAnotherSingleSelectOrAnIteration`, `layout_fallsBackToStatusWhenTheViewHasNoColumnField`, `layout_withoutABoardViewUsesStatusAndTheDefaultCardFields`, `layout_withoutAnyColumnFieldIsCompletionAndReadOnly`, `layout_mapsDueAndEstimateFieldsToTheirOwnKinds`, `layout_dropsUnsupportedFieldTypes`, `layout_isStatusOnlyForTheStatusField`, `layout_canMoveFollowsViewerCanUpdate`.
- [ ] `ProjectProgressSources.live`, `facts`: für `.gitHubProject` Items und `projectBoardConfig` gleichzeitig laden (`async let`); scheitert eines, scheitert der Abruf (der ältere Stand bleibt). `.gitHubRepository`: Layout „Erledigung“, `canMove: false`. `.remindersList`: „Erledigung“, `canMove: reminderStore.accessState == .fullAccess`. `.local`: „Erledigung“, `canMove: true`.
- [ ] `ProjectProgressSources.live`, `move` (neuer Parameter `recordActivity: @escaping @MainActor ([TaskActivityEntry]) -> Void`, in `AppEnvironment` `{ taskActivity.record($0) }`):
  - Layout „Feld“: `ProjectItemMove` aus `ProjectBoardMove` und Layout bauen (`previous` aus dem bisherigen Wert des Spaltenfelds), `try await gitHub.moveProjectItem(_:)`; danach Regel 12 (Protokoll, `taskList.reload(only: [.github])` in einem eigenen `Task`, wenn `fact.assignees` das angemeldete Konto `gitHub.login` enthält, ohne Groß-/Kleinschreibung).
  - Layout „Erledigung“ (Regel 13): `TaskID` aus Quelle und `fact.id`. `.done`: `await taskList.complete(id)`; Erfolg am Code festmachen (z. B. `lastCompleted?.id == id`). Eine wiederkehrende Aufgabe bleibt offen und rückt weiter: kein Fehler, aber der Store lädt das Projekt danach neu. `.open`: `try await provider.task(id:)`, dann `taskList.reopen(item)`; `nil` → Fehler mit dem Text aus `lastError`. Dafür in `TaskListModel` neu `func takeLastError() -> String?` (gibt `lastError` zurück und leert ihn), damit die Aufgabenliste den Grund nicht ein zweites Mal meldet.
- [ ] Wahl des Schreibwegs und Fehlerabbildung als reine Funktionen (`ProjectBoardMove.route(…)`, `ProjectMoveFailure(_ error: Error)`), Tests in `ProjectBoardMoveTests`: jede Kombination aus Quelle und Ziel; `TaskWriteError.offline` → `.offline`; `.signedOut` → `.notAllowed`; `.failed(text)` → `.other(text)`; `ProjectItemMoveError` → `.closedButNotMoved`/`.movedButStillClosed`; `ProjectBoardMoveDenial.cannotClose`/`.cannotReopen` → gleichnamig, übrige → `.notAllowed`; Protokolleinträge je Fall (`.statusChanged` nur bei `isStatus`, `.completed`/`.reopened` bei Zustandswechsel).
- [ ] `ProjectProgressStore.move` (Tests zuerst, Muster `Recorder` und `Gate`):
  - `move_showsTheCardInTheTargetAtOnce` (während die Quelle wartet, steht der Fakt im Ziel und die ID in `movingIDs`);
  - `move_toDoneShowsTheIssueClosedAtOnce`;
  - `move_keepsFetchedAtTruncationAndLayout`;
  - `move_successIsStoredOnTheDevice`;
  - `move_failureRestoresOnlyThisCardAndReturnsTheReason`;
  - `move_failureKeepsAReloadThatArrivedMeanwhile`;
  - `move_deniedByTheRulesSendsNothing` (`.cannotClose`);
  - `move_withStateChangeReloadsTheProjectAfterwards`, `move_withoutStateChangeDoesNotReload`;
  - `move_halfWrittenReloadsAndReturnsTheReason`;
  - `move_whileTheCardIsMovingIsIgnored`, `move_whileTheProjectIsNotLoadedReturnsNotAllowed` (nur im Zustand `.loaded`).
- [ ] `ProjectProgressSources.demo`: „Beispiel-Projekt“ bekommt ein Feld-Layout wie eine gespiegelte Ansicht – `viewName: "Board"`, Spaltenfeld „Status“ (`isStatus`) mit Backlog (gray), Ready (blue), In progress (yellow), Blocked (red), Review (purple), Done (green), `canMove: true`, Kartenfelder Zugewiesene, Labels, „Priority“ (Einzelauswahl P1 red, P2 orange, P3 gray), Frist, Schätzung. Die Demo-Issues bekommen `projectItemID`, `canClose`/`canReopen` (wahr), Zugewiesene und Werte so, dass C1 der Mockups entsteht (#301 „melvinmng“, #341 nicht zugewiesen); die geschlossenen t1, t2, t3, t9 bekommen den Status „Done“; t4 („nicht geplant“) bleibt ohne Status. Feste Fälle für die UI-Tests, im Kommentar benannt: `t10` nach „Blocked“ → `ProjectMoveFailure.offline`; `t6` hat `canClose == false` (Verschieben nach „Done“ → Rechte-Meldung, ohne die Quelle zu rufen). Die übrigen Demo-Projekte: „Erledigung“, `canMove: true`; `move` ändert dort nichts außerhalb des Stores. **Prüfen**, dass die Erwartungen der bestehenden Tests (`ProjectProgressUITests`, `ProjectProgressPageUITests`, `ProjectProgressTextsTests`, `ProjectProgressStoreTests`) unberührt bleiben; wenn Zugewiesene oder Status der Demo-Daten dort sichtbar werden, die Demo-Daten so wählen, dass die vorhandenen Erwartungen halten, und das im Bericht nennen.
- [ ] Commit: `feat(projects): load board layouts and move cards through the progress store`.

### Abnahmekriterien Strang 1

- `TAGWERK_SKIP_UI_TESTS=1 app/test-all.sh` grün nach jedem Task; `TAGWERK_UI_ONLY="ProjectProgressUITests ProjectProgressPageUITests" app/test-all.sh` grün am Ende.
- Sechs Commits, je Task einer; `git status` sauber.
- Die Aufgabenliste sendet keine teurere Abfrage als vorher (Test `assignedIssuesQuery_isUnchanged`).
- Der Vollständigkeitstest der Sicherung ist grün; `CachedProjectProgress` steht mit Begründung in `BackupCoverage.excluded`.
- Ein Store mit Zwischenspeicher zeigt nach einem „Neustart“ (neuer Store, gleicher Speicher, Quelle wirft `.offline`) den gespeicherten Stand als `.failed(.offline, stale:)`.
- Kein neuer UI-Text, keine neue Ansicht, `AccessibilityID.swift` unverändert.
- Bericht des Agenten: Abweichungen vom Plan, alles, was sich am Checkout anders darstellte als hier beschrieben.

## Strang 2 – Board-Oberfläche (5 Tasks)

Ein Sonnet-Agent, TDD für alles, was sich als reine Funktion fassen lässt (Texte, Farbzuordnung, Auswahl der Startspalte); Ansichten werden über die UI-Tests von Strang 3 abgedeckt. Voraussetzung: Abnahme von Strang 1. Testbefehl nach jedem Task: `TAGWERK_SKIP_UI_TESTS=1 app/test-all.sh`; am Ende des Strangs `TAGWERK_UI_ONLY="ProjectProgressUITests ProjectProgressPageUITests" app/test-all.sh` und einmal der volle Lauf `app/test-all.sh`.

### Task 2.1: Texte, Kennungen, Farben

Dateien: neu `Tagwerk/Projects/ProjectBoardTexts.swift`, neu `Tagwerk/Projects/ProjectOptionColor+Color.swift`, `Tagwerk/Common/AccessibilityID.swift`, `Tagwerk/Localizable.xcstrings`, `scripts/translations/en.json`; Tests neu `TagwerkTests/ProjectBoardTextsTests.swift`.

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

- [ ] Tests zuerst, dann `ProjectBoardTexts` (reine Funktionen): `columnTitle(_ column:fieldName:)` („Ohne Status“, „Offen“, „Erledigt“ lokalisiert; Namen von GitHub unverändert), `cardMeta(_ fact:layout:)` („#332 · melvinmng · 4 h“ nach Regel 14; Nummer immer, Zugewiesene/Repository/Schätzung nur, wenn das Layout sie zeigt), `cardFields(_ fact:layout:now:calendar:locale:) -> [CardFieldText]` (Reihenfolge der Ansicht, Felder ohne Wert entfallen, Einzelauswahl mit Farbe; Zahlen ohne überflüssige Nachkommastellen in der Schreibweise des Geräts; Datum über die vorhandene Fristformatierung), `cardTags` (Frist über `DueText`, „Blockiert“, „blockiert n andere“ – die Schlüssel aus `ProjectProgressTexts.itemDetail` wiederverwenden), `cardAccessibilityLabel` (Titel, Nummer, Zugewiesene, Feldwerte, Frist, Schätzung, Zustand, Spalte – in dieser Reihenfolge), `entrySubtitle(columns:)`, `failureText(_ failure:repository:column:)` für jeden Fall von `ProjectMoveFailure`, `moveAnnouncement(column:stateChange:)`, `notes(layout:kind:hiddenNotPlanned:)` (Q2, Z4, „Spalten und Felder wie in der Ansicht …“), `emptyColumnHint(canMove:isAccessibilitySize:)`, `initialColumn(_ columns:) -> ProjectBoardColumn.Key?` (erste Spalte mit Karten, die nicht „Ohne …“ ist; sonst die erste).
- [ ] `ProjectOptionColor.color: Color` nach Regel 15 (`Color(uiColor: .systemGray)` …); Test `everyColourHasASystemColour` über `CaseIterable`.
- [ ] Strings: alle Schlüssel der Tabelle „Texte“ in `Localizable.xcstrings` und `en.json`; `scripts/sync-strings.sh --check …` und `check-strings.py --require-english`.
- [ ] Commit: `feat(projects): add the texts, identifiers and option colours of the board`.

### Task 2.2: Einstieg E-a, Board-Seite mit Spaltenleiste (C1, C4, C5, Q1, Q2, Z1–Z4)

Dateien: neu `Tagwerk/Projects/ProjectBoardView.swift`, `ProjectBoardColumnBar.swift`; geändert `Tagwerk/Tasks/TasksDestination.swift`, `Tagwerk/Tasks/TaskListView.swift:116–127`, `Tagwerk/Projects/ProjectProgressDetailView.swift` (`headerSection`).

- [ ] `TasksDestination`: `case projectBoard(ProjectProgressReference)`; Ziel in `TaskListView` → `ProjectBoardView(reference:)`. Weitere `switch` über `TasksDestination` suchen (`grep -rn "projectProgressOverview" app/Tagwerk`).
- [ ] Zeile „Board“ (E-a) in `ProjectProgressDetailView.headerSection`: Titel „Board“, Untertitel `entrySubtitle`, darunter der Verteilungsbalken (`accessibilityHidden(true)`, Segmente in den Optionsfarben, grau ohne Farbe), `AccessibilityID.ProjectBoard.entryRow`. Der Zahlenblock ist heute mit `.accessibilityElement(children: .combine)` zusammengefasst; die neue Zeile steht **außerhalb** dieses Elements. Die Zeile erscheint, sobald ein Stand da ist (auch ein gespeicherter).
- [ ] `ProjectBoardColumnBar`: `ScrollView(.horizontal)` mit `ScrollViewReader` (gewählter Eintrag rollt in Sicht), je Spalte ein `Button` mit Farbpunkt (Regel 15), Name und Anzahl, Mindesthöhe 44 pt, gewählter Eintrag gefüllt **und** mit `.accessibilityAddTraits(.isSelected)`; Beschriftung „Ready“, Wert „2 Karten“. Bei `dynamicTypeSize.isAccessibilitySize` stattdessen `Picker("Spalte", selection:)` mit `.pickerStyle(.menu)` und Einträgen „Ready (2)“ (C4, ohne Punkte).
- [ ] `ProjectBoardView`: `List` mit den Karten der gewählten Spalte (in diesem Task als einfache Zeile mit Titel und Haken; die Karte kommt in Task 2.3), Spaltenleiste in `.safeAreaInset(edge: .top)` mit einem Hintergrund, durch den rollende Karten nicht scheinen. Zustand: `selected`, `shownClosed: [String: Int]`. `.task` lädt über den Store, `.refreshable` mit `force`. Zustände:
  - Stand vorhanden und Abruf gescheitert (Z1): oranger Hinweis mit Zeitpunkt wie auf der Projektseite, bei GitHub-Quellen mit dem Zusatz „Verschieben geht erst wieder mit Verbindung.“, „Erneut laden“.
  - kein Stand (Z2): „Board nicht geladen“, Fehlertext (bei `.offline` der neue Satz, sonst `ProjectProgressTexts.failureText`), „Erneut laden“ (`AccessibilityID.ProjectProgress.retry`).
  - leere Spalte (Z3): „Keine Karten in „…““ und `emptyColumnHint`.
  - nur lesbar (Z4), Q2-Hinweise, Anzahl nicht geplanter Issues, Fußnote zur gespiegelten Ansicht: `notes`, jeweils `AccessibilityID.ProjectBoard.note`.
  - geschlossene Karten: 20, „Weitere zeigen“ (`showMore`) je 20 mehr (C5, Regel 7); „Stand: …“ als Fußnote wie auf der Projektseite.
- [ ] Commit: `feat(projects): add the board page with its column bar and the entry row`.

### Task 2.3: Karte mit den Feldern der Ansicht (KB5, KB10)

Dateien: neu `Tagwerk/Projects/ProjectBoardCard.swift`; `ProjectBoardView.swift`.

- [ ] `ProjectBoardCard`: Titel (`.body.weight(.semibold)`, höchstens drei Zeilen, bei `isAccessibilitySize` unbegrenzt), Haken-Symbol vor dem Titel bei geschlossenen (im VoiceOver-Label „erledigt“), Zeile `cardMeta` (`.caption`, `.secondaryText`), darunter Marken und Feldzeilen aus `cardTags` und `cardFields` in einer umbrechenden Anordnung (bei großer Schrift untereinander, kein `lineLimit(1)`); vor dem Wert einer Einzelauswahl der Farbpunkt (`accessibilityHidden(true)`). Feldname und Wert stehen in Textfarbe bzw. `.secondaryText`, nie in der Optionsfarbe.
- [ ] Die Karte ist **ein** VoiceOver-Element (`cardAccessibilityLabel`), Kennung `AccessibilityID.ProjectBoard.card(title)`.
- [ ] Tippen (Regel 16): Editor für geladene Aufgaben (`editing: TaskItem?` in `ProjectBoardView`), sonst Link.
- [ ] Commit: `feat(projects): show the fields of the board view on the cards`.

### Task 2.4: Verschieben über Menü und VoiceOver, Schließen und Öffnen (C2, KB2, KB3)

Dateien: `ProjectBoardCard.swift`, `ProjectBoardView.swift`.

- [ ] Rechts auf der Karte `Menu` mit `Label("Verschieben …", systemImage: "ellipsis")` (nur Symbol, Tippziel 44 pt; bei `isAccessibilitySize` als Textknopf unter dem Inhalt, C4), darin Abschnitt „Verschieben nach“ mit den Zielen (`ProjectBoardRules.targets`, aktuelle Spalte mit Haken wie in C2 gezeichnet, aber deaktiviert) und bei vorhandener `url` „Auf GitHub öffnen“; Kennung `cardMenu(title)`. Zusätzlich `.contextMenu` mit denselben Einträgen.
- [ ] VoiceOver: je Ziel `.accessibilityAction(named:)` „Nach „Ready“ verschieben“ (Muster `SearchSheet.swift:510`); nach Erfolg Ansage `moveAnnouncement` (`AccessibilityNotification.Announcement`).
- [ ] Verschieben ruft `store.move`; die Karte wechselt sofort die Spalte (Regel 11), die Ansicht bleibt in der gewählten Spalte. Während `movingIDs` die Karte enthält: `ProgressView` statt Menü, keine Aktionen. Fehler → `.alert("Verschieben nicht möglich")` mit `failureText`; bei den halb geschriebenen Fällen derselbe Hinweis mit dem Text aus Regel 10.
- [ ] Ohne Ziel (nur lesbar, Stand veraltet ohne Verbindung, Repository, Abruf läuft): kein Menü, keine Aktionen; „Auf GitHub öffnen“ bleibt über das Kontextmenü erreichbar.
- [ ] Commit: `feat(projects): move board cards through the menu and VoiceOver actions`.

### Task 2.5: Ziehen auf die Spaltenleiste (C3, KB8)

Dateien: `ProjectBoardCard.swift`, `ProjectBoardColumnBar.swift`, `ProjectBoardView.swift`; Tests in `ProjectBoardTextsTests.swift` oder neu `TagwerkTests/ProjectBoardDragTests.swift`.

- [ ] Nutzlast als reine Funktionen mit Tests: `ProjectBoardDrag.payload(projectKey:factID:) -> String` und `parse(_:) -> (projectKey: String, factID: String)?` (festes Präfix; fremde Texte, ein anderes Projekt und unbekannte Karten werden abgelehnt).
- [ ] Karte: `.draggable(payload)` mit einer verkleinerten Vorschau (Titel und zweite Zeile), nur wenn die Karte Ziele hat, nicht geschrieben wird und `!dynamicTypeSize.isAccessibilitySize`.
- [ ] Leisteneintrag: `.dropDestination(for: String.self)`; nur Ziel-Spalten nehmen an (`isTarget` und nicht die Spalte der Karte); `isTargeted` zeichnet den Rahmen (gestrichelt, in der Akzentfarbe; nicht nur Farbe: der Rahmen selbst ist das Zeichen). Ablegen ruft dieselbe Funktion wie das Menü.
- [ ] Am Simulator prüfen und im Bericht festhalten: (a) Ziehen aus einer `List`-Zeile heraus auf die Leiste im `safeAreaInset` funktioniert; (b) langes Drücken öffnet weiterhin das Kontextmenü, Ziehen nach dem Anheben startet das Ziehen; (c) Rollen der Liste bleibt möglich. Geht (a) nicht, die Karten in `ScrollView` + `LazyVStack` legen (dann `refreshable` und Trennlinien prüfen) und das im Bericht begründen.
- [ ] Commit: `feat(projects): drag a board card onto a column of the bar`.

### Abnahmekriterien Strang 2

- `TAGWERK_SKIP_UI_TESTS=1 app/test-all.sh` grün nach jedem Task; am Ende `app/test-all.sh` vollständig grün (UI-Tests, die erst im zweiten Versuch bestehen, im Bericht nennen).
- Fünf Commits; Strings-Prüfungen grün (`sync-strings.sh --check`, `check-strings.py --require-english`).
- Im UI-Testmodus von Hand geprüft (Simulator über die Gerätewerkzeuge der Sitzung, Bildschirmfotos im Bericht): C1, C2, C4 (AX5), C5, Q1, Z3, Verschieben mit Erfolg, fester Fehlerfall `t10` → „Blocked“, Rechte-Meldung für `t6` → „Done“, Ziehen von #301 auf „In progress“.
- Kein Text in einer Optionsfarbe; jeder Farbpunkt ist für Bedienungshilfen ausgeblendet.
- Die bestehenden Projektseiten-Tests sind unverändert grün; keine Einträge in `AuditAllowlist.swift` (das ist Strang 3).

## Strang 3 – UI-Tests, Audits, Abschluss (4 Tasks)

Ein Sonnet-Agent. Voraussetzung: Abnahme von Strang 2. Testbefehle stehen je Task; nach jedem Task zusätzlich `TAGWERK_SKIP_UI_TESTS=1 app/test-all.sh`.

### Task 3.1: UI-Tests des Boards

Dateien: neu `TagwerkUITests/ProjectBoardUITests.swift` (`final class ProjectBoardUITests: ProjectProgressUITestCase`). Lauf: `TAGWERK_UI_ONLY="ProjectBoardUITests" app/test-all.sh`.

- [ ] Hilfen: `openBoard(_ project:)` (über `openOverview`, `openProject`, `scrollTo` der Zeile `ProjectBoard.entryRow`), `column(_ id:)`, `card(_ title:)`, `move(_ title:to:)` (Menü über `cardMenu`, Eintrag über die Beschriftung).
- [ ] Tests:
  1. `testBoardOpensFromTheProjectPageAndListsTheColumns`: Leiste zeigt „Ohne Status“, „Backlog“, „Ready“, „In progress“, „Blocked“, „Review“, „Done“; „Ready“ ist gewählt und zeigt „Sprachmodell wechseln“ und „Widget-Größen prüfen“.
  2. `testChoosingAColumnShowsItsCards`: „In progress“ → „Projektfortschritt“; „Review“ → Satz der leeren Spalte.
  3. `testCardsShowTheFieldsOfTheView`: Karte „Sprachmodell wechseln“ nennt Zugewiesene, Label und „Priority“ in ihrer Beschriftung.
  4. `testMovingACardChangesBothColumns`: „Sprachmodell wechseln“ nach „In progress“ → Wert von „Ready“ enthält „1“, von „In progress“ „2“.
  5. `testMovingToDoneClosesTheIssue`: „Sprachmodell wechseln“ nach „Done“ → in „Done“ mit „erledigt“ in der Beschriftung; zurück nach „Ready“ → wieder offen.
  6. `testAFailedMoveReturnsTheCardAndSaysWhy`: „Widget-Größen prüfen“ nach „Blocked“ (fester Fehlerfall) → Hinweis „Verschieben nicht möglich“, Karte wieder in „Ready“.
  7. `testMovingToDoneWithoutPermissionIsRefused`: „App-Sperre im Fokus-Modus“ nach „Done“ → Hinweis mit dem Repository, Karte bleibt in „Blocked“.
  8. `testReminderListHasOpenAndDone`: Board von „Privat & Haushalt“ zeigt „Offen“ und „Erledigt“; eine Karte lässt sich nach „Erledigt“ verschieben.
  9. `testDraggingACardOntoAColumnMovesIt`: `press(forDuration:thenDragTo:)` von der Karte „Sprachmodell wechseln“ auf den Leisteneintrag „In progress“.
- [ ] Zeilen nur über die vorhandenen Hilfen ansteuern (`dragUntilExistsAndHittable`, `waitUntilGone`); keine festen Wartezeiten. Besteht Test 9 lokal nicht in drei Läufen hintereinander, wandert er in den nächtlichen Satz (wie die Zuordnung der Sätze im Checkout geregelt ist, nachlesen: `scripts/ui-test-shards.py`) und der Bericht nennt es.
- [ ] Commit: `test(ui): cover the project board`.

### Task 3.2: Audits (Standardgröße und AX5/dunkel)

Dateien: `TagwerkUITests/ProjectProgressUITests.swift` (`auditProjectProgress`, ab `:178`), bei Bedarf `TagwerkUITests/AuditAllowlist.swift`.

- [ ] In `auditProjectProgress` nach „Projektseite Änderungen“ und vor dem Wechsel zu „Lokal“: die Zeile „Board“ ansteuern (sie liegt oberhalb, also zurückrollen), antippen, `waitUntilScreenIsStable()`, `try audit("Projekt-Board")`; dann die Spalte „Done“ wählen (bei AX5 über `ProjectBoard.columnPicker`, sonst über die Leiste; die Hilfsfunktion prüft, welches Element existiert), `try audit("Projekt-Board Erledigt")`; zurück zur Projektseite.
- [ ] **Sammel-Lauf vor jeder Ausnahme:** `TEST_RUNNER_AUDIT_COLLECT_FILE=<Datei> TAGWERK_UI_ONLY="AccessibilityAuditUITests/testAuditProjectProgress AccessibilityAuditLargeTextUITests" app/test-all.sh`. Befunde zuerst beheben (Kontrast: Primärfarbe statt Grau auf gruppiertem Grund, wie `ProgressSectionHeader`; abgeschnittener Text: Umbruch statt einzeiliger Begrenzung). Erwartbare Befunde: ein am rechten Rand angeschnittener Leisteneintrag („Text abgeschnitten“; Gegenmittel: der gewählte Eintrag rollt in Sicht, der Audit-Schritt prüft den Anfang der Leiste) und Kontrast an den Rändern der Leiste (Erfahrung aus den nächtlichen Läufen). Meldet der Audit einen Farbpunkt, ist er nicht ausgeblendet – beheben, nicht ausnehmen. Nur was sich nicht beheben lässt, kommt mit Lauf-Nummer und Begründung in `AuditAllowlist.swift`, als eigene `Entry` mit `screens: ["Projekt-Board", "Projekt-Board Erledigt"]`.
- [ ] Wird `testAuditProjectProgress` zu lang (Audit-Zeitlimit der CI-Läufer, siehe Kopfkommentar von `AccessibilityAuditUITests.swift`), das Board in einen eigenen Test `testAuditProjectBoard` legen (in beiden Audit-Klassen).
- [ ] Commit: `test(ui): audit the project board at default and largest text size`.

### Task 3.3: Gewichte der Shards

Datei: `TagwerkUITests/ui-test-durations.txt`.

- [ ] Zeile `ProjectBoardUITests`, alphabetisch einsortiert, mit der lokal gemessenen Dauer aus Task 3.1; ohne brauchbare Messung als Schätzung im Kommentarblock vermerkt („est.“: 9 Tests × rund 69 s ≈ 620 s, abgeleitet aus 965 s für die 14 Tests der beiden `ProjectProgress…`-Klassen).
- [ ] `AccessibilityAuditUITests` und `AccessibilityAuditLargeTextUITests` um die gemessene Mehrzeit der zwei Audit-Bildschirme anheben; ohne Messung nicht ändern und im Bericht nennen (Größenordnung je 60–120 s, **geschätzt**).
- [ ] `scripts/ui-test-shards.py plan 2 --set pr` ausführen und die Aufteilung im Bericht nennen. Nach dem ersten CI-Lauf ersetzt die Hauptsitzung die Schätzungen durch Messwerte.
- [ ] Commit: `test(ui): weigh the board tests for the shards`.

### Task 3.4: README, Gerätetest-Liste, voller Lauf

- [ ] `README.md`: kurzer Abschnitt „Board“ beim Projektfortschritt (gibt es dort keinen Abschnitt – `grep -n "Projektfortschritt" README.md` liefert am 02.12. nichts –, einen kurzen Abschnitt „Projektfortschritt und Board“ an passender Stelle der Funktionsübersicht anlegen): was die Spalten sind (Board-Ansicht des Projekts, sonst „Status“, sonst „Offen | Erledigt“), was Verschieben schreibt (Feld; „Done“ schließt, Verlassen von „Done“ öffnet – anders als in der Aufgabenliste), dass der Stand auf dem Gerät liegt und nicht Teil der Sicherung ist. Höchstens sechs Sätze.
- [ ] Voller Lauf `app/test-all.sh`; UI-Tests, die erst im zweiten Versuch bestehen, im Bericht nennen.
- [ ] Gerätetest-Liste in den Bericht übernehmen (Abschnitt „Gerätetest“ unten).
- [ ] Commit: `docs: describe the project board`.

### Abnahmekriterien Strang 3

- `TAGWERK_UI_ONLY="ProjectBoardUITests" app/test-all.sh` grün; `TAGWERK_UI_ONLY="AccessibilityAuditUITests/testAuditProjectProgress AccessibilityAuditLargeTextUITests" app/test-all.sh` grün; voller Lauf `app/test-all.sh` grün.
- Jede neue Ausnahme in `AuditAllowlist.swift` trägt die Nummer bzw. Datei des Sammel-Laufs und eine Begründung; keine vorsorgliche Ausnahme.
- `ui-test-durations.txt` nennt für jede neue oder geänderte Zeile, ob sie gemessen oder geschätzt ist.
- Vier Commits; Branch nicht gepusht.

## Gerätetest (für den Eigentümer, nicht automatisierbar)

1. Echtes Projekt mit Board-Ansicht: Spalten, Reihenfolge und Farben stimmen mit github.com überein; die Karten zeigen die Felder, die die Ansicht dort zeigt (klärt „Nicht geprüft“ 1 und 2).
2. Projekt, dessen Board-Ansicht nach einem anderen Feld gruppiert (z. B. „Priority“ oder Iteration): Verschieben schreibt das Feld, das Issue bleibt, wie es ist.
3. Fremdes Issue nach „Done“ und zurück in einem Repository mit Schreib- oder Triage-Recht: Issue auf github.com geschlossen bzw. offen; Status wie gewählt, auch eine Minute später (Workflows, „Nicht geprüft“ 5).
4. Fremdes Issue in einem Repository ohne Triage-Recht: Meldung, nichts geschrieben („Nicht geprüft“ 4).
5. Eigenes Issue, das in zwei Projekten liegt, auf dem Board nach „Done“: geschlossen, im anderen Projekt unverändert; die Aufgabenliste zeigt es nicht mehr.
6. Flugmodus: App beenden, neu starten, Projektübersicht, Projektseite und Board zeigen den gespeicherten Stand mit Hinweis (Z1); nach Abmelden und Neustart ohne Netz Z2.
7. Flugmodus während einer Verschiebung nach „Done“ (halb geschrieben): Meldung nach Regel 10, nach Rückkehr des Netzes stimmt das Board wieder.
8. VoiceOver: Aktionen einer Karte, Ansage nach dem Verschieben, Leiste und Auswahl „Spalte“; AX5 mit langen Titeln und vielen Kartenfeldern.
9. Ziehen: Karte auf einen Leisteneintrag, Abbruch außerhalb der Leiste, langes Drücken ohne Ziehen (Kontextmenü).
10. Nur lesbares Projekt (Z4); großes Projekt (mehrere hundert Items): Ladezeit und Verbrauch im Rate-Limit (`rateLimit` in einer Probe-Abfrage, „Nicht geprüft“ 6).

## Später (eigener Plan, erst nach Rückmeldung)

- Auswahl zwischen mehreren Board-Ansichten eines Projekts; Filter der Ansicht anwenden.
- Verschieben nach „Ohne …“ (Feldwert löschen); Schreiben in Repository-Boards.
- Waagerechtes Wischen zwischen Spalten, wenn es sich am Gerät mit der Zurück-Geste verträgt.
- Mehrfachauswahl-Felder und Label-Farben auf der Karte.

## Verworfene Varianten

Variante A (Spalten zum Blättern), Variante B (Abschnitte untereinander) und die Einstiege E-b und E-c sind mit der Entscheidung vom 02.12.2026 verworfen; die Bilder bleiben in den Mockups als Vergleich.

## Annahmen, Risiken, Ungeprüftes

- **Abgeleitet, nicht entschieden:** A1–A5 oben. Am ehesten strittig sind A1 (Reihenfolge anders als im Beispiel der Entscheidung), A2 (kein Verschieben ohne Recht zum Schließen) und A5 (Filter der Ansicht wird nicht angewendet).
- **GitHub:** die sechs Punkte unter „Nicht geprüft“ im Abschnitt „Geprüfte GitHub-Fakten“.
- **Oberfläche, nicht geprüft:** Ziehen aus einer `List`-Zeile auf ein Ziel im `safeAreaInset`; Zusammenspiel von `.draggable` und `.contextMenu`; Verhalten der Audits auf Leiste und Farbpunkten; Karten mit vielen Feldern bei AX5 (die Karte wächst in die Höhe, es gibt keine Obergrenze für die Zahl der Felder).
- **Daten:** Ein gespeicherter Stand kann beliebig alt sein; er wird mit Zeitpunkt gezeigt und ist bis zum nächsten gelungenen Abruf nicht verschiebbar. Die Rechte `canClose`/`canReopen` stammen aus dem letzten Abruf; ändern sie sich danach, fängt der Fehlerweg von Regel 10 das ab.
- **Umfang:** Strang 1 ist durch KB5 und KB7 deutlich größer als im ersten Entwurf (drei statt einer Abfrage-Erweiterung, neues SwiftData-Modell). Die Dauern für `ui-test-durations.txt` und die Rate-Limit-Kosten sind Schätzungen.
- Nichts in diesem Plan ist gebaut oder ausgeführt worden.
