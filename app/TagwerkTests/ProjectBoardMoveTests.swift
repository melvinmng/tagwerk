import Foundation
import GitHubKit
import Testing
import TagwerkCore
@testable import Tagwerk

/// The route of a checked move, the reason a failed move shows, and the activity log entries of a written one (#355).
struct ProjectBoardMoveTests {
    private let project = ProjectProgressReference(kind: .gitHubProject, id: "PVT_1", title: "Projekt")
    private let repository = ProjectProgressReference(kind: .gitHubRepository, id: "beispiel/app", title: "beispiel/app")
    private let list = ProjectProgressReference(kind: .remindersList, id: "list-1", title: "Liste")
    private let local = ProjectProgressReference.local(title: "Lokal")
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    private static let ready = ProjectBoardOption(id: "O_ready", name: "Ready", color: .blue)
    private static let done = ProjectBoardOption(id: "O_done", name: "Done", color: .green)
    private static let status = ProjectBoardColumnField(id: "F_status", name: "Status", kind: .singleSelect, isStatus: true, options: [ready, done])
    private static let sprint = ProjectBoardColumnField(id: "F_sprint", name: "Sprint", kind: .iteration, isStatus: false, options: [
        ProjectBoardOption(id: "IT_5", name: "Sprint 5"), ProjectBoardOption(id: "IT_6", name: "Sprint 6"),
    ])

    private func layout(_ field: ProjectBoardColumnField = ProjectBoardMoveTests.status) -> ProjectBoardLayout {
        ProjectBoardLayout(kind: .field(field), canMove: true)
    }

    private func card(in option: ProjectBoardOption? = ProjectBoardMoveTests.ready, state: ProjectItemState = .open) -> ProjectItemFact {
        ProjectItemFact(id: "I_1", title: "Karte", state: state, projectItemID: "PVTI_1", values: option.map {
            [ProjectCardValue(fieldID: "F_status", content: .option(id: $0.id, name: $0.name, color: $0.color))]
        } ?? [], canClose: true, canReopen: true)
    }

    private func move(_ fact: ProjectItemFact, to key: ProjectBoardColumn.Key, layout: ProjectBoardLayout) throws -> ProjectBoardMove {
        try ProjectBoardRules.move(fact, to: key, layout: layout)
    }

    // MARK: Route

