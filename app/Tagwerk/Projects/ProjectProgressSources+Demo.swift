import Foundation
import TagwerkCore

/// The items of the demo projects. A reference type, so that the demo `move` can change what the demo `facts` return afterwards.
@MainActor
private final class DemoItems {
    var facts: [String: [ProjectItemFact]]

    init(_ facts: [String: [ProjectItemFact]]) {
        self.facts = facts
    }
}

extension ProjectProgressSources {
    /// Fixed projects for the UI test mode: no network, no EventKit, and the same numbers on every run (all dates count back from `now`).
    /// With `gitHubIssues` the cards of "Beispiel-Projekt" are backed by invented GitHub issues (`-TagwerkUITestGitHubTasks`): the issues
    /// are taken from the cards, and the cards follow what happens to the issues (completing, reopening) when the project is read again.
    @MainActor
    static func demo(now: @escaping () -> Date, gitHubIssues: DemoGitHubIssues? = nil,
                     includeGitHub: Bool = true) -> ProjectProgressSources {
        let calendar = Calendar.tagwerk
        func ago(_ days: Int, hour: Int = 10) -> Date {
            let day = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now())) ?? now()
            return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        }
        func due(_ days: Int) -> DueDate {
            DueDate(date: calendar.date(byAdding: .day, value: days, to: now()) ?? now(), includeTime: false, calendar: calendar)
        }
        // The board of "Beispiel-Projekt" looks like a mirrored GitHub view (#355): the column field "Status" with the colours of GitHub.
        let statusOptions = [ProjectBoardOption(id: "O_backlog", name: "Backlog", color: .gray),
                             ProjectBoardOption(id: "O_ready", name: "Ready", color: .blue),
                             ProjectBoardOption(id: "O_progress", name: "In progress", color: .yellow),
                             ProjectBoardOption(id: "O_blocked", name: "Blocked", color: .red),
                             ProjectBoardOption(id: "O_review", name: "Review", color: .purple),
                             ProjectBoardOption(id: "O_done", name: "Done", color: .green)]
        let statusField = ProjectBoardColumnField(id: "F_status", name: "Status", kind: .singleSelect, isStatus: true, options: statusOptions)
        let priorityOptions = [ProjectBoardOption(id: "P_1", name: "P1", color: .red), ProjectBoardOption(id: "P_2", name: "P2", color: .orange),
                               ProjectBoardOption(id: "P_3", name: "P3", color: .gray)]
        let boardLayout = ProjectBoardLayout(
            kind: .field(statusField), canMove: true,
            cardFields: [ProjectBoardCardField(kind: .assignees, name: "Assignees"), ProjectBoardCardField(kind: .labels, name: "Labels"),
                         ProjectBoardCardField(kind: .value, name: "Priority", fieldID: "F_priority"),
                         ProjectBoardCardField(kind: .due, name: "Due date"), ProjectBoardCardField(kind: .estimate, name: "Estimate (h)")],
            viewName: "Board")
        func item(_ id: String, _ title: String, created: Int, closed: Int? = nil, notPlanned: Bool = false, due: DueDate? = nil,
                  status: String? = nil, blockedBy: Int = 0, blocking: Int = 0, number: Int? = nil,
                  estimate: Int? = nil, board: Bool = false, assignees: [String] = [], labels: [String] = [], priority: Int? = nil,
                  canClose: Bool = true) -> ProjectItemFact {
            var fact = ProjectItemFact(id: id, title: title, number: number, createdAt: ago(created), closedAt: closed.map { ago($0) },
                                       state: closed == nil ? .open : (notPlanned ? .closedNotPlanned : .completed), due: due, status: status,
                                       assignees: assignees, openBlockedByCount: blockedBy, openBlockingCount: blocking,
                                       estimateMinutes: estimate)
            guard board else { return fact }
            fact.projectItemID = "PVTI_\(id)"
            fact.canClose = canClose
            fact.canReopen = true
            fact.labels = labels
            fact.repository = "melvinmng/tagwerk-beispiel"
            if let option = statusOptions.first(where: { $0.name == status }) {
                fact.values.append(ProjectCardValue(fieldID: statusField.id, content: .option(id: option.id, name: option.name, color: option.color)))
            }
            if let priority, priority >= 1, priority <= priorityOptions.count {
                let option = priorityOptions[priority - 1]
                fact.priorityRank = priority
                fact.values.append(ProjectCardValue(fieldID: "F_priority", content: .option(id: option.id, name: option.name, color: option.color)))
            }
            return fact
        }
        let tagwerk = ProjectProgressReference(kind: .gitHubProject, id: "PVT_demo_tagwerk", title: "Beispiel-Projekt")
        let home = ProjectProgressReference(kind: .remindersList, id: "demo-list-home", title: "Privat & Haushalt")
        let studies = ProjectProgressReference(kind: .remindersList, id: "demo-list-studies", title: "Studium")
        let local = ProjectProgressReference.local(title: "Lokal")
        let items = DemoItems([
            tagwerk.key: [
                item("t1", "Strichcode-Scan", created: 40, closed: 25, status: "Done", number: 319, board: true),
                item("t2", "Wochenrückblick", created: 38, closed: 20, status: "Done", number: 320, board: true),
                item("t3", "Suche in Einstellungen", created: 30, closed: 12, status: "Done", number: 331, board: true),
                item("t4", "Doppelte Anfrage", created: 28, closed: 27, notPlanned: true, number: 322, board: true),
                item("t5", "Projektfortschritt", created: 14, due: due(10), status: "In progress", number: 332, estimate: 240, board: true,
                     assignees: ["melvinmng"]),
                item("t6", "App-Sperre im Fokus-Modus", created: 12, due: due(-3), status: "Blocked", blockedBy: 1, number: 236, board: true,
                     assignees: ["melvinmng"], canClose: false),
                item("t7", "Zugangsdaten erneuern", created: 11, blocking: 2, number: 240, board: true, assignees: ["melvinmng"]),
                item("t8", "Sprachmodell wechseln", created: 9, due: due(5), status: "Ready", number: 301, estimate: 120, board: true,
                     assignees: ["melvinmng"], labels: ["ai"], priority: 2),
                item("t9", "Begrüßung überarbeiten", created: 5, closed: 2, status: "Done", number: 338, board: true),
                item("t10", "Widget-Größen prüfen", created: 3, status: "Ready", number: 341, estimate: 90, board: true,
                     labels: ["widget"], priority: 3),
            ],
            home.key: [
                item("h1", "Steuerunterlagen sortieren", created: 30, closed: 22),
                item("h2", "Fenster putzen", created: 20, closed: 6),
                item("h3", "Versicherung kündigen", created: 9, due: due(-1)),
                item("h4", "Geschenk besorgen", created: 4, due: due(7)),
            ],
            studies.key: [
                item("s1", "Literatur sichten", created: 60, closed: 40),
                item("s2", "Exposé schreiben", created: 45, closed: 30),
                item("s3", "Betreuer anschreiben", created: 40, due: due(-20)),
                item("s4", "Gliederung abstimmen", created: 36),
            ],
            local.key: [
                item("l1", "Kopfhörer reparieren", created: 8, closed: 1),
                item("l2", "Notizen sortieren", created: 2),
            ],
        ])
        let references = includeGitHub ? [tagwerk, home, studies, local] : [home, studies, local]
        gitHubIssues?.seed(from: items.facts[tagwerk.key] ?? [])
        // Time of the demo project "Beispiel-Projekt", all inside the last three weeks and before now, so the numbers are the same
        // on every run: planned 3 h + 2 h + 2 h = 7 h (one block was cut at completion: planned until 12:00, ended 11:00),
        // invested 2 h (the cut block up to the completion of #320) + 1 h + 1 h (two focus sessions) = 4 h.
        func githubKey(_ id: String) -> String { TaskID(source: .github, rawValue: id).key }
        func at(_ days: Int, _ hour: Int) -> Date { ago(days, hour: hour) }
        let timeInputs = ProjectTimeInputs(
            blocks: [
                ProjectTimeBlock(taskKey: githubKey("t2"), start: at(18, 9), end: at(18, 11), plannedEnd: at(18, 12)),
                ProjectTimeBlock(taskKey: githubKey("t5"), start: at(14, 9), end: at(14, 11)),
                ProjectTimeBlock(taskKey: githubKey("t5"), start: at(9, 14), end: at(9, 16)),
            ],
            focus: [
                ProjectFocusSpan(taskKey: githubKey("t5"), start: at(9, 14), end: at(9, 15)),
                ProjectFocusSpan(taskKey: githubKey("t5"), start: at(3, 10), end: at(3, 11)),
            ],
            completions: [ProjectCompletion(taskKey: githubKey("t2"), completedAt: at(18, 11), countsBlocks: true)])
        // The local activity log of the demo project, all in the last ten days. Task #338 (completed two days ago) and the two moves
        // of #332 give fixed times in a Status: "In progress" 20 h + 72 h = 3.8 days (shown as 4 Tage), "Review" 52 h (2 Tage); hours are chosen
        // away from the boundary between two day counts, so a change of the clock (daylight saving time) cannot move them. The stretch of
        // #332 in "Ready" runs until now, so its length is not fixed.
        func entry(_ kind: TaskActivityKind, _ id: String, _ days: Int, hour: Int = 10, from: String? = nil, to: String? = nil) -> TaskActivityEntry {
            TaskActivityEntry(kind: kind, taskKey: githubKey(id), title: id, from: from, to: to, projectKeys: [tagwerk.key],
                              occurredAt: ago(days, hour: hour))
        }
        var activity = [
            entry(.statusChanged, "t5", 9, from: "Ready", to: "In progress"),
            entry(.statusChanged, "t5", 6, from: "In progress", to: "Ready"),
            entry(.statusChanged, "t9", 5, from: "Ready", to: "In progress"),
            entry(.statusChanged, "t9", 4, hour: 6, from: "In progress", to: "Review"),
            entry(.reopened, "t10", 3),
            entry(.rescheduled, "t5", 7, from: "2026-11-20", to: "2026-12-04"),
            entry(.replanned, "t5", 5, from: "2026-11-20", to: "2026-11-23"),
            entry(.replanned, "t8", 4, from: "2026-11-23", to: "2026-11-27"),
        ]
        if UITestMode.isActive && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestManyStatusGroups") {
            for index in 1...7 {
                activity.append(entry(.statusChanged, "t5", 22 - index, from: "Extra \(index)", to: "Phase \(index)"))
            }
        }
        return ProjectProgressSources(
            catalog: { ProjectCatalog(references: references, gitHubConnected: includeGitHub, remindersAccess: true) },
            facts: { reference in
                guard var facts = items.facts[reference.key] else { throw ProjectLoadFailure.other }
                // "Beispiel-Projekt" has the board of a GitHub view; the other projects show open and done.
                let layout = reference.key == tagwerk.key
                    ? boardLayout : ProjectFactsMapping.completionLayout(for: reference.kind, canMove: true)
                if reference.key == tagwerk.key, let gitHubIssues {
                    facts = gitHubIssues.reconciled(facts, layout: layout, completedColumn: .option(id: "O_done"),
                                                    reopenedColumn: .option(id: "O_ready"))
                }
                return ProjectFactsLoad(facts: facts, fetchedAt: now(), layout: layout)
            },
            time: { _, _ in timeInputs },
            activity: { [activity] in activity },
            move: { reference, move, layout in
                // Two fixed cases for the UI tests: the card "Widget-Größen prüfen" (t10) cannot be moved to "Blocked" without a
                // connection; "App-Sperre im Fokus-Modus" (t6) has no right to close its issue, which the rules report before this runs.
                if reference.key == tagwerk.key, move.fact.id == "t10", move.to == .option(id: "O_blocked") { throw ProjectMoveFailure.offline }
                // A move into or out of "Done" closes or reopens the issue behind the card.
                if reference.key == tagwerk.key, let change = move.stateChange {
                    gitHubIssues?.setCompleted(change == .close, rawValue: move.fact.id)
                }
                // The demo keeps the move, so a project that is read again after it shows the card where it was put.
                items.facts[reference.key] = ProjectBoardRules.applying(move, to: items.facts[reference.key] ?? [], layout: layout, now: now())
            })
    }
}
