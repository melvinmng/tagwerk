# Fehleranalyse: Rückgängigmachen abgehakter Aufgaben & Gesamt-Audit der App

- **Stand (Commit):** `965bfd88` (`main` / `fix/uncheck-tasks-bugs`)
- **Datum:** 2026-12-07
- **Umfang:** Vollständige statische Ursachenanalyse des Pfads „Aufgabe abhaken → Rückgängig / Wieder öffnen“ sowie systematische Fehlerprüfung aller Module in `app/Tagwerk/`, `app/Packages/`, `app/TagwerkWidget/` und `app/TagwerkShare/`.
- **Hinweis für weiterarbeitende Agenten:** Alle aufgeführten Fehler wurden direkt am aktuellen Quellcode verifiziert. Für Tests gilt gemäß `AGENTS.md`: keine lokalen `xcodebuild`-/`app/test-all.sh`-Aufrufe, sondern Push + `scripts/ci-remote-test.py`. Wo ein Laufzeitverhalten auf iOS 26/27 nur am Gerät/Simulator endgültig bestätigt werden kann (siehe `UNDO-6`), ist dies ausdrücklich als Laufzeithypothese gekennzeichnet.

---

## Inhaltsverzeichnis

1. [Teil 1: Warum das Rückgängigmachen abgehakter Aufgaben kaputt ist (`UNDO-1` bis `UNDO-7`)](#teil-1-warum-das-rückgängigmachen-abgehakter-aufgaben-kaputt-ist)
2. [Teil 2: Alle weiteren offenen Fehler in der App (`BUG-1` bis `BUG-21`)](#teil-2-alle-weiteren-offenen-fehler-in-der-app)
3. [Teil 3: Empfohlene Arbeits- und PR-Reihenfolge für den Folge-Agenten](#teil-3-empfohlene-arbeits--und-pr-reihenfolge-für-den-folge-agenten)
4. [Teil 4: Geprüfte Bereiche ohne offene Befunde](#teil-4-geprüfte-bereiche-ohne-offene-befunde)

---

## Teil 1: Warum das Rückgängigmachen abgehakter Aufgaben kaputt ist

Die Analyse zeigt **nicht nur einen einzigen Defekt, sondern ein Bündel aus sechs im Code nachgewiesenen Fehlern** im Zusammenspiel von `TaskListModel`, `PlanningModel`, `PlanStore`, `PlanView`, `TaskListView`, `UndoCapsule` und den wiederkehrenden Aufgaben sowie **einer konkreten Laufzeit-Anomalie** in `UndoCapsule` auf iOS 26/27, die von den UI-Tests strukturell verdeckt wird.

Die reinen Provider-Roundtrips (`LocalTaskProvider.apply`, `RemindersTaskProvider.apply` + `EventKitGateway.save`, `GitHubTaskProvider.apply` + `GitHubWriter.updateIssue`) für **einfache, ungeplante, nicht-wiederkehrende** Aufgaben sind isoliert betrachtet logisch intakt — das Problem entsteht durch die Zustands-, Planungs-, Fehlerbehandlungs-, Serien- und UI-Schichten darüber.

---

### `UNDO-1` [Hoch · Code-nachgewiesen] `PlanningModel.reload()` löscht den geplanten Arbeitstag (`DayAssignment`) sofort beim Abhaken — „Rückgängig“ stellt ihn nie wieder her

- **Dateien & Zeilen:**
  - `app/Tagwerk/Tasks/TaskListModel.swift:252-261` (`complete(_:)` entfernt die Aufgabe sofort aus `items`)
  - `app/Tagwerk/Planning/PlanView.swift:149` (`.onChange(of: model.taskList.items) { _, _ in Task { await model.reload() } }`)
  - `app/Tagwerk/Planning/PlanView.swift:200`, `app/Tagwerk/Planning/EntrySheet.swift:156`, `app/Tagwerk/Routines/EveningSheet.swift:199`, `app/Tagwerk/Routines/LeftoverSheet.swift:135` (expliziter `await model.reload()` direkt nach `complete`)
  - `app/Tagwerk/App/AppEnvironment.swift:503, 1103-1104` (`effort.didComplete` und `.EKEventStoreChanged` lösen ebenfalls `planning.reload()` aus)
  - `app/Tagwerk/Planning/PlanningModel.swift:318-321, 2258-2263` (`pruneAssignments(open:)`)
  - `app/Tagwerk/Planning/PlanStore.swift:78-85` (`prune(keeping:)` löscht `DayAssignment` endgültig aus SwiftData)
- **Ursache (Schritt-für-Schritt):**
  1. Eine Aufgabe (ohne Fälligkeit oder mit anderem Fälligkeitsdatum) ist in **Planen** einem Arbeitstag zugeordnet (`DayAssignment` in `PlanStore`).
  2. Nutzer hakt die Aufgabe ab (in `Planen`, `Aufgaben`, `Suche` oder einem Sheet).
  3. `TaskListModel.complete(_:)` entfernt sie sofort via `items.removeAll { $0.id == id }` und setzt `lastCompleted = updated`.
  4. Unmittelbar danach — noch während die 5-Sekunden-`UndoCapsule` sichtbar ist — läuft `PlanningModel.reload()` (auch wenn man sich im Tab `Aufgaben` befindet, weil `PlanView` in `RootView`s `TabView` aktiv gemountet bleibt und `.onChange(of: model.taskList.items)` feuert).
  5. `PlanningModel.reload()` ruft `pruneAssignments(open:)` auf:
     ```swift
     let keep = Set(open.map(\.id)).union(planStore.assignments(in: everything).keys.filter { !loaded.contains($0.source) })
     planStore.prune(keeping: keep)
     ```
     Da die Quelle `.loaded` ist und die abgehakte Aufgabe nicht mehr in `open` steht, **löscht `PlanStore.prune` die `DayAssignment` sofort und unwiderruflich aus SwiftData**.
  6. Tippt der Nutzer innerhalb der 5 Sekunden auf „Rückgängig“, öffnet `TaskListModel.undoComplete()` die Aufgabe zwar in der Quelle neu und fügt sie wieder in `taskList.items` ein, **die gelöschte `DayAssignment` wird aber nirgends wiederhergestellt**.
- **Auswirkung & Reproduktion:**
  - Eine Aufgabe ohne Fälligkeit (und ohne Zeitblock) in `Planen` auf Heute legen → über Kontextmenü oder Editor abhaken → auf „Rückgängig“ tippen.
  - Die Kapsel verschwindet, **die Aufgabe erscheint in `Planen` nicht mehr** (sie landet still in „Ungeplant“). Aus Nutzersicht wirkt „Rückgängig“ komplett wirkungslos.
- **Lösungsvorschlag:**
  - In `PlanningModel.pruneAssignments(open:)` die `taskList.lastCompleted?.id` explizit in `keep` aufnehmen, solange die Undo-Kapsel noch aktiv ist (`if let pending = taskList.lastCompleted?.id { keep.insert(pending) }`), **oder** den vorherigen `PlanDay` beim Abhaken sichern und in `onCompletionChanged(id, false)` wiederherstellen.
  - Zusätzlich bei `dismissUndo()` (Ablauf der 5 s) optional erneut prunen bzw. beim nächsten regulären `reload()` aufräumen lassen.
- **Tests:** Unit-Test in `PlanningModelTests`: Aufgabe auf Tag einplanen → `taskList.complete(id)` → `planning.reload()` → `taskList.undoComplete()` → `planning.reload()` → `planStore.assignment(for: id)` ist weiterhin vorhanden und die Aufgabe steht wieder in `plan.assigned`.

---

### `UNDO-2` [Hoch · Code-nachgewiesen] `PlanView` verschluckt sämtliche Fehler von `undoComplete()` und lässt `BibleSessionAccessoryBar` die `UndoCapsule` überlagern

- **Dateien & Zeilen:**
  - `app/Tagwerk/Tasks/TaskListModel.swift:287-295, 316-325`
  - `app/Tagwerk/Planning/PlanView.swift:74-84, 99, 123, 177-179, 224-226`
  - `app/Tagwerk/App/RootView.swift:90-98`
- **Ursache A — Verschluckte Fehler:**
  1. `TaskListModel.undoComplete()` setzt `lastCompleted = nil` (Zeile 289), **bevor** `writeUndo(...)` die Quelle kontaktiert.
  2. Schlägt `writeUndo` fehl (z. B. GitHub offline/Netzwerkfehler, zweiter Versionskonflikt, `notFound`, EventKit-Fehler), wird `taskList.lastError` gesetzt und `nil` zurückgegeben.
  3. `PlanView.hasError` (`PlanView.swift:224-226`) prüft ausschließlich `model.lastError` (`PlanningModel.lastError`) — **`environment.taskList.lastError` wird in `PlanView` nie beobachtet oder angezeigt**.
  4. Effekt: Die Undo-Kapsel verschwindet, die Aufgabe bleibt erledigt, es erscheint keinerlei Fehlermeldung — erst beim späteren Wechsel in den Tab `Aufgaben` oder `Suche` ploppt die veraltete Fehlermeldung unerwartet auf. (Dasselbe gilt für Fehler bei `complete`, `delete`, `reschedule` und `setStatus` aus `PlanView`.)
- **Ursache B — Überlagerung durch `BibleSessionAccessoryBar`:**
  1. `RootView.swift:90-98` zeigt eine `.tabViewBottomAccessory` an, wenn `environment.focus.isRunning || sessionCapsule != nil`.
  2. `PlanView.swift:99` berechnet den unteren Abstand der Kapsel jedoch nur über `environment.focus.isRunning`:
     ```swift
     private var capsuleInset: CGFloat { UndoCapsuleMetrics.bottomInset(focusBarVisible: environment.focus.isRunning) }
     ```
  3. Läuft eine Bible-Study-Sitzung (ohne Fokus-Timer), liegt `completeUndo` (und jede andere `PlanView`-Kapsel) auf `bottomInset = 60` direkt auf/hinter der `BibleSessionAccessoryBar`, wodurch die Kapsel verdeckt oder Touches auf „Rückgängig“ abgefangen werden können.
- **Lösungsvorschlag:**
  - `PlanView.hasError` bzw. Alert auf `model.lastError != nil || environment.taskList.lastError != nil` erweitern (wie in `SearchSheet.swift:114-124`) und beim Bestätigen beide zurücksetzen.
  - `UndoCapsuleMetrics.bottomInset(...)` mit `bottomAccessoryVisible: environment.focus.isRunning || environment.notes.latestOpenSession != nil` (bzw. dem gemeinsamen Zustand aus `RootView`) speisen.
- **Tests:** Unit-Test für `UndoCapsuleMetrics` + Prüfung, dass `PlanView` `taskList.lastError` anzeigt; optional bei fehlgeschlagenem `writeUndo` prüfen, ob ein Retry sinnvoll ist oder zumindest der Fehler sichtbar gemeldet wird.

---

### `UNDO-3` [Hoch · Code-nachgewiesen] Wiederkehrende Apple-Erinnerungen: Undo erzeugt Duplikat und löst die Tages-Aufwandsreservierung nie wieder

- **Dateien & Zeilen:**
  - `app/Packages/RemindersKit/Sources/RemindersKit/EventKitGateway.swift:132-151`
  - `app/Tagwerk/Tasks/TaskListModel.swift:287-325`
  - `app/Tagwerk/Planning/PlanningModel.swift:320-344, 918-926`
- **Ursache:**
  1. **EventKit-Duplikat:** Beim Abhaken einer wiederkehrenden `EKReminder` (`reminder.isCompleted = true`) markiert EventKit das aktuelle Objekt als erledigt und erzeugt intern eine **neue** `EKReminder` mit neuer `calendarItemIdentifier` für das nächste Vorkommen. `undoComplete()` ruft lediglich `apply(isCompleted: .set(false))` auf der alten ID auf, ohne das neu erzeugte Folge-Vorkommen zu entfernen — es stehen danach **beide** Vorkommen offen in Erinnerungen und in Tagwerk.
  2. **Aufwand bleibt dauerhaft als „erledigt“ gesperrt:** `PlanningModel.didChangeCompletion(_:isCompleted:)` (`PlanningModel.swift:918-926`) beginnt mit:
     ```swift
     guard recurringTaskIDs.contains(id) else { return }
     ```
     Durch den sofortigen `PlanningModel.reload()` nach dem Abhaken wurde `recurringTaskIDs` bereits aus den offenen Erinnerungen neu berechnet — die abgehakte `id` ist darin **nicht mehr enthalten** (dort steht nur die neue ID des Folge-Vorkommens). Wenn `undoComplete()` danach `didChangeCompletion(id, isCompleted: false)` aufruft, greift das `guard` und `efforts.unmarkDone(task: id, day: today)` wird **nie ausgeführt**.
- **Lösungsvorschlag:**
  - In `PlanningModel.didChangeCompletion(_:isCompleted:)`: Bei `isCompleted == false` `efforts.unmarkDone(task: id, day: today)` nicht von `recurringTaskIDs.contains(id)` abhängig machen (bzw. prüfen, ob in `efforts` überhaupt ein Done-Eintrag für `(id, today)` existiert).
  - Für das EventKit-Duplikat bei wiederkehrenden Erinnerungen: Entweder beim Abhaken einer wiederkehrenden Erinnerung die unmittelbar entstandene Folge-Erinnerung identifizieren (gleiche Liste, gleicher Titel, gleiche Wiederholungsregel, `creationDate >= completedAt`) und beim Undo löschen, oder klar dokumentieren/testen, wie EventKit-Wiederholungen rückgängig gemacht werden.

---

### `UNDO-4` [Hoch · Code-nachgewiesen] Wiederkehrende lokale Aufgaben: Drei separate Fehler beim Rückgängigmachen

- **Dateien & Zeilen:**
  - `app/Tagwerk/Tasks/TaskListModel.swift:301-325` (`writeUndo`)
  - `app/Tagwerk/Tasks/TaskListView.swift:378-386`, `app/Tagwerk/Planning/PlanView.swift:74-84`, `app/Tagwerk/Search/SearchSheet.swift:136-144`
  - `app/Tagwerk/Persistence/LocalTaskProvider.swift:60-85`
- **Ursachen:**
  1. **Konflikt-Retry falsch (`TaskListModel.swift:308`):** Im `catch TaskWriteError.conflict(let current)` prüft `writeUndo`:
     ```swift
     guard current.isCompleted else {
         nextGeneration(for: id.source)
         return current
     }
     ```
     Eine wiederkehrende lokale Aufgabe bleibt nach dem Abhaken eines Vorkommens aber **offen** (`isCompleted == false`, `LocalTaskProvider.swift:61-68`). Tritt zwischen Abhaken und Undo ein Konflikt auf, hält `writeUndo` die Aufgabe fälschlich für „bereits wieder geöffnet“ und bricht ohne Retry ab — die Fälligkeit bleibt vorgerückt.
  2. **Timer- und Identitätskollision (`.id(completed.id)`):** Alle drei Views (`TaskListView`, `PlanView`, `SearchSheet`) verwenden `.id(completed.id)` statt z. B. `.id("\(completed.id.key)-\(completed.version)")` und prüfen `onExpire` gegen `lastCompleted?.id == completed.id`. Hakt der Nutzer eine wiederkehrende Aufgabe innerhalb von 5 Sekunden zweimal ab, ändert sich `completed.id` nicht: der `.task`-Timer und der Fortschrittsring starten nicht neu, und das erste `onExpire` schließt die zweite Undo-Kapsel vorzeitig.
  3. **Stiller No-Op in `LocalTaskProvider.undoLastOccurrence` (`LocalTaskProvider.swift:77-85`):** Passt `last.revision == task.revision - 1` nicht mehr oder fehlt die Wiederholung, kehrt die Methode still zurück, ohne `due`/`count` zurückzusetzen und ohne Fehler zu werfen — während `apply` (`Zeile 52`) dennoch `task.revision += 1` erhöht hat.
- **Lösungsvorschlag:**
  - In `writeUndo`: unterscheiden, ob das ursprünglich abgehakte Item bereits `completed.isCompleted == false` war (wiederkehrendes Vorkommen), und in dem Fall keinen „already open“-Kurzschluss nehmen.
  - Für `UndoCapsule`: eine eindeutige Undo-Token-ID (z. B. `struct CompletedUndo { let token = UUID(); let item: TaskItem }`) in `TaskListModel` statt `TaskItem?` verwenden, und `.id(undo.token)` + `lastCompleted?.token == undo.token` nutzen.
  - In `LocalTaskProvider.undoLastOccurrence`: bei veralteter Revision nicht still die Revision hochzählen, sondern entweder `TaskWriteError.conflict` werfen oder das `revision += 1` erst nach erfolgreicher Prüfung ausführen.

---

### `UNDO-5` [Mittel · Code-nachgewiesen] Geteiltes `taskList.lastCompleted` über mehrere gleichzeitig gemountete Views + fehlende Undo-Kapsel über Sheets und gepushten Seiten

- **Dateien & Zeilen:**
  - `app/Tagwerk/App/RootView.swift:58-76`
  - `app/Tagwerk/Planning/PlanView.swift:74-84, 123`
  - `app/Tagwerk/Tasks/TaskListView.swift:112, 378-386`
  - `app/Tagwerk/Search/SearchSheet.swift:78, 136-144`
  - `app/Tagwerk/Planning/EntrySheet.swift:156`, `app/Tagwerk/Routines/EveningSheet.swift:199`, `app/Tagwerk/Routines/LeftoverSheet.swift:135`, `app/Tagwerk/Focus/FocusTimerModel.swift:178`, `app/Tagwerk/Projects/ProjectProgressSources+Live.swift:106`
- **Ursache:**
  1. `PlanView` (Tab 0) und `TaskListView` (Tab 1) sind nach dem ersten Tab-Wechsel gleichzeitig im `TabView` gemountet, und `SearchSheet` hängt als Sheet darüber. Alle drei beobachten dasselbe `taskList.lastCompleted`. Beim Abhaken erzeugen sie parallele `UndoCapsule`-Instanzen mit parallelen 5s-Timern und doppelten VoiceOver-Ansagen (`UndoCapsule.swift:36-38`).
  2. Hakt der Nutzer eine Aufgabe in `EntrySheet`, `EveningSheet`, `LeftoverSheet`, `FocusTimerView` oder `ProjectBoardView` ab, wird auf der aktuellen Oberfläche **keine** `UndoCapsule` angezeigt — gleichzeitig läuft der 5-Sekunden-Timer aber auf den darunterliegenden Tabs (`PlanView`/`TaskListView`) bereits ab und löscht `lastCompleted`, bevor der Nutzer das Sheet schließt oder zurücknavigiert.
- **Lösungsvorschlag:**
  - Eine einzige zentrale Undo-Kapsel oder Sichtbarkeits-Filterung (z. B. `lastCompleted` mit Ursprungs-Kontext oder zentraler Timer im `TaskListModel` statt in jeder `UndoCapsule`-View, plus Anzeige auch auf `ProjectBoardView` bzw. nach Schließen von `EntrySheet`/`FocusTimerView`).

---

### `UNDO-6` [Mittel · Laufzeithypothese — am Gerät/Simulator mit Animationen prüfen] `UndoCapsule` kombiniert nicht-interaktives `.glassEffect(.regular)` mit verschachteltem `.buttonStyle(.glass)` (durch `UITestMode` verdeckt)

- **Dateien & Zeilen:**
  - `app/Tagwerk/Tasks/UndoCapsule.swift:24-49, 66-86`
  - `app/Tagwerk/Tasks/TaskListView.swift:111-115` (`AnyView` in `.safeAreaInset(edge: .bottom)`)
  - `app/Tagwerk/App/TagwerkApp.swift:25` (`UIView.setAnimationsEnabled(false)` im UI-Test)
  - `app/Tagwerk/Tasks/UndoCapsule.swift:46` (`guard !voiceOverEnabled, !UITestMode.isActive else { return }`)
- **Befund:**
  - `UndoCapsule.swift:32` ist die **einzige** Stelle in der gesamten App, die `.glassEffect(.regular, in: .rect(cornerRadius: 26))` **ohne `.interactive()`** verwendet (alle anderen Stellen — `AssistantButton.swift:19`, `PageControls.swift:17`, `NoteAssistantButton.swift:64` — setzen `.interactive()`), und verschachtelt darin direkt einen `Button` mit `.buttonStyle(.glass)` (`Zeile 84`) ohne `GlassEffectContainer`, kombiniert mit laufender `withAnimation(.linear(duration: duration))`-Animation auf `remaining` (`Zeile 40`).
  - `TaskFlowUITests.testCreateEditCompleteUndo` (`app/TagwerkUITests/TaskFlowUITests.swift:8-34`) kann ein echtes iOS-26/27-Touch-/Animationsproblem hier **nicht** erkennen, da im UI-Testmodus sowohl alle UIKit-Animationen als auch der `.task`-Timer von `UndoCapsule` abgeschaltet sind und nur eine lokale Aufgabe im Tab `Aufgaben` getestet wird.
- **Handlungsanweisung für den Folge-Agenten:**
  - Falls der Nutzer konkret meint, dass **der Tipp auf „Rückgängig“ auf dem iPhone nicht registriert wird**, dies zuerst im Simulator/auf dem Gerät **mit aktiven Animationen und ohne `UITestMode`** prüfen.
  - Unabhängig davon in `TaskListView.swift:112` `AnyView` durch `@ViewBuilder` ersetzen und die `GlassEffect`-Verschachtelung in `UndoCapsule` bereinigen (kein Glas-in-Glas ohne `GlassEffectContainer` bzw. schlichter Button-Style innerhalb der Glas-Kapsel).

---

### `UNDO-7` [Niedrig–Mittel · Code-nachgewiesen] Sekundäre Fehler bei Undo & Wiederöffnen (`TaskActivityStore` und `ProjectBoardView`)

1. **Fehlender Aktivitätseintrag bei Undo (`app/Tagwerk/Tasks/TaskListModel.swift:301-325`):**
   - `write(...)` (`Zeile 543`) und `didSave(...)` (`Zeile 438`) rufen `logActivity(before:after:)` auf; `writeUndo(...)` tut dies nicht. Nach einem Abhaken + „Rückgängig“ bleibt in `TaskActivityStore` ein unrevidierter `.completed`-Eintrag stehen, wodurch Projektfortschritt/Statusverlauf eine falsche Erledigung zählen.
   - **Fix:** In `undoComplete()` / `writeUndo(...)` entweder `.reopened` loggen oder das unmittelbar zuvor geschriebene `.completed` analog zu `planStore.onDayMoveUndone` zurücknehmen.
2. **Erledigte Karten im `ProjectBoardView` lassen sich nicht durch Antippen öffnen (`app/Tagwerk/Projects/ProjectBoardView.swift:215-221`):**
   - `opener(for:)` sucht nur in `environment.taskList.items` (enthält nur offene Aufgaben). Bei erledigten lokalen Aufgaben und Erinnerungen (ohne `fact.url`) gibt `opener(for:)` `nil` zurück; Antippen der Karte tut nichts (Wiederöffnen geht nur per Kontextmenü/Drag).

---

## Teil 2: Alle weiteren offenen Fehler in der App

Alle folgenden 21 Befunde sind direkt am Quellcode verifiziert und nach Schweregrad sortiert.

---

### Kritisch (Datenverlust)

#### `BUG-1` [Kritisch · Datenverlust] Asynchrones Einfügen von Fotos/Zwischenablage überschreibt gesperrte Notiz nach Sperrung/Hintergrund (und verwaist Anhänge bei leeren Notizen)
- **Dateien & Zeilen:**
  - `app/Tagwerk/Notes/NoteEditorView+Attachments.swift:29-49` (`addScan`), `168-176` (`addPhotos`), `178-186` (`addPasted`), `286-294` (`insertReference`)
  - `app/Tagwerk/Notes/NoteEditorView.swift:61-71, 116-120, 177-200, 265-268`
- **Ursache:**
  1. Nutzer öffnet eine entsperrte geschützte Notiz mit bestehendem Text (`text = "Geheim..."`, `isLoaded = true`) und wählt Fotos (`PhotosPicker` → unstrukturierter `Task { await addPhotos(items) }`) oder fügt ein Bild ein (`addPasted`).
  2. Während `await item.loadTransferable(type: Data.self)` bzw. `await Self.imageData(from: provider)` suspendiert (z. B. iCloud-Foto-Download), wechselt die App in den Hintergrund oder `noteLock.lockNow()` sperrt die Notiz (`isConcealed == true`).
  3. `editorBody`'s `.onDisappear` (`NoteEditorView.swift:185-193`) speichert den Text und setzt `@State` zurück: `text = ""`, `lastSavedText = ""`, `isLoaded = false`.
  4. Im Gegensatz zu `addScan` (`Zeile 38`) prüfen `addPhotos` und `addPasted` nach dem `await` **nicht** `guard !wasDeleted, isLoaded else { return }`.
  5. Nach Abschluss des `await` ruft `add(data:)` → `insertReference(_:)` `text.insert("![Bild](...)")` auf dem **geleerten** `text = ""` auf und ruft `saveText()` → `store.updateText(noteID, text: text)` auf — **der gesamte bisherige Text der gesperrten Notiz wird dauerhaft durch die eine Bild-Referenz überschrieben**.
  6. **Sekundärfehler bei leeren Notizen:** Verlässt der Nutzer eine neue leere Notiz, während `addScan`, `addPhotos` oder `addPasted` noch läuft, löscht `onDisappear` (`Zeile 197`) die Notiz via `store.deleteIfEmpty(noteID)`, setzt `isLoaded` aber bei `!isConcealed` **nicht** auf `false`. Der abgeschlossene Task passiert sogar `guard !wasDeleted, isLoaded`, schreibt verwaiste `NoteAttachmentRecord` + Datei auf Platte und `saveText()` verpufft ins Leere.
- **Lösungsvorschlag:**
  - Laufende Attachment-Tasks bei Verschwinden/Sperren abbrechen oder gegen ein Erscheinungs-Token prüfen, und nach jedem `await` in `addPhotos`, `addPasted` und `addScan` strikt `guard !Task.isCancelled, !wasDeleted, isLoaded, store.note(id: noteID) != nil else { return }` prüfen (sowie verhindern, dass `deleteIfEmpty` eine Notiz löscht, solange ein Scan/Foto-Import aktiv ist).
- **Tests:** Unit-Test / Model-Test für Abbruch bei `isConcealed` und bei gelöschter leerer Notiz.

---

### Hoch

#### `BUG-2` [Hoch] `MealItemEditor` + `DecimalField` runden Werte beim Öffnen still ab, zerstören KI-Schätzmarker (`isEstimated`) und haben eine `.onAppear`-Race
- **Dateien & Zeilen:** `app/Tagwerk/Capture/MealSheet.swift:774-902` (vgl. Workaround in `app/Tagwerk/Capture/FoodEditSheet.swift:247-271`)
- **Ursache:**
  1. `DecimalField.onAppear` (`Zeile 889`) setzt `text = value.map { Self.format($0) } ?? ""` (1 Nachkommastelle). Das löst `.onChange(of: text)` (`Zeile 891`) aus und schreibt den auf 1 Nachkommastelle gerundeten Wert sofort zurück in `@Binding var value`.
  2. Öffnet man `MealItemEditor` für einen Posten mit >1 Nachkommastelle (z. B. Open Food Facts oder KI-Schätzung: `protein = 11.37`, `kcal = 239.04`, `salt = 0.15`), werden die Werte schon beim Öffnen überschrieben.
  3. Beim Tippen auf „Übernehmen“ (`Zeile 835`) ergibt `changedValues = kcal != item.kcal || ...` deshalb `true`, selbst wenn nur Name oder Menge geändert wurde → `updated.overridden(...)` löscht `isEstimated`, `kcalMin`, `kcalMax` und speichert gerundete Werte.
  4. Zusätzlich initialisiert `MealItemEditor` die `@State`-Felder erst in `Form.onAppear` (`Zeilen 847-858`) statt in `init`. Läuft `DecimalField.onAppear` vor `Form.onAppear`, rastet `loaded = true` bei `value == nil` ein und die Felder bleiben leer (`"–"`), sodass „Übernehmen“ deaktiviert bleibt.
- **Lösungsvorschlag:** `@State`-Felder in `MealItemEditor.init` initialisieren; in `DecimalField` beim ersten Laden kein unnötiges Zurückschreiben über `.onChange(of: text)` auslösen (Flag oder Vergleich mit formatiertem Initialwert); in `MealItemEditor` analog zu `FoodEditSheet.untouched(...)` unveränderte Werte mit voller Präzision erhalten.

#### `BUG-3` [Hoch] `FoodEditSheet` verwirft `MealConsentSheet` nach Kamera-Etikettfoto ohne vorherige Einwilligung
- **Dateien & Zeilen:** `app/Tagwerk/Capture/FoodEditSheet.swift:193-208, 216-221, 309-320`
- **Ursache:**
  1. Bei `mealEstimationConsent == false` öffnet „Etikett fotografieren“ `CameraPicker` per `.fullScreenCover(isPresented: $showsCamera)`.
  2. Im `onFinish`-Callback (`Zeilen 203-206`) werden **im selben SwiftUI-Update** `showsCamera = false` und `process(image)` → `showsConsent = true` gesetzt.
  3. Das gleichzeitige Schließen eines `.fullScreenCover` und Präsentieren eines `.sheet` führt dazu, dass SwiftUI/UIKit das `.sheet` verwirft. `showsConsent` bleibt `true`, es erscheint kein Einwilligungsdialog und `startReading()` startet nie.
- **Lösungsvorschlag:** Die Auswertung bzw. `showsConsent = true` in `.fullScreenCover(isPresented: $showsCamera, onDismiss: ...)` verschieben (wie bereits in `FoodPickerView.swift:74` umgesetzt).

#### `BUG-4` [Hoch] `NoteField` hängt `.sheet`- und Lifecycle-Modifier an eine `Form`-Zeile (`VStack`) — Sheets öffnen sich nicht, wenn das Textfeld weggescrollt ist
- **Dateien & Zeilen:** `app/Tagwerk/Routines/NoteField.swift:244-329, 356-478` (genutzt in `MorningSheet` und `EveningSheet`)
- **Ursache:**
  1. Alle vier `.sheet`-Modifier (`$creatingTask`, `targetCardID`, `adjustingCardID`, `$asksConsent`) sowie `.onChange(of: environment.routines.sheet)` hängen am `VStack` innerhalb der ersten `Section` von `NoteField`.
  2. Scrollt der Nutzer im `Form` nach unten zu `changeCard` („Vorschläge holen“, „Als Aufgabe anlegen“) oder `suggestionSection` („Ziel wählen“, „Anpassen“), wird die `VStack`-Zelle aus dem Viewport gescrollt und von `UICollectionView` abgebaut (`onDisappear`).
  3. Tippen auf die Buttons setzt zwar den State, aber SwiftUI präsentiert keine `.sheet` von einer unmounted `Form`-Zelle. Schließt der Nutzer das Routine-Sheet im heruntergescrollten Zustand, feuert zudem `.onChange(of: environment.routines.sheet)` nicht (`voice?.cancel()` und `suggestions?.reset()` entfallen).
- **Lösungsvorschlag:** Die `.sheet`- und Sheet-Lifecycle-Modifier aus der `Form`-Zelle auf die Ebene von `MorningSheet` / `EveningSheet` (außerhalb von `Form`) heben.

#### `BUG-5` [Hoch] `EventEditSheet` klemmt `Ende` nicht nach, wenn `Beginn` verschoben wird — Speichern schlägt still fehl und verwirft alle Änderungen
- **Dateien & Zeilen:** `app/Tagwerk/Planning/EventEditSheet.swift:49-50, 81, 87-91, 131-141`
- **Ursache:**
  1. `DatePicker("Ende", selection: $draft.end, in: draft.start...)` begrenzt nur die Picker-Auswahl, verändert `draft.end` aber nicht, wenn `draft.start` über `draft.end` hinaus nach vorne geschoben wird.
  2. Es gibt kein `.onChange(of: draft.start)`; der „Sichern“-Button (`Zeile 90`) bleibt aktiv.
  3. `save(span:)` (`Zeilen 131-141`) ruft `updateEvent`/`createEvent` und direkt danach `dismiss()` ohne Fehlerprüfung auf. EventKit lehnt `startDate > endDate` ab (`EKError.datesInverted`), das Sheet ist aber bereits geschlossen und alle Eingaben sind verloren.
- **Lösungsvorschlag:** `.onChange(of: draft.start)` ergänzen, sodass die bisherige Dauer erhalten bleibt (oder `draft.end = max(draft.end, newStart)`), „Sichern“ bei `draft.end < draft.start` deaktivieren und das Sheet nur bei erfolgreichem Speichern schließen (oder Fehler im Sheet anzeigen).

#### `BUG-6` [Hoch] `PlanningModel.applyPlanning` legt neue Zeitblöcke *vor* der Arbeitstag-Änderung an — neue Blöcke werden sofort verschoben oder gelöscht
- **Dateien & Zeilen:** `app/Tagwerk/Planning/PlanningModel.swift:758-791` (insb. `773-786`); Aufruf aus `app/Tagwerk/Editor/PlannedSection.swift:24-26, 43-46`
- **Ursache:**
  1. `applyPlanning` erzeugt zuerst `edit.newBlocks` (`Zeilen 773-779`, was sie in EventKit speichert und `planStore.assign(task.id, to: newBlockDay)` aufruft) und verarbeitet **danach** erst `if edit.day != edit.originalDay` (`Zeilen 780-786`).
  2. **Fall A (`moveBlocks == true`):** Aufgabe hatte `originalDay = nil`; Nutzer setzt Arbeitstag Dienstag und legt neuen Block am Mittwoch an → `assign(..., to: Tuesday, moveBlocks: true)` verschiebt den gerade angelegten Mittwochs-Block auf Dienstag.
  3. **Fall B (`moveBlocks == false`):** Aufgabe war Montag mit Block; Nutzer wechselt Arbeitstag auf Dienstag, schaltet „Zeitblöcke mitverschieben“ aus und legt einen neuen Block am Dienstag an → `assign(..., to: Tuesday, moveBlocks: false)` ruft `deleteFutureBlocks` auf und **löscht den neu angelegten Dienstags-Block sofort wieder**.
  4. **Fall C (`edit.day == nil`):** `createBlock` weist den Tag des Blocks zu, `planStore.unassign(task.id)` löscht die Zuweisung direkt danach wieder.
- **Lösungsvorschlag:** `edit.day != edit.originalDay` (`assign`/`unassign` inkl. `moveBlocks` für bestehende Blöcke) **vor** `edit.newBlocks` ausführen.

#### `BUG-7` [Hoch] `FocusTimerModel.finish(.keepGoing)` schließt das Fokus-Sheet und verwirft die Folge-Präsentation
- **Dateien & Zeilen:** `app/Tagwerk/Focus/FocusTimerModel.swift:182-190, 241-258, 321-333`; `app/Tagwerk/Focus/FocusTimerView.swift:121-123`; `app/Tagwerk/App/RootView.swift:115-117`
- **Ursache:**
  1. Nach Ende einer Fokus-Phase ruft „Weiter“ `finish(.keepGoing)` auf → `await end(.completed)` gefolgt von `await startFollowUp(of: current)`.
  2. `end(.completed)` setzt `session = nil` und **`isPresented = false`** (`Zeile 328`) und suspendiert über `await activity.end()` und `await notifications.cancel()`.
  3. Während dieser Suspension startet SwiftUI das Schließen des Sheets in `RootView` (mit kurzem Aufblitzen von „Kein Fokus läuft“). Das anschließende `isPresented = true` in `startFollowUp` (`Zeile 248`) ohne Wartezeit wird von SwiftUI verworfen.
- **Lösungsvorschlag:** Parameter `dismissSheet: Bool = true` an `end(_:dismissSheet:)` ergänzen und aus `finish(.keepGoing)` mit `dismissSheet: false` aufrufen, damit das Sheet nahtlos offen bleibt.

#### `BUG-8` [Hoch] `ProjectProgressStore.load(_:force: true)` ignoriert das `force`-Flag, wenn bereits ein älterer Ladevorgang läuft
- **Dateien & Zeilen:** `app/Tagwerk/Projects/ProjectProgressStore.swift:175-180` (vgl. `reloadAfterWrite` in `Zeilen 278-281`); Aufrufer: `ProjectBoardView.swift:49, 57, 67`, `ProjectProgressDetailView.swift:71, 84, 101`
- **Ursache:**
  ```swift
  if let task = running[key] {
      await task.value
      return
  }
  ```
  Läuft bereits ein älterer (vor einer Bearbeitung/Neuanlage gestarteter) Load, wartet `load(reference, force: true)` lediglich auf dessen altes Ergebnis und kehrt zurück, ohne einen neuen Ladevorgang zu starten.
- **Lösungsvorschlag:** Bei `force == true` nach `await task.value` nicht mit `return` abbrechen, sondern den erzwungenen Reload anschließend tatsächlich starten (ggf. Schleife/Koaleszierung für parallele `force`-Aufrufe).

---

### Mittel

#### `BUG-9` [Mittel] Neue Apple-Erinnerungen mit Uhrzeit behalten immer einen unlöschbaren Standard-Alarm zur Fälligkeitszeit — auch bei eigenen oder leeren Erinnerungen
- **Dateien & Zeilen:**
  - `app/Packages/RemindersKit/Sources/RemindersKit/EventKitGateway.swift:164-166, 199-207`
  - `app/Tagwerk/Tasks/NewTaskSheet.swift:282-295`
  - `app/Tagwerk/Reminders/NewTaskReminders.swift:41-47`
  - `app/Tagwerk/Reminders/TaskReminderModel.swift:103-129`
- **Ursache:**
  1. `NewTaskSheet` ruft zuerst `model.create(draft, in: .reminders)` auf. `EventKitGateway.create` fügt bei `due.hasTime` bedingungslos `EKAlarm(absoluteDate: alarmDate)` hinzu (`Zeilen 164-166`).
  2. Danach ruft `NewTaskReminders.save` → `TaskReminderModel.saveAppleReminder` auf. Da noch kein vorheriges `.eventKit`-Override existiert (`previous == nil`), ist `dropped == []` — der automatisch angelegte Fälligkeits-Alarm wird nie entfernt.
  3. Selbst wenn `.before(0, .minutes)` in `removing` stünde, ignoriert `applyAlarmChanges` (`EventKitGateway.swift:203`, `includingAbsolute: false`) absolute Alarme.
- **Auswirkung:** Eine neue Apple-Erinnerung mit Uhrzeit und ausgeschaltetem Standard + leerer Liste (`[]`) oder eigenen Zeiten ohne „Zur Fälligkeitszeit“ löst trotzdem einen unerwünschten Alarm exakt zur Fälligkeitszeit aus.
- **Lösungsvorschlag:** Bei Anlage einer Erinnerung mit eigener Erinnerungsliste entweder den automatischen `alarmDate`-Alarm weglassen (Parameter in `create` / `TaskDraft`) oder diesen in `NewTaskReminders` explizit entfernen.

#### `BUG-10` [Mittel] `PlanningModel.moveTaskWithoutReload` überspringt in der Tagesansicht die Kollisionsprüfung und legt Blöcke bei „Heute“ in die Vergangenheit
- **Dateien & Zeilen:** `app/Tagwerk/Planning/PlanningModel.swift:1544-1593` (insb. `Zeilen 1551, 1574`)
- **Ursache:**
  1. `Zeile 1551`: `let target = days.first { $0.day == day }?.planInput`. In der Tagesansicht (`scope == .day`) enthält `days` nur `[anchor]`. Aufrufer wie `EveningSheet`, `LeftoverSheet` und `AIPlanner` verschieben Aufgaben auf morgen oder andere Tage → `target` ist `nil`, wodurch Kollisionsprüfung und `taken`-Reservierung komplett übersprungen werden und Blöcke auf belegte Termine/Pausen/freie Tage gelegt werden.
  2. `Zeile 1574`: `nextFreeSlot(input, after: targetElapsedHours?.startMinutes ?? 0, minutes: length, fromMinutes: nil)` übergibt `fromMinutes: nil` statt der aktuellen Uhrzeit für `day == today`. Ein auf heute verschobener Block, dessen ursprüngliche Uhrzeit vorbei ist, wird dadurch in die erste freie Lücke des Morgens (in der Vergangenheit) gelegt.
- **Lösungsvorschlag:** Bei `target == nil` auf `await planInputs(in: day...day).first` zurückfallen (pro Zieltag in `moveTasks` cachen) und `fromMinutes: day == today ? minutes(current, from: day.startDate(in: calendar)) : nil` an `nextFreeSlot` übergeben.

#### `BUG-11` [Mittel] `.at(daysBefore:hour:minute:)`-Erinnerungen bei Apple-Erinnerungen verschieben sich beim Ändern/Entfernen der Fälligkeits-Uhrzeit
- **Dateien & Zeilen:** `app/Packages/RemindersKit/Sources/RemindersKit/EventKitGateway.swift:137-140, 286-296`; `app/Tagwerk/Reminders/TaskReminderModel.swift:43-48, 63-72, 103-129`
- **Ursache:**
  1. Eine `.at(daysBefore: 1, hour: 18, minute: 0)`-Erinnerung auf einer 14:00-Erinnerung wird in EventKit als relativer Offset `-72000` (−20 h) abgelegt.
  2. Ändert der Nutzer im Editor nur die Fälligkeits-Uhrzeit (z. B. 14:00 → 10:00) oder schaltet „Uhrzeit“ aus, bleibt `TaskReminderModel.hasChanges == false` → `TaskReminderModel.save` tut nichts.
  3. `EventKitGateway.save` ruft nur `moveAlarms` auf, das ausschließlich `absoluteDate`-Alarme verschiebt. Der relative Offset `-72000` bleibt in EventKit stehen und feuert nun um 14:00 bzw. 04:00 statt um 18:00, während Tagwerk weiterhin „18:00“ anzeigt.
- **Lösungsvorschlag:** Wenn sich bei einer Apple-Erinnerung Uhrzeit oder `hasTime` ändert und ein `.eventKit`-`ReminderOverride` mit `.at(...)` existiert, die betroffenen relativen EventKit-Alarme anhand des alten Ankers entfernen und anhand des neuen Ankers neu schreiben.

#### `BUG-12` [Mittel] Sommer-/Winterzeit-Übergang: `PlanInputDay` mischt Wall-Clock-`hours`/`lunch` mit Elapsed-`blocks`/`events`/`travel`
- **Dateien & Zeilen:** `app/Tagwerk/Planning/PlanningModel.swift:2086-2107, 1697-1708`; `app/Packages/TagwerkCore/Sources/TagwerkCore/AIPlanning.swift:73-85, 1054-1072`; `app/Packages/TagwerkCore/Sources/TagwerkCore/LeftoverPlacement.swift:59-66`
- **Ursache:** `CapacityInput` erhält korrekt `elapsedHours` und `elapsedLunch`, `PlanInputDay` (`Zeilen 2101-2107`) dagegen `wallHours` und `wallLunch` gemeinsam mit elapsed `blocks`, `events` und `travel`. `freeGaps` und `LeftoverPlacement.place` rechnen beides gegeneinander auf.
- **Auswirkung:** An Zeitumstellungstagen weichen `PlanInputDay.availableMinutes`/`freeMinutes` (`eveningEntry`, `leftoverTargetCapacity`, `AIPlanner`) um ±60 Minuten von `CapacityCard` ab, und `placeInFreeBlocks` kann Blöcke um 1 Stunde versetzt oder überlappend platzieren.
- **Lösungsvorschlag:** `PlanInputDay` durchgehend in Elapsed-Minuten halten (oder an der `freeGaps`/`capacity`-Grenze konsistent umrechnen, wie es `moveTaskWithoutReload` bereits tut).

#### `BUG-13` [Mittel] `LockedNotesView` öffnet gelöschte gesperrte Notizen im editierbaren `NoteEditorView` → Zwangsschließung beim ersten Tippen / stilles endgültiges Löschen
- **Dateien & Zeilen:** `app/Tagwerk/Notes/LockedNotesView.swift:20-31`; `app/Tagwerk/Notes/NoteEditorView.swift:176, 197, 271-299`; `app/Tagwerk/Notes/NoteEditorSync.swift:23-28`
- **Ursache:** `LockedNotesView` listet auch Papierkorb-Notizen (`store.notes(.trash).filter(\.isLocked)`) und öffnet sie per `NavigationLink` in `NoteEditorView`. Sobald der Nutzer ein Zeichen ändert und `saveText()` `store.revision` erhöht, liefert `NoteEditorSync.resolution(..., isTrashed: true)` `.close` → der Editor schließt sich abrupt selbst. Löscht der Nutzer den Text und geht zurück, löscht `onDisappear` (`store.deleteIfEmpty`) die Papierkorb-Notiz ohne Rückfrage endgültig.
- **Lösungsvorschlag:** Papierkorb-Zeilen in `LockedNotesView` nicht im Schreib-Editor öffnen (stattdessen Wiederherstellen / Endgültig löschen anbieten oder schreibgeschützte Ansicht).

#### `BUG-14` [Mittel] `NoteEditorView` setzt `previewURL` und transiente Präsentationszustände beim Sperren nicht zurück
- **Dateien & Zeilen:** `app/Tagwerk/Notes/NoteEditorView.swift:30-46, 63-72, 121-147, 177-196`; `app/Tagwerk/App/AppEnvironment.swift:553-556`
- **Ursache:** Beim Hintergrundwechsel sperrt `NoteLock` die Notiz und `NoteLock.onLock` löscht alle QuickLook-Exportdateien (`cleanupExports()`). `NoteEditorView.onDisappear` setzt bei `isConcealed` zwar `text`/`lastSavedText`/`selection`/`isLoaded` zurück, aber **nicht** `previewURL`, `isTakingPhoto`, `inserts`, `isAddingToShopping`, `translation` oder `checkboxTask`. Nach erneutem Entsperren öffnet `.quickLookPreview($previewURL)` sofort eine gelöschte Datei (fehlerhafte Vorschau) bzw. startet unvermittelt Kamera/Sheet neu.
- **Lösungsvorschlag:** Im `if isConcealed`-Block von `NoteEditorView.onDisappear` sämtliche transienten Präsentationszustände zurücksetzen.

#### `BUG-15` [Mittel] `ProjectProgressDetailView` zeigt nach Board-Verschiebungen ohne Status-Abschluss veralteten Statusverlauf (`statusHistory`)
- **Dateien & Zeilen:** `app/Tagwerk/Projects/ProjectProgressDetailView.swift:28-39, 73, 90-98`; `app/Tagwerk/Projects/ProjectProgressStore.swift:269-273`
- **Ursache:** Verschiebt der Nutzer auf `ProjectBoardView` eine GitHub-Karte zwischen offenen Spalten (`Ready` → `In progress`), schreibt `ProjectProgressSources+Live` einen `.statusChanged`-Eintrag in `TaskActivityStore`, und `ProjectProgressStore.move` aktualisiert `states[key]` in place **ohne** `reloadAfterWrite` — `load.fetchedAt` bleibt unverändert. Beim Zurückkehren zu `ProjectProgressDetailView` ändert sich `TimeLoad` (`factsFetchedAt`) nicht, `.task(id: timeLoad)` läuft nicht erneut, und „Änderungen in Tagwerk“ zeigt den alten Stand.
- **Lösungsvorschlag:** `readTime()` auch in `.onAppear` ausführen oder eine `TaskActivityStore.revision` in `TimeLoad` aufnehmen.

#### `BUG-16` [Mittel] `HabitRow` ignoriert den `day`-Parameter von `HabitsSection` — Nachbartags-Vorschau zeigt heutige Daten
- **Dateien & Zeilen:** `app/Tagwerk/Routines/HabitsSection.swift:18, 27, 63-69, 132-135`; `app/Tagwerk/Capture/CaptureView.swift:53-55, 117-120, 151`
- **Ursache:** `HabitsSection` ermittelt `rows` korrekt für `day`, reicht `day` (und die Workouts dieses Tages) aber nicht an `HabitRow` weiter. `HabitRow.stateLine` (`Zeilen 132-135`) liest immer `model.day` und `capture.workouts` (heute). Beim Blättern zwischen Tagen in `Erfassen` zeigt die Vorschau des Nachbartags daher heutige Wasser-/Schritte-/Trainingsdetails unter gestrigen Gewohnheiten.
- **Lösungsvorschlag:** `day: PlanDay` und die Workouts des jeweiligen `DayPageData` an `HabitRow` übergeben und in `stateLine` verwenden.

#### `BUG-17` [Mittel] Wiederherstellen aus `SafetyCopiesView` bindet Passwort-/Ergebnis-Alerts an das verdeckte `BackupSettingsView` und aktualisiert die Liste nicht
- **Dateien & Zeilen:** `app/Tagwerk/Backup/BackupSettingsView.swift:54-74, 155-156, 222-284`; `app/Tagwerk/Backup/SafetyCopiesView.swift:6-10, 65, 100-111`
- **Ursache:** `SafetyCopiesView` liegt auf dem `NavigationStack` über `BackupSettingsView` und ruft bei „Diesen Stand zurückholen“ `onRestore(data)` auf, ohne sich selbst zu schließen. `BackupSettingsView.open(...)` / `restore(...)` setzen `fileAwaitingPassword` und `alertText`, deren `.alert`-Modifier aber auf dem verdeckten `BackupSettingsView` hängen. Zudem wird `@State var copies` in `SafetyCopiesView` nach dem Anlegen der neuen Sicherheitskopie (`saveSafetyCopy()`) nie neu geladen.
- **Lösungsvorschlag:** `SafetyCopiesView` beim Start eines Restore-Vorgangs schließen (`dismiss()`) oder Passwort-/Alert-Handling bzw. Reload sauber auf der aktiven Ebene verankern.

#### `BUG-18` [Mittel] `reloadAfterRestore()` aktualisiert `RoutineStore`, `RoutinesModel` (`focusTaskIDs`), `ReminderOverrideStore` und geplante Benachrichtigungen nicht
- **Dateien & Zeilen:** `app/Tagwerk/Backup/BackupDTOs.swift:2062-2064, 2123-2125`; `app/Tagwerk/Backup/BackupService.swift:267-298`; `app/Tagwerk/App/AppEnvironment.swift:1053-1061`
- **Ursache:** `BackupEntities.restore` ersetzt `RoutineDayRecord`, `EveningChecklistItemRecord`, `FocusMarkRecord` und `ReminderOverrideRecord` direkt im `ModelContext`. `reloadAfterRestore()` lädt danach `notes`, `habits`, `taskList`, `planning`, `shopping` und `capture`, aktualisiert aber weder `routineStore.revision` / `reminderOverrides.revision` noch `routines.syncFocusToPlan()` noch `notifications.scheduleSoon()` / `routineNotifications.reschedule()`.
- **Auswirkung:** Direkt nach einer Wiederherstellung bleiben alte Fokus-Markierungen in `planning.focusTaskIDs` sowie veraltete lokale Benachrichtigungen bis zum nächsten Neustart/Foreground-Wechsel bestehen.
- **Lösungsvorschlag:** `routineStore` und `reminderOverrides` analog zu `FoodStore`/`GoalStore` auf `ModelContext.didSave` reagieren lassen (oder explizite Reload-Methoden aufrufen) und in `reloadAfterRestore()` `routines.syncFocusToPlan()`, `notifications.scheduleSoon()` und `routineNotifications.reschedule()` ausführen.

#### `BUG-19` [Mittel] Historische Zielpläne zeigen unter „Zielstände“ den Tag vor ihrem *Beginn* statt den Tag ihres *Endes*
- **Dateien & Zeilen:** `app/Tagwerk/Settings/GoalPlanView.swift:87-93`; `app/Tagwerk/Settings/GoalPlanEditor.swift:42-45`
- **Ursache:** `GoalPlanView.swift:91` formatiert jeden früheren Plan als:
  ```swift
  Text("Bis \(CaptureText.date(plan.validFrom.adding(days: -1, calendar: ...), ...))")
  ```
  `plan.validFrom` ist jedoch das **Startdatum** dieses früheren Plans, nicht das Startdatum seines Nachfolgers. Beispiel: Plan A ab 20. Okt., Plan B ab 22. Nov. → Plan A wird als „Bis 19. Okt.“ angezeigt statt „Bis 21. Nov.“.
- **Lösungsvorschlag:** Jedes Element aus `earlierPlans` mit dem `validFrom` des unmittelbar neueren Plans paaren (beim jüngsten früheren Plan `editor.plan.validFrom`) und jeweils `- 1 Tag` berechnen.

---

### Niedrig

#### `BUG-20` [Niedrig] `TrendModel.means` mittelt im Zeitraum „Jahr“ Monats-Buckets ungewichtet
- **Dateien & Zeilen:** `app/Tagwerk/Capture/TrendModel.swift:132-136` (vgl. gewichtete Berechnung in `intakeMean` `Zeilen 139-145`)
- **Ursache:** In `TrendPeriod.year` entspricht ein `TrendBucket` einem Monat. Anders als `intakeMean` (gewichtet nach `daysWithEntries`) bildet `means` für Eiweiß, Ballaststoffe und Wasser das einfache arithmetische Mittel über die Monats-Buckets — ein Monat mit 1 erfasstem Tag zählt genauso stark wie ein Monat mit 30 Tagen.
- **Lösungsvorschlag:** Pro-Bucket-Tageszahlen für Eiweiß/Ballaststoffe/Wasser auf `TrendBucket` mitführen und in `means` gewichtet mitteln.

#### `BUG-21` [Niedrig] `AIPlanning.validate` verwirft wirkungslose `dayChanges` ohne `validateBlocks` / `overbookedAfter` neu gegen die ursprüngliche Arbeitszeit zu prüfen
- **Dateien & Zeilen:** `app/Packages/TagwerkCore/Sources/TagwerkCore/AIPlanning.swift:626-656`
- **Ursache:** Erweitert ein KI-Tagesplan die Arbeitszeit (`dayChanges`), um zusätzliche Kapazität für einen Tages-Block neben ungeplanten heute fälligen Aufgaben zu schaffen, wird der Block in `Zeile 638` gegen die erweiterte Kapazität akzeptiert (`overbookedAfter = 0`). In `Zeilen 641-650` werden `dayChanges` dann wegen `!overbooked && !blockOutside` als `.noEffect` entfernt, ohne `validateBlocks` und `overbookedAfter` gegen die ursprünglichen Arbeitszeiten neu zu berechnen — der akzeptierte Block überbucht dann still den Arbeitstag.
- **Lösungsvorschlag:** Beim Entfernen von `dayChanges` in `Zeilen 647-650` `validateBlocks` noch einmal gegen das Input ohne `dayChanges` ausführen.

---

## Teil 3: Empfohlene Arbeits- und PR-Reihenfolge für den Folge-Agenten

Um saubere, übersichtliche Pull Requests zu erhalten und CI-Kapazität zu schonen (`AGENTS.md`: Tests über `scripts/ci-remote-test.py`):

1. **PR 1 — Aufgaben-Undo & Wiederöffnen (`UNDO-1` bis `UNDO-7`):**
   - Zuerst `UNDO-6` (echtes Tippverhalten der `UndoCapsule` mit aktiven Animationen) kurz gegenprüfen, um sicherzustellen, ob neben `UNDO-1`/`UNDO-2`/`UNDO-3`/`UNDO-4` auch ein Touch-/Liquid-Glass-Problem vorliegt.
   - `PlanningModel.pruneAssignments` + `didChangeCompletion`, `PlanView` Error-Alert + `capsuleInset`, `TaskListModel` Undo-Token + `writeUndo` + Activity-Logging, `LocalTaskProvider.undoLastOccurrence`, `UndoCapsule` / `TaskListView` (`@ViewBuilder` statt `AnyView`, saubere Glass-Struktur), `ProjectBoardView` Completed-Opener.
   - Tests: `TaskListModelTests`, `PlanningModelTests`, `TaskFlowUITests` (auch ein Testfall für geplante Aufgabe in `Planen` → Abhaken → Rückgängig).
2. **PR 2 — Kritischer Datenverlust & Notizen-Sperre (`BUG-1`, `BUG-13`, `BUG-14`):**
   - `NoteEditorView+Attachments`, `NoteEditorView`, `LockedNotesView`.
   - Tests: `NoteEditorSyncTests` / `NoteLockTests` / `NoteAttachmentTests`.
3. **PR 3 — Planung, Termine & Erinnerungen (`BUG-5`, `BUG-6`, `BUG-9`, `BUG-10`, `BUG-11`, `BUG-12`):**
   - `EventEditSheet`, `PlanningModel`, `NewTaskSheet`/`NewTaskReminders`/`TaskReminderModel`/`EventKitGateway`, `PlanInputDay` (DST).
   - Tests: `PlanningModelTests`, `EventKitGatewayTests`, `TaskReminderTests`, `LeftoverPlacementTests`.
4. **PR 4 — Erfassen, Routinen, Fokus, Projekte & Backup (`BUG-2`, `BUG-3`, `BUG-4`, `BUG-7`, `BUG-8`, `BUG-15` bis `BUG-21`):**
   - Sinnvoll in 2 kleinere PRs aufteilbar: (a) Capture/Routines/Goals/Trends (`BUG-2`, `BUG-3`, `BUG-4`, `BUG-16`, `BUG-19`, `BUG-20`), (b) Focus/Projects/Backup/AIPlanning (`BUG-7`, `BUG-8`, `BUG-15`, `BUG-17`, `BUG-18`, `BUG-21`).

---

## Teil 4: Geprüfte Bereiche ohne offene Befunde

Im Rahmen des Audits wurden ebenfalls vollständig geprüft und ohne weitere nachweisbare offene Fehler befunden:
- `app/Packages/AIKit/Sources/`
- `app/Packages/GitHubKit/Sources/` (einschließlich `GitHubTaskProvider`, `GitHubWriter`, `GitHubMapping`, `GitHubAPI`, `ProjectsQuery`, `TokenManager`)
- `app/Packages/HealthBridge/Sources/`
- `app/Packages/SecureStore/Sources/`
- `app/Tagwerk/Advice/`
- `app/Tagwerk/Shopping/` (`ShoppingModel`, `ShoppingListView`)
- `app/Tagwerk/Share/` und `app/TagwerkShare/`
- `app/Tagwerk/Voice/`
- `app/Tagwerk/Notifications/` (`NotificationScheduler`, `BackgroundRefresh`)
- `app/TagwerkWidget/`, `app/Tagwerk/Widget/`, `app/Tagwerk/Controls/`, `app/Tagwerk/Intents/`
- `app/Tagwerk/Setup/`, `app/Tagwerk/GitHub/`
