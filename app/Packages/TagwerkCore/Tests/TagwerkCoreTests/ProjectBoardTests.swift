import Foundation
import Testing
@testable import TagwerkCore

struct ProjectBoardTests {
    private static let backlog = ProjectBoardOption(id: "O_backlog", name: "Backlog", color: .gray)
    private static let ready = ProjectBoardOption(id: "O_ready", name: "Ready", color: .blue)
    private static let inProgress = ProjectBoardOption(id: "O_progress", name: "In progress", color: .yellow)
    private static let done = ProjectBoardOption(id: "O_done", name: "Done", color: .green)
    private static let statusField = ProjectBoardColumnField(id: "F_status", name: "Status", kind: .singleSelect, isStatus: true,
                                                             options: [backlog, ready, inProgress, done])

    private func layout(_ field: ProjectBoardColumnField = statusField, canMove: Bool = true) -> ProjectBoardLayout {
        ProjectBoardLayout(kind: .field(field), canMove: canMove)
    }

    private static var completion: ProjectBoardLayout { ProjectBoardLayout(kind: .completion, canMove: true) }

    private func at(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(1_790_000_000 + seconds)) }

    /// A card in the column of `option` of the status field; `nil` leaves the value empty.
    private func card(_ id: String, in option: ProjectBoardOption? = nil, state: ProjectItemState = .open, due: DueDate? = nil,
                      rank: Int? = nil, created: Date? = nil, closedAt: Date? = nil, archived: Bool = false, itemID: String? = nil,
                      canClose: Bool = true, canReopen: Bool = true, field: ProjectBoardColumnField = statusField) -> ProjectItemFact {
        let values = option.map { [ProjectCardValue(fieldID: field.id, content: .option(id: $0.id, name: $0.name, color: $0.color))] } ?? []
        return ProjectItemFact(id: id, title: id, createdAt: created, closedAt: closedAt, state: state, due: due,
                               status: option?.name, projectItemID: itemID ?? "PVTI_\(id)", isArchived: archived, priorityRank: rank,
                               values: values, canClose: canClose, canReopen: canReopen)
    }

    private func column(_ key: ProjectBoardColumn.Key, in columns: [ProjectBoardColumn]) -> ProjectBoardColumn? {
        columns.first { $0.key == key }
    }

    // MARK: Columns of a field

    @Test func fieldLayout_columnsFollowTheOptionOrder() {
        let columns = ProjectBoardRules.columns(
            facts: [card("a", in: Self.ready), card("b", in: Self.ready), card("c", in: Self.inProgress)], layout: layout())
        #expect(columns.map(\.key) == [.option(id: "O_backlog"), .option(id: "O_ready"), .option(id: "O_progress"), .option(id: "O_done")])
        #expect(columns.map(\.name) == ["Backlog", "Ready", "In progress", "Done"])
        #expect(columns.map(\.color) == [.gray, .blue, .yellow, .green])
        #expect(columns.map(\.count) == [0, 2, 1, 0], "empty columns stay")
        #expect(columns.allSatisfy { $0.isTarget })
    }

    @Test func fieldLayout_matchesByOptionID() {
        let renamed = ProjectItemFact(id: "a", title: "a", values: [
            ProjectCardValue(fieldID: "F_status", content: .option(id: "O_ready", name: "Old name", color: nil)),
        ])
        let columns = ProjectBoardRules.columns(facts: [renamed], layout: layout())
        #expect(column(.option(id: "O_ready"), in: columns)?.open.map(\.id) == ["a"])
        #expect(columns.count == 4, "no extra column for the old name")
    }

    @Test func fieldLayout_noValueColumnOnlyWithCards() {
        let with = ProjectBoardRules.columns(facts: [card("a"), card("b", in: Self.ready)], layout: layout())
        #expect(with.first?.key == .noValue)
        #expect(with.first?.name == nil && with.first?.isTarget == false)
        #expect(with.first?.open.map(\.id) == ["a"])
        let without = ProjectBoardRules.columns(facts: [card("b", in: Self.ready)], layout: layout())
        #expect(!without.contains { $0.key == .noValue })
    }

    @Test func fieldLayout_unknownValueGetsItsOwnColumn() {
        let later = ProjectItemFact(id: "a", title: "a", values: [
            ProjectCardValue(fieldID: "F_status", content: .option(id: "O_deleted", name: "Later", color: .red)),
        ])
        let columns = ProjectBoardRules.columns(facts: [later], layout: layout())
        #expect(columns.last?.key == .unknown("Later"))
        #expect(columns.last?.name == "Later" && columns.last?.isTarget == false && columns.last?.color == nil)
        #expect(columns.last?.open.map(\.id) == ["a"])
        #expect(columns.count == 5)
    }

    @Test func fieldLayout_iterationColumns() {
        let sprint = ProjectBoardColumnField(id: "F_sprint", name: "Sprint", kind: .iteration, isStatus: false, options: [
            ProjectBoardOption(id: "IT_5", name: "Sprint 5"), ProjectBoardOption(id: "IT_6", name: "Sprint 6"),
        ])
        func inIteration(_ id: String, _ iteration: String, _ title: String) -> ProjectItemFact {
            ProjectItemFact(id: id, title: id, values: [ProjectCardValue(fieldID: "F_sprint", content: .iteration(id: iteration, title: title))])
        }
        let columns = ProjectBoardRules.columns(
            facts: [inIteration("a", "IT_5", "Sprint 5"), inIteration("b", "IT_4", "Sprint 4")], layout: layout(sprint))
        #expect(columns.map(\.key) == [.option(id: "IT_5"), .option(id: "IT_6"), .unknown("Sprint 4")])
        #expect(columns.allSatisfy { $0.color == nil })
        #expect(columns.map(\.isTarget) == [true, true, false])
        #expect(columns[2].open.map(\.id) == ["b"])
    }

    @Test func fieldLayout_closedIssuesStayInTheirColumn() {
        let columns = ProjectBoardRules.columns(facts: [
            card("a", in: Self.done, state: .completed, closedAt: at(10)),
            card("b", in: Self.ready, state: .closedNotPlanned, closedAt: at(20)),
            card("c", in: Self.ready),
        ], layout: layout())
        #expect(column(.option(id: "O_done"), in: columns)?.closed.map(\.id) == ["a"])
        #expect(column(.option(id: "O_ready"), in: columns)?.closed.map(\.id) == ["b"])
        #expect(column(.option(id: "O_ready"), in: columns)?.open.map(\.id) == ["c"])
        #expect(column(.option(id: "O_ready"), in: columns)?.count == 2)
    }

    @Test func archivedItemsAreNotOnTheBoard() {
        let archived = card("a", in: Self.ready, archived: true)
        #expect(ProjectBoardRules.key(of: archived, layout: layout()) == nil)
        #expect(ProjectBoardRules.key(of: archived, layout: Self.completion) == nil)
        let columns = ProjectBoardRules.columns(facts: [archived], layout: layout())
        #expect(columns.allSatisfy { $0.count == 0 })
        #expect(ProjectBoardRules.columns(facts: [archived], layout: Self.completion).allSatisfy { $0.count == 0 })
    }

    // MARK: Completion layout

    @Test func completionLayout_openAndDone() {
        let facts = [card("a"), card("b", state: .completed, closedAt: at(5)), card("c", state: .closedNotPlanned, closedAt: at(6))]
        let columns = ProjectBoardRules.columns(facts: facts, layout: Self.completion)
        #expect(columns.map(\.key) == [.open, .done])
        #expect(columns.allSatisfy { $0.name == nil && $0.isTarget })
        #expect(columns[0].open.map(\.id) == ["a"] && columns[0].closed.isEmpty)
        #expect(columns[1].closed.map(\.id) == ["b"] && columns[1].open.isEmpty)
        #expect(ProjectBoardRules.hiddenNotPlanned(facts: facts, layout: Self.completion) == 1)
        #expect(ProjectBoardRules.hiddenNotPlanned(facts: facts, layout: layout()) == 0)
        #expect(ProjectBoardRules.key(of: facts[2], layout: Self.completion) == nil)
    }

    // MARK: Order

    @Test func order_dueThenPriorityThenNewest() {
        let dec1 = DueDate(year: 2026, month: 12, day: 1)
        let nov30 = DueDate(year: 2026, month: 11, day: 30)
        let facts = [
            card("beta", in: Self.ready), card("alpha", in: Self.ready),
            card("i", in: Self.ready, created: at(2)),
            card("g", in: Self.ready, rank: 1), card("f", in: Self.ready, rank: 1, created: at(9)),
            card("a", in: Self.ready, due: dec1, created: at(5)), card("d", in: Self.ready, due: dec1, rank: 2),
            card("b", in: Self.ready, due: dec1, rank: 1, created: at(1)), card("c", in: Self.ready, due: dec1, rank: 1, created: at(3)),
            card("e", in: Self.ready, due: nov30),
        ]
        let ready = ProjectBoardRules.columns(facts: facts, layout: layout()).first { $0.key == .option(id: "O_ready") }
        #expect(ready?.open.map(\.id) == ["e", "c", "b", "d", "a", "f", "g", "i", "alpha", "beta"])
    }

    @Test func order_aTimeOnTheSameDayComesAfterTheDateOnly() {
        let day = DueDate(year: 2026, month: 12, day: 1)
        let facts = [card("late", in: Self.ready, due: DueDate(year: 2026, month: 12, day: 1, hour: 15, minute: 0)),
                     card("early", in: Self.ready, due: DueDate(year: 2026, month: 12, day: 1, hour: 9, minute: 30)),
                     card("plain", in: Self.ready, due: day)]
        let ready = ProjectBoardRules.columns(facts: facts, layout: layout()).first { $0.key == .option(id: "O_ready") }
        #expect(ready?.open.map(\.id) == ["plain", "early", "late"])
    }

    @Test func order_closedByClosingDate() {
        let facts = [card("c2", in: Self.done, state: .completed, closedAt: at(1)), card("c4", in: Self.done, state: .completed),
                     card("c1", in: Self.done, state: .completed, closedAt: at(3)), card("c3", in: Self.done, state: .completed, closedAt: at(2))]
        let done = ProjectBoardRules.columns(facts: facts, layout: layout()).first { $0.key == .option(id: "O_done") }
        #expect(done?.closed.map(\.id) == ["c1", "c3", "c2", "c4"])
    }

    @Test func openCardsComeBeforeClosedOnesInTheirOwnLists() {
        let facts = [card("closed", in: Self.ready, state: .completed, closedAt: at(1)), card("open", in: Self.ready)]
        let ready = ProjectBoardRules.columns(facts: facts, layout: layout()).first { $0.key == .option(id: "O_ready") }
        #expect(ready?.open.map(\.id) == ["open"] && ready?.closed.map(\.id) == ["closed"])
        #expect(ProjectBoardRules.closedPageSize == 20)
    }

    // MARK: Targets

    @Test func targets_excludeCurrentNoValueAndUnknown() {
        let stray = ProjectItemFact(id: "s", title: "s", projectItemID: "PVTI_s", values: [
            ProjectCardValue(fieldID: "F_status", content: .option(id: "O_deleted", name: "Later", color: nil)),
        ])
        let facts = [card("a", in: Self.ready), card("none"), stray]
        let columns = ProjectBoardRules.columns(facts: facts, layout: layout())
        #expect(columns.contains { $0.key == .noValue } && columns.contains { $0.key == .unknown("Later") })
        let targets = ProjectBoardRules.targets(for: facts[0], in: columns, layout: layout())
        #expect(targets == [.option(id: "O_backlog"), .option(id: "O_progress"), .option(id: "O_done")])
        // A card without a value can go to every option; a card in an unknown column too.
        #expect(ProjectBoardRules.targets(for: facts[1], in: columns, layout: layout()).count == 4)
        #expect(ProjectBoardRules.targets(for: facts[2], in: columns, layout: layout()).count == 4)
    }

    @Test func targets_ofTheCompletionLayoutAreTheOtherColumn() {
        let facts = [card("a"), card("b", state: .completed, closedAt: at(1)), card("c", state: .closedNotPlanned)]
        let columns = ProjectBoardRules.columns(facts: facts, layout: Self.completion)
        #expect(ProjectBoardRules.targets(for: facts[0], in: columns, layout: Self.completion) == [.done])
        #expect(ProjectBoardRules.targets(for: facts[1], in: columns, layout: Self.completion) == [.open])
        #expect(ProjectBoardRules.targets(for: facts[2], in: columns, layout: Self.completion).isEmpty, "not on the board")
    }

    @Test func targets_emptyWhenReadOnlyOrWithoutItemID() {
        let withItem = card("a", in: Self.ready)
        let withoutItem = ProjectItemFact(id: "b", title: "b", projectItemID: nil, values: withItem.values)
        let columns = ProjectBoardRules.columns(facts: [withItem], layout: layout())
        #expect(ProjectBoardRules.targets(for: withItem, in: columns, layout: layout(canMove: false)).isEmpty)
        #expect(ProjectBoardRules.targets(for: withoutItem, in: columns, layout: layout()).isEmpty)
    }

    // MARK: Moves and the state of the issue

    @Test func move_toDoneClosesAnOpenIssue() throws {
        let move = try ProjectBoardRules.move(card("a", in: Self.ready), to: .option(id: "O_done"), layout: layout())
        #expect(move.stateChange == .close)
        #expect(move.from == .option(id: "O_ready") && move.to == .option(id: "O_done") && move.fact.id == "a")
    }

    @Test func move_outOfDoneReopensAClosedIssue() throws {
        let completed = card("a", in: Self.done, state: .completed, closedAt: at(1))
        let notPlanned = card("b", in: Self.done, state: .closedNotPlanned, closedAt: at(1))
        #expect(try ProjectBoardRules.move(completed, to: .option(id: "O_ready"), layout: layout()).stateChange == .reopen)
        #expect(try ProjectBoardRules.move(notPlanned, to: .option(id: "O_progress"), layout: layout()).stateChange == .reopen)
    }

    @Test func move_betweenOtherColumnsKeepsTheState() throws {
        let closedInReady = card("a", in: Self.ready, state: .completed, closedAt: at(1))
        #expect(try ProjectBoardRules.move(closedInReady, to: .option(id: "O_progress"), layout: layout()).stateChange == nil)
        let openInDone = card("b", in: Self.done)
        #expect(try ProjectBoardRules.move(openInDone, to: .option(id: "O_ready"), layout: layout()).stateChange == nil,
                "an open issue that sits in Done needs no reopening")
        #expect(try ProjectBoardRules.move(card("c", in: Self.backlog), to: .option(id: "O_ready"), layout: layout()).stateChange == nil)
    }

    @Test func move_toDoneOfAClosedIssueKeepsTheState() throws {
        let closedInReady = card("a", in: Self.ready, state: .completed, closedAt: at(1))
        #expect(try ProjectBoardRules.move(closedInReady, to: .option(id: "O_done"), layout: layout()).stateChange == nil)
    }

    @Test func move_fromNoValueToDoneClosesTheIssue() throws {
        #expect(try ProjectBoardRules.move(card("a"), to: .option(id: "O_done"), layout: layout()).stateChange == .close)
    }

    @Test func move_withoutPermissionIsDenied() {
        #expect(throws: ProjectBoardMoveDenial.cannotClose) {
            try ProjectBoardRules.move(card("a", in: Self.ready, canClose: false), to: .option(id: "O_done"), layout: layout())
        }
        #expect(throws: ProjectBoardMoveDenial.cannotReopen) {
            try ProjectBoardRules.move(card("b", in: Self.done, state: .completed, canReopen: false), to: .option(id: "O_ready"), layout: layout())
        }
        // The missing permission does not matter when the state stays as it is.
        #expect(throws: Never.self) {
            try ProjectBoardRules.move(card("c", in: Self.ready, canClose: false, canReopen: false), to: .option(id: "O_progress"), layout: layout())
        }
    }

    @Test func move_nonStatusFieldNeverChangesTheState() throws {
        let priority = ProjectBoardColumnField(id: "F_prio", name: "Priority", kind: .singleSelect, isStatus: false, options: [
            ProjectBoardOption(id: "P_high", name: "High"), ProjectBoardOption(id: "P_done", name: "Done"),
        ])
        let fact = ProjectItemFact(id: "a", title: "a", state: .open, projectItemID: "PVTI_a", values: [
            ProjectCardValue(fieldID: "F_prio", content: .option(id: "P_high", name: "High", color: nil)),
        ], canClose: true, canReopen: true)
        #expect(try ProjectBoardRules.move(fact, to: .option(id: "P_done"), layout: layout(priority)).stateChange == nil)
    }

    @Test func move_deniedForReadOnlyNoItemAndNonTargets() {
        let fact = card("a", in: Self.ready)
        #expect(throws: ProjectBoardMoveDenial.readOnly) {
            try ProjectBoardRules.move(fact, to: .option(id: "O_done"), layout: layout(canMove: false))
        }
        let withoutItem = ProjectItemFact(id: "b", title: "b", projectItemID: nil, values: fact.values)
        #expect(throws: ProjectBoardMoveDenial.noItem) { try ProjectBoardRules.move(withoutItem, to: .option(id: "O_done"), layout: layout()) }
        #expect(throws: ProjectBoardMoveDenial.notATarget) { try ProjectBoardRules.move(fact, to: .option(id: "O_ready"), layout: layout()) }
        #expect(throws: ProjectBoardMoveDenial.notATarget) { try ProjectBoardRules.move(fact, to: .noValue, layout: layout()) }
        #expect(throws: ProjectBoardMoveDenial.notATarget) { try ProjectBoardRules.move(fact, to: .unknown("Later"), layout: layout()) }
        #expect(throws: ProjectBoardMoveDenial.notATarget) { try ProjectBoardRules.move(fact, to: .option(id: "O_missing"), layout: layout()) }
        #expect(throws: ProjectBoardMoveDenial.notATarget) { try ProjectBoardRules.move(fact, to: .done, layout: layout()) }
        #expect(throws: ProjectBoardMoveDenial.notATarget) {
            try ProjectBoardRules.move(card("c", in: Self.ready, archived: true), to: .option(id: "O_done"), layout: layout())
        }
    }

    @Test func move_inTheCompletionLayoutWritesNoStateChange() throws {
        let move = try ProjectBoardRules.move(card("a"), to: .done, layout: Self.completion)
        #expect(move.from == .open && move.to == .done && move.stateChange == nil)
        #expect(throws: ProjectBoardMoveDenial.notATarget) { try ProjectBoardRules.move(card("a"), to: .open, layout: Self.completion) }
        #expect(throws: ProjectBoardMoveDenial.readOnly) {
            try ProjectBoardRules.move(card("a"), to: .done, layout: ProjectBoardLayout(kind: .completion, canMove: false))
        }
    }

    // MARK: Applying a move

    @Test func applying_setsValueStatusAndState() throws {
        let fact = card("a", in: Self.ready)
        let other = card("z", in: Self.ready)
        let now = at(100)
        // Field only.
        var move = try ProjectBoardRules.move(fact, to: .option(id: "O_progress"), layout: layout())
        var result = ProjectBoardRules.applying(move, to: [fact, other], layout: layout(), now: now)
        #expect(result[0].values == [ProjectCardValue(fieldID: "F_status", content: .option(id: "O_progress", name: "In progress", color: .yellow))])
        #expect(result[0].status == "In progress" && result[0].state == .open && result[0].closedAt == nil)
        #expect(result[1] == other, "other cards stay as they are")
        // Close.
        move = try ProjectBoardRules.move(fact, to: .option(id: "O_done"), layout: layout())
        result = ProjectBoardRules.applying(move, to: [fact], layout: layout(), now: now)
        #expect(result[0].status == "Done" && result[0].state == .completed && result[0].closedAt == now)
        // Reopen.
        let closed = card("c", in: Self.done, state: .completed, closedAt: at(5))
        move = try ProjectBoardRules.move(closed, to: .option(id: "O_ready"), layout: layout())
        result = ProjectBoardRules.applying(move, to: [closed], layout: layout(), now: now)
        #expect(result[0].status == "Ready" && result[0].state == .open && result[0].closedAt == nil)
        // A card without a value gets one.
        let empty = card("e")
        move = try ProjectBoardRules.move(empty, to: .option(id: "O_ready"), layout: layout())
        result = ProjectBoardRules.applying(move, to: [empty], layout: layout(), now: now)
        #expect(result[0].values.count == 1 && result[0].status == "Ready")
    }

    @Test func applying_iterationAndOtherFieldsLeaveTheStatusAlone() throws {
        let sprint = ProjectBoardColumnField(id: "F_sprint", name: "Sprint", kind: .iteration, isStatus: false, options: [
            ProjectBoardOption(id: "IT_5", name: "Sprint 5"), ProjectBoardOption(id: "IT_6", name: "Sprint 6"),
        ])
        let fact = ProjectItemFact(id: "a", title: "a", status: "Ready", projectItemID: "PVTI_a", values: [
            ProjectCardValue(fieldID: "F_sprint", content: .iteration(id: "IT_5", title: "Sprint 5")),
            ProjectCardValue(fieldID: "F_status", content: .option(id: "O_ready", name: "Ready", color: nil)),
        ])
        let move = try ProjectBoardRules.move(fact, to: .option(id: "IT_6"), layout: layout(sprint))
        let result = ProjectBoardRules.applying(move, to: [fact], layout: layout(sprint), now: at(1))
        #expect(result[0].values[0] == ProjectCardValue(fieldID: "F_sprint", content: .iteration(id: "IT_6", title: "Sprint 6")))
        #expect(result[0].values[1] == fact.values[1] && result[0].status == "Ready")
    }

    @Test func applying_completionLayout() throws {
        let open = card("a")
        let now = at(100)
        var move = try ProjectBoardRules.move(open, to: .done, layout: Self.completion)
        var result = ProjectBoardRules.applying(move, to: [open], layout: Self.completion, now: now)
        #expect(result[0].state == .completed && result[0].closedAt == now)
        let closed = card("b", state: .completed, closedAt: at(5))
        move = try ProjectBoardRules.move(closed, to: .open, layout: Self.completion)
        result = ProjectBoardRules.applying(move, to: [closed], layout: Self.completion, now: now)
        #expect(result[0].state == .open && result[0].closedAt == nil)
    }

    @Test func isDone_ignoresCase() {
        #expect(ProjectBoardRules.isDone("done"))
        #expect(ProjectBoardRules.isDone("DONE"))
        #expect(!ProjectBoardRules.isDone("Done "))
        #expect(!ProjectBoardRules.isDone(nil))
        #expect(!ProjectBoardRules.isDone("Ready"))
    }
}
