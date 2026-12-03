import Foundation
import GitHubKit
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct ProjectFactsMappingTests {
    private let created = Date(timeIntervalSince1970: 1_790_000_000)
    private let closed = Date(timeIntervalSince1970: 1_791_000_000)

    private func record(state: ProjectItemState = .open, blockedBy: Int = 0) -> ProjectItemRecord {
        ProjectItemRecord(issueID: "I_1", number: 7, repository: "octo/repo", title: "Titel", url: URL(string: "https://github.com/octo/repo/issues/7")!,
                          state: state, createdAt: created, closedAt: state == .open ? nil : closed, assignees: ["anna"], status: "Blocked",
                          due: DueDate(year: 2026, month: 12, day: 1), openBlockedByCount: blockedBy, openBlockingCount: 2)
    }

    @Test func gitHub_keepsTheFields() {
        let fact = ProjectFactsMapping.fact(record(blockedBy: 1), loadedTaskKeys: [])
        #expect(fact.id == "I_1" && fact.number == 7 && fact.title == "Titel")
        #expect(fact.createdAt == created && fact.closedAt == nil)
        #expect(fact.assignees == ["anna"] && fact.status == "Blocked")
        #expect(fact.openBlockedByCount == 1 && fact.openBlockingCount == 2)
        #expect(fact.isBlocked && fact.isBlocker)
    }

    // MARK: Board layout (#355)

    private static func field(_ id: String, _ name: String, _ dataType: String, options: [ProjectBoardConfig.Option] = []) -> ProjectBoardConfig.Field {
        ProjectBoardConfig.Field(id: id, name: name, dataType: dataType, options: options)
    }

    private static let boardFields = [
        field("F_title", "Title", "TITLE"), field("F_assignees", "Assignees", "ASSIGNEES"), field("F_labels", "Labels", "LABELS"),
        field("F_status", "Status", "SINGLE_SELECT", options: [
            ProjectBoardConfig.Option(id: "O_back", name: "Backlog", color: "GRAY"), ProjectBoardConfig.Option(id: "O_done", name: "Done", color: "GREEN"),
            ProjectBoardConfig.Option(id: "O_new", name: "Neu", color: "TEAL"),
        ]),
        field("F_prio", "Priority", "SINGLE_SELECT", options: [
            ProjectBoardConfig.Option(id: "P_1", name: "P1", color: "RED"), ProjectBoardConfig.Option(id: "P_2", name: "P2", color: "ORANGE"),
        ]),
        field("F_sprint", "Sprint", "ITERATION", options: [
            ProjectBoardConfig.Option(id: "IT_5", name: "Sprint 5"), ProjectBoardConfig.Option(id: "IT_6", name: "Sprint 6"),
        ]),
        field("F_due", "Due date", "DATE"), field("F_est", "Estimate (h)", "NUMBER"), field("F_start", "Start", "DATE"),
        field("F_notes", "Notes", "TEXT"), field("F_reviewers", "Reviewers", "REVIEWERS"), field("F_multi", "Areas", "MULTI_SELECT"),
        field("F_created", "Created", "CREATED"), field("F_milestone", "Milestone", "MILESTONE"), field("F_parent", "Parent issue", "PARENT_ISSUE"),
        field("F_sub", "Sub-issues progress", "SUB_ISSUES_PROGRESS"), field("F_prs", "Linked pull requests", "LINKED_PULL_REQUESTS"),
        field("F_repo", "Repository", "REPOSITORY"), field("F_type", "Type", "ISSUE_TYPE"),
    ]

    private func config(canWrite: Bool = true, fields: [ProjectBoardConfig.Field] = ProjectFactsMappingTests.boardFields,
                        views: [ProjectBoardConfig.View]) -> ProjectBoardConfig {
        ProjectBoardConfig(canWrite: canWrite, fields: fields, views: views)
    }

    private func boardView(_ number: Int = 2, name: String = "Board", column: String? = "F_status",
                           fields: [String] = ["F_title", "F_assignees", "F_labels", "F_prio", "F_due"]) -> ProjectBoardConfig.View {
        ProjectBoardConfig.View(number: number, name: name, layout: "BOARD_LAYOUT", columnFieldID: column, fieldIDs: fields)
    }

    private let tableView = ProjectBoardConfig.View(number: 1, name: "Tabelle", layout: "TABLE_LAYOUT", columnFieldID: nil, fieldIDs: ["F_title"])

    @Test func layout_mirrorsTheFirstBoardView() {
        let later = boardView(5, name: "Zweites Board", column: "F_prio")
        let layout = ProjectFactsMapping.layout(config(views: [tableView, later, boardView(2, name: "Erstes Board")]))
        #expect(layout.viewName == "Erstes Board" && layout.canMove)
        let column = layout.columnField
        #expect(column?.id == "F_status" && column?.name == "Status" && column?.kind == .singleSelect && column?.isStatus == true)
        #expect(column?.options == [ProjectBoardOption(id: "O_back", name: "Backlog", color: .gray),
                                    ProjectBoardOption(id: "O_done", name: "Done", color: .green),
                                    ProjectBoardOption(id: "O_new", name: "Neu", color: nil)], "a colour GitHub adds later has no dot")
        #expect(layout.cardFields.map(\.kind) == [.assignees, .labels, .value, .due], "in the order of the view, without title and column field")
        #expect(layout.cardFields[2] == ProjectBoardCardField(kind: .value, name: "Priority", fieldID: "F_prio"))
    }

    @Test func layout_columnFieldMayBeAnotherSingleSelectOrAnIteration() {
        let priority = ProjectFactsMapping.layout(config(views: [boardView(column: "F_prio", fields: ["F_status", "F_prio", "F_due"])]))
        #expect(priority.columnField?.id == "F_prio" && priority.columnField?.isStatus == false && priority.columnField?.kind == .singleSelect)
        #expect(priority.cardFields.map(\.name) == ["Status", "Due date"], "the column field is no card field")
        let sprint = ProjectFactsMapping.layout(config(views: [boardView(column: "F_sprint")]))
        #expect(sprint.columnField?.kind == .iteration && sprint.columnField?.isStatus == false)
        #expect(sprint.columnField?.options == [ProjectBoardOption(id: "IT_5", name: "Sprint 5"), ProjectBoardOption(id: "IT_6", name: "Sprint 6")])
    }

    @Test func layout_fallsBackToStatusWhenTheViewHasNoColumnField() {
        // No grouped field, or one that cannot be columns (text, date): the field "Status" and still the fields of the view.
        for column in [nil, "F_notes", "F_due", "F_missing"] {
            let layout = ProjectFactsMapping.layout(config(views: [boardView(column: column)]))
            #expect(layout.columnField?.id == "F_status" && layout.columnField?.isStatus == true, "column \(column ?? "nil")")
            #expect(layout.cardFields.map(\.kind) == [.assignees, .labels, .value, .due])
            #expect(layout.viewName == "Board")
        }
    }

    @Test func layout_withoutABoardViewUsesStatusAndTheDefaultCardFields() {
        let layout = ProjectFactsMapping.layout(config(views: [tableView]))
        #expect(layout.columnField?.id == "F_status" && layout.viewName == nil && layout.canMove)
        #expect(layout.cardFields.map(\.kind) == [.assignees, .due, .estimate])
        #expect(ProjectFactsMapping.layout(config(views: [])).columnField?.id == "F_status")
    }

    @Test func layout_withoutAnyColumnFieldIsCompletionAndReadOnly() {
        let fields = ProjectFactsMappingTests.boardFields.filter { $0.id != "F_status" }
        let layout = ProjectFactsMapping.layout(config(fields: fields, views: [boardView(column: nil)]))
        #expect(layout.kind == .completion && !layout.canMove && layout.viewName == nil)
        #expect(layout.cardFields.map(\.kind) == [.assignees, .due, .estimate])
        // A field named "Status" that is no single select does not count.
        let odd = ProjectFactsMappingTests.boardFields.filter { $0.id != "F_status" } + [Self.field("F_s2", "Status", "TEXT")]
        #expect(ProjectFactsMapping.layout(config(fields: odd, views: [])).kind == .completion)
    }

    @Test func layout_mapsDueAndEstimateFieldsToTheirOwnKinds() {
        let layout = ProjectFactsMapping.layout(config(views: [boardView(fields: ["F_due", "F_est", "F_start", "F_notes"])]))
        #expect(layout.cardFields.map(\.kind) == [.due, .estimate, .value, .value])
        #expect(layout.cardFields.map(\.name) == ["Due date", "Estimate (h)", "Start", "Notes"])
        #expect(layout.cardFields.map(\.fieldID) == [nil, nil, "F_start", "F_notes"])
    }

    @Test func layout_dropsUnsupportedFieldTypes() {
        let all = ["F_title", "F_reviewers", "F_multi", "F_created", "F_status", "F_milestone", "F_parent", "F_sub", "F_prs", "F_repo", "F_type", "F_gone"]
        let layout = ProjectFactsMapping.layout(config(views: [boardView(fields: all)]))
        #expect(layout.cardFields.map(\.kind) == [.milestone, .parentIssue, .subIssuesProgress, .linkedPullRequests, .repository, .issueType])
    }

    @Test func layout_isStatusOnlyForTheStatusField() {
        for column in ["F_prio", "F_sprint"] {
            #expect(ProjectFactsMapping.layout(config(views: [boardView(column: column)])).columnField?.isStatus == false)
        }
        #expect(ProjectFactsMapping.layout(config(views: [boardView(column: "F_status")])).columnField?.isStatus == true)
    }

    @Test func layout_canMoveFollowsViewerCanUpdate() {
        #expect(ProjectFactsMapping.layout(config(canWrite: true, views: [boardView()])).canMove)
        #expect(!ProjectFactsMapping.layout(config(canWrite: false, views: [boardView()])).canMove)
    }

    @Test func priorityOptionIDs_followTheOrderOfTheField() {
        #expect(ProjectFactsMapping.priorityOptionIDs(config(views: [])) == ["P_1", "P_2"])
        #expect(ProjectFactsMapping.priorityOptionIDs(config(fields: [Self.field("F_status", "Status", "SINGLE_SELECT")], views: [])).isEmpty)
        #expect(ProjectFactsMapping.completionLayout(for: .gitHubRepository, canMove: false).cardFields.map(\.kind) == [.assignees, .due, .estimate])
        #expect(ProjectFactsMapping.completionLayout(for: .remindersList, canMove: true).cardFields.map(\.kind) == [.due, .estimate])
    }

    // MARK: Board fields (#355)

    @Test func boardDoneNameMatchesGitHubMapping() {
        #expect(ProjectBoardRules.doneName == GitHubMapping.doneStatus)
        for name in ["Done", "done", "DONE", "Done ", "Ready"] {
            #expect(ProjectBoardRules.isDone(name) == GitHubMapping.isDone(name), "\(name)")
        }
    }

    private func fullRecord(priorityOption: String? = "P2 (High)", priorityOptionID: String? = "OPT_p2",
                            colour: String? = "YELLOW") -> ProjectItemRecord {
        ProjectItemRecord(
            issueID: "I_1", number: 7, repository: "octo/repo", title: "Titel", url: URL(string: "https://github.com/octo/repo/issues/7")!,
            state: .open, createdAt: created, closedAt: nil, isArchived: true, itemID: "PVTI_1", priority: priorityOption,
            priorityOptionID: priorityOptionID,
            fieldValues: [
                ProjectItemFieldRecord(fieldID: "F_status", fieldName: "Status", content: .option(id: "OPT_ip", name: "In progress", color: colour)),
                ProjectItemFieldRecord(fieldID: "F_sprint", fieldName: "Sprint", content: .iteration(id: "IT_4", title: "Sprint 4")),
                ProjectItemFieldRecord(fieldID: "F_points", fieldName: "Points", content: .number(3.5)),
                ProjectItemFieldRecord(fieldID: "F_day", fieldName: "Start", content: .date(DueDate(year: 2026, month: 12, day: 24))),
                ProjectItemFieldRecord(fieldID: "F_owner", fieldName: "Owner", content: .text("Sven")),
            ],
            labels: ["bug"], milestone: "Release 1.2", issueType: "Task", parentNumber: 9, parentTitle: "Epic", subIssuesTotal: 5,
            subIssuesCompleted: 3, linkedPullRequests: [41, 44], viewerCanClose: true, viewerCanReopen: true)
    }

    @Test func fact_carriesItemIDArchivedValuesAndPermissions() {
        let fact = ProjectFactsMapping.fact(fullRecord(), loadedTaskKeys: [])
        #expect(fact.projectItemID == "PVTI_1" && fact.isArchived)
        #expect(fact.canClose && fact.canReopen)
        #expect(fact.repository == "octo/repo" && fact.labels == ["bug"] && fact.milestone == "Release 1.2" && fact.issueType == "Task")
        #expect(fact.parent == ProjectIssueLink(number: 9, title: "Epic"))
        #expect(fact.subIssues == ProjectSubIssueProgress(total: 5, completed: 3))
        #expect(fact.linkedPullRequests == [41, 44])
        #expect(fact.values == [
            ProjectCardValue(fieldID: "F_status", content: .option(id: "OPT_ip", name: "In progress", color: .yellow)),
            ProjectCardValue(fieldID: "F_sprint", content: .iteration(id: "IT_4", title: "Sprint 4")),
            ProjectCardValue(fieldID: "F_points", content: .number(3.5)),
            ProjectCardValue(fieldID: "F_day", content: .date(DueDate(year: 2026, month: 12, day: 24))),
            ProjectCardValue(fieldID: "F_owner", content: .text("Sven")),
        ])
        let plain = ProjectFactsMapping.fact(record(), loadedTaskKeys: [])
        #expect(plain.projectItemID == nil && !plain.isArchived && !plain.canClose && !plain.canReopen)
        #expect(plain.parent == nil && plain.subIssues == nil && plain.values.isEmpty)
    }

    @Test func fact_priorityRankFollowsTheOptionOrderOfTheProject() {
        // The project lists its options in its own order: the second option is more important than "P1" in the third place.
        let order = ["OPT_p3", "OPT_p2", "OPT_p1"]
        #expect(ProjectFactsMapping.fact(fullRecord(), loadedTaskKeys: [], priorityOptionIDs: order).priorityRank == 2)
        #expect(ProjectFactsMapping.fact(fullRecord(priorityOption: "P1", priorityOptionID: "OPT_p1"), loadedTaskKeys: [],
                                         priorityOptionIDs: order).priorityRank == 3)
        #expect(ProjectFactsMapping.fact(fullRecord(priorityOption: nil, priorityOptionID: nil), loadedTaskKeys: [],
                                         priorityOptionIDs: order).priorityRank == nil)
    }

    @Test func fact_priorityRankFallsBackToThePNumber() {
        #expect(ProjectFactsMapping.fact(fullRecord(), loadedTaskKeys: []).priorityRank == 2, "no option list: the number of P2")
        #expect(ProjectFactsMapping.fact(fullRecord(priorityOption: "P4 (Low)", priorityOptionID: "OPT_x"), loadedTaskKeys: [],
                                         priorityOptionIDs: ["OPT_a"]).priorityRank == 4, "an option that is not in the list")
        #expect(ProjectFactsMapping.fact(fullRecord(priorityOption: "Urgent", priorityOptionID: "OPT_u"), loadedTaskKeys: []).priorityRank == nil)
    }

    @Test func fact_mapsKnownColoursAndDropsUnknownOnes() {
        func colour(_ name: String?) -> ProjectOptionColor? {
            let fact = ProjectFactsMapping.fact(fullRecord(colour: name), loadedTaskKeys: [])
            guard case .option(_, _, let color)? = fact.values.first?.content else { return nil }
            return color
        }
        for known in ProjectOptionColor.allCases { #expect(colour(known.rawValue.uppercased()) == known) }
        #expect(colour("TEAL") == nil, "a colour GitHub adds later has no entry")
        #expect(colour(nil) == nil)
    }

    @Test func fact_priorityRankOfRemindersAndLocalTasks() throws {
        func reminder(_ ekPriority: Int) -> ReminderRecord {
            ReminderRecord(id: "r", title: "R", notes: nil, due: nil, ekPriority: ekPriority, isCompleted: false, listID: "l", lastModified: nil)
        }
        #expect(ProjectFactsMapping.fact(reminder(1)).priorityRank == 1)
        #expect(ProjectFactsMapping.fact(reminder(5)).priorityRank == 5)
        #expect(ProjectFactsMapping.fact(reminder(0)).priorityRank == nil, "0 is no priority, not the highest")
        let container = try ModelContainerFactory.make(inMemory: true)
        let task = LocalTask(title: "T")
        task.priority = .p2
        container.mainContext.insert(task)
        #expect(ProjectFactsMapping.fact(task).priorityRank == 2)
        task.priority = nil
        #expect(ProjectFactsMapping.fact(task).priorityRank == nil)
    }

    @Test func gitHub_aLoadedTaskCanBeOpenedByItsKey() {
        let key = TaskID(source: .github, rawValue: "I_1").key
        #expect(ProjectFactsMapping.fact(record(), loadedTaskKeys: [key]).taskKey == key)
        #expect(ProjectFactsMapping.fact(record(), loadedTaskKeys: []).taskKey == nil, "a foreign issue is no task of the user")
    }

    @Test func gitHub_carriesTheEstimateAndTheTimeKeyDoesNotDependOnLoadedTasks() {
        let withEstimate = ProjectItemRecord(issueID: "I_9", number: 9, repository: "octo/repo", title: "T",
                                             url: URL(string: "https://github.com/octo/repo/issues/9")!, state: .completed, createdAt: created,
                                             closedAt: closed, estimateMinutes: 90)
        let fact = ProjectFactsMapping.fact(withEstimate, loadedTaskKeys: [])
        #expect(fact.estimateMinutes == 90)
        #expect(fact.taskKey == nil)
        // The key of a closed issue Tagwerk no longer has loaded is still the key its focus sessions and blocks were stored under.
        let keys = ProjectFactsMapping.timeKeys(of: .gitHubProject, facts: [fact, ProjectFactsMapping.fact(record(), loadedTaskKeys: [])])
        #expect(keys == [TaskID(source: .github, rawValue: "I_9").key, TaskID(source: .github, rawValue: "I_1").key])
    }

    @Test func closedDates_ofGitHubItemsUseTheIssueKeyEvenWithoutALoadedTask() {
        let done = ProjectItemFact(id: "I_5", title: "A", closedAt: closed, state: .completed)
        let open = ProjectItemFact(id: "I_6", title: "B", state: .open)
        let dates = ProjectFactsMapping.closedDates(of: .gitHubProject, facts: [done, open])
        #expect(dates == [TaskID(source: .github, rawValue: "I_5").key: closed])
        let reminder = ProjectItemFact(id: "r1", title: "R", closedAt: closed, state: .completed, taskKey: "reminders:r1")
        #expect(ProjectFactsMapping.closedDates(of: .remindersList, facts: [reminder]) == ["reminders:r1": closed])
    }

    @Test func timeKeys_ofRemindersAndLocalTasksAreTheirTaskKeys() {
        let facts = [ProjectItemFact(id: "r1", title: "A", taskKey: "reminders:r1"), ProjectItemFact(id: "x", title: "B")]
        #expect(ProjectFactsMapping.timeKeys(of: .remindersList, facts: facts) == ["reminders:r1"])
        #expect(ProjectFactsMapping.timeKeys(of: .local, facts: facts) == ["reminders:r1"])
    }

    @Test func gitHub_closedStatesStayApart() {
        #expect(ProjectFactsMapping.fact(record(state: .completed), loadedTaskKeys: []).state == .completed)
        #expect(ProjectFactsMapping.fact(record(state: .closedNotPlanned), loadedTaskKeys: []).state == .closedNotPlanned)
    }

    @Test func reminder_openAndCompleted() {
        let open = ReminderRecord(id: "r1", title: "Offen", notes: nil, due: nil, ekPriority: 0, isCompleted: false, listID: "l",
                                  lastModified: nil, createdAt: created)
        let done = ReminderRecord(id: "r2", title: "Fertig", notes: nil, due: nil, ekPriority: 0, isCompleted: true, listID: "l",
                                  lastModified: nil, createdAt: created, completedAt: closed)
        let openFact = ProjectFactsMapping.fact(open, estimateMinutes: 45), doneFact = ProjectFactsMapping.fact(done)
        #expect(openFact.state == .open && openFact.closedAt == nil && openFact.createdAt == created)
        #expect(doneFact.state == .completed && doneFact.closedAt == closed)
        #expect(openFact.taskKey == "reminders:r1")
        #expect(openFact.estimateMinutes == 45 && doneFact.estimateMinutes == nil)
    }

    @Test func local_completedWithoutADateHasNoClosingTime() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let task = LocalTask(title: "Alt", createdAt: created)
        task.isCompleted = true
        container.mainContext.insert(task)
        let fact = ProjectFactsMapping.fact(task)
        #expect(fact.state == .completed && fact.closedAt == nil && fact.createdAt == created)
        task.completedAt = closed
        #expect(ProjectFactsMapping.fact(task).closedAt == closed)
    }

    @Test func failure_mapsTheGitHubErrors() {
        #expect(ProjectFactsMapping.failure(GitHubAPIError.network("x")) == .offline)
        #expect(ProjectFactsMapping.failure(GitHubAPIError.http(403)) == .rateLimited)
        #expect(ProjectFactsMapping.failure(GitHubAPIError.http(429)) == .rateLimited)
        #expect(ProjectFactsMapping.failure(GitHubAPIError.http(500)) == .other)
        #expect(ProjectFactsMapping.failure(GitHubAPIError.graphQL("API rate limit exceeded")) == .rateLimited)
        #expect(ProjectFactsMapping.failure(GitHubAPIError.graphQL("boom")) == .other)
        #expect(ProjectFactsMapping.failure(URLError(.badURL)) == .other)
    }

    @Test func demoSources_giveFixedProjectsWithResting() async throws {
        let now = testNow()
        let sources = ProjectProgressSources.demo(now: { now })
        let catalog = await sources.catalog()
        #expect(catalog.references.count == 4)
        var restingTitles: [String] = []
        for reference in catalog.references {
            let load = try await sources.facts(reference)
            let summary = ProjectProgress.summary(facts: load.facts, period: .fourWeeks, now: now, calendar: Calendar.tagwerk)
            if ProjectProgressTexts.isResting(summary.trend) { restingTitles.append(reference.title) }
        }
        #expect(restingTitles == ["Studium"])
    }
}