    @Test func route_ofAGitHubFieldMoveWritesTheOptionAndKeepsThePreviousValue() throws {
        let fact = card()
        let route = try move(fact, to: .option(id: "O_done"), layout: layout()).route(reference: project, layout: layout())
        #expect(route == .gitHubItem(ProjectItemMove(projectID: "PVT_1", itemID: "PVTI_1", issueID: "I_1", fieldID: "F_status",
                                                     value: .singleSelectOption("O_done"), previous: .singleSelectOption("O_ready"),
                                                     stateChange: .close)))
    }

    @Test func route_outOfDoneReopensAndWithoutAValueHasNoPreviousValue() throws {
        let closed = card(in: Self.done, state: .completed)
        let reopen = try move(closed, to: .option(id: "O_ready"), layout: layout()).route(reference: project, layout: layout())
        #expect(reopen == .gitHubItem(ProjectItemMove(projectID: "PVT_1", itemID: "PVTI_1", issueID: "I_1", fieldID: "F_status",
                                                      value: .singleSelectOption("O_ready"), previous: .singleSelectOption("O_done"),
                                                      stateChange: .reopen, workflowValue: .singleSelectOption("O_ready"))))
        let empty = try move(card(in: nil), to: .option(id: "O_ready"), layout: layout()).route(reference: project, layout: layout())
        guard case .gitHubItem(let itemMove)? = empty else {
            Issue.record("expected a GitHub move")
            return
        }
        #expect(itemMove.previous == nil && itemMove.stateChange == nil)
    }

    @Test func route_ofAnIterationWritesTheIterationID() throws {
        let fact = ProjectItemFact(id: "I_1", title: "K", projectItemID: "PVTI_1", values: [
            ProjectCardValue(fieldID: "F_sprint", content: .iteration(id: "IT_5", title: "Sprint 5")),
        ])
        let route = try move(fact, to: .option(id: "IT_6"), layout: layout(Self.sprint)).route(reference: project, layout: layout(Self.sprint))
        #expect(route == .gitHubItem(ProjectItemMove(projectID: "PVT_1", itemID: "PVTI_1", issueID: "I_1", fieldID: "F_sprint",
                                                     value: .iteration("IT_6"), previous: .iteration("IT_5"), stateChange: nil)))
    }

    @Test func route_ofRemindersAndLocalTasksCompletesAndReopens() throws {
        let completion = ProjectBoardLayout(kind: .completion, canMove: true)
        let open = ProjectItemFact(id: "r1", title: "R")
        let closed = ProjectItemFact(id: "r1", title: "R", state: .completed)
        #expect(try move(open, to: .done, layout: completion).route(reference: list, layout: completion)
                == .complete(TaskID(source: .reminders, rawValue: "r1")))
        #expect(try move(closed, to: .open, layout: completion).route(reference: list, layout: completion)
                == .reopen(TaskID(source: .reminders, rawValue: "r1")))
        #expect(try move(open, to: .done, layout: completion).route(reference: local, layout: completion)
                == .complete(TaskID(source: .local, rawValue: "r1")))
        #expect(try move(closed, to: .open, layout: completion).route(reference: local, layout: completion)
                == .reopen(TaskID(source: .local, rawValue: "r1")))
    }

    @Test func route_hasNoWayForRepositoriesAndProjectsWithoutAColumnField() throws {
        let completion = ProjectBoardLayout(kind: .completion, canMove: true)
        let open = ProjectItemFact(id: "r1", title: "R")
        let toDone = try move(open, to: .done, layout: completion)
        #expect(toDone.route(reference: repository, layout: completion) == nil)
        #expect(toDone.route(reference: project, layout: completion) == nil)
        let fieldMove = try move(card(), to: .option(id: "O_done"), layout: layout())
        #expect(fieldMove.route(reference: list, layout: layout()) == nil)
        #expect(fieldMove.route(reference: repository, layout: layout()) == nil)
    }

    // MARK: Failures

    @Test func failure_mapsWhatTheWritePathsThrow() {
        #expect(ProjectMoveFailure(TaskWriteError.offline) == .offline)
        #expect(ProjectMoveFailure(GitHubAPIError.network("x")) == .offline)
        #expect(ProjectMoveFailure(TaskWriteError.signedOut) == .notAllowed)
        #expect(ProjectMoveFailure(TaskWriteError.accessDenied) == .notAllowed)
        #expect(ProjectMoveFailure(TaskWriteError.failed("Boom")) == .other("Boom"))
        #expect(ProjectMoveFailure(TaskWriteError.notFound) == .other(nil))
        #expect(ProjectMoveFailure(ProjectItemMoveError.closedButNotMoved) == .closedButNotMoved)
        #expect(ProjectMoveFailure(ProjectItemMoveError.movedButStillClosed) == .movedButStillClosed)
        #expect(ProjectMoveFailure(ProjectBoardMoveDenial.cannotClose) == .cannotClose)
        #expect(ProjectMoveFailure(ProjectBoardMoveDenial.cannotReopen) == .cannotReopen)
        for denial in [ProjectBoardMoveDenial.readOnly, .noItem, .notATarget] { #expect(ProjectMoveFailure(denial) == .notAllowed) }
        #expect(ProjectMoveFailure(ProjectMoveFailure.cannotClose) == .cannotClose)
        #expect(ProjectMoveFailure(URLError(.badURL)) == .other(nil))
        #expect(ProjectMoveFailure.closedButNotMoved.isHalfWritten && ProjectMoveFailure.movedButStillClosed.isHalfWritten)
        #expect(!ProjectMoveFailure.offline.isHalfWritten)
    }

    // MARK: Activity log

    @Test func activity_ofAStatusMoveIsAStatusChange() throws {
        let fact = card()
        let result = try move(fact, to: .option(id: "O_done"), layout: layout())
        let taskKey = TaskID(source: .github, rawValue: "I_1").key
        let entries = result.activityEntries(reference: project, layout: layout(), at: now)
        #expect(entries.map(\.kind) == [.statusChanged, .completed])
        #expect(entries[0] == TaskActivityEntry(kind: .statusChanged, taskKey: taskKey, title: "Karte", from: "Ready", to: "Done",
                                                projectKeys: [project.key], occurredAt: now))
        #expect(entries[1].taskKey == taskKey && entries[1].projectKeys == [project.key] && entries[1].occurredAt == now)
    }

    @Test func activity_ofLeavingDoneIsAStatusChangeAndAReopening() throws {
        let result = try move(card(in: Self.done, state: .completed), to: .option(id: "O_ready"), layout: layout())
        #expect(result.activityEntries(reference: project, layout: layout(), at: now).map(\.kind) == [.statusChanged, .reopened])
    }

    @Test func activity_withoutAStateChangeIsOnlyTheStatusChange() throws {
        let result = try move(card(in: nil), to: .option(id: "O_ready"), layout: layout())
        let entries = result.activityEntries(reference: project, layout: layout(), at: now)
        #expect(entries.map(\.kind) == [.statusChanged])
        #expect(entries[0].from == nil && entries[0].to == "Ready", "a card without a value has no earlier status")
    }

    @Test func activity_isEmptyForOtherColumnFieldsAndTheCompletionLayout() throws {
        let fact = ProjectItemFact(id: "I_1", title: "K", projectItemID: "PVTI_1", values: [
            ProjectCardValue(fieldID: "F_sprint", content: .iteration(id: "IT_5", title: "Sprint 5")),
        ])
        let sprint = try move(fact, to: .option(id: "IT_6"), layout: layout(Self.sprint))
        #expect(sprint.activityEntries(reference: project, layout: layout(Self.sprint), at: now).isEmpty)
        let completion = ProjectBoardLayout(kind: .completion, canMove: true)
        let toDone = try move(ProjectItemFact(id: "r1", title: "R"), to: .done, layout: completion)
        #expect(toDone.activityEntries(reference: list, layout: completion, at: now).isEmpty)
    }
}
