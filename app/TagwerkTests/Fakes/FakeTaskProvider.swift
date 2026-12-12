import Foundation
import TagwerkCore

/// In-memory task source that records every write.
@MainActor
final class FakeTaskProvider: TaskProvider {
    struct AppliedEdit {
        let edit: TaskEdit
        let id: TaskID
        let expectedVersion: String?
    }

    let source: TaskSource
    var tasks: [TaskItem]
    var readError: TaskWriteError?
    /// When set, the next `apply` throws `.conflict(current:)` with this item and replaces the stored one.
    var conflictOnNextApply: TaskItem?
    var applyError: TaskWriteError?
    var offlineSince: Date?
    var offlineReason: String?
    var cached: [TaskItem] = []
    var cachedTasks: [TaskItem] { cached }
    /// When set, `openTasks` takes its snapshot first and then waits for the gate (a slow source).
    var gate: Gate?
    /// When set, `apply` records the edit and then waits for the gate (a slow write).
    var applyGate: Gate?
    /// Login of the signed-in user; with it, only tasks assigned to that login are listed (GitHub).
    var viewerLogin: String?
    /// Logins the source drops silently when writing, like GitHub does for people who cannot be assigned.
    var droppedAssignees: Set<String> = []
    /// Like GitHub: an item that sits in no sub-container (Project) is not listed.
    var requiresPlacementToBeListed = false
    /// Like GitHub: the sub-containers (Projects) the user selected; `nil` selects all of them.
    var selectedSubContainerIDs: Set<String>?
    /// Stages of every sub-container the fake creates for a GitHub issue.
    var statusOptions = ["Backlog", "Ready", "In progress", "Done"]
    /// Like Apple Reminders: completing a repeating task keeps the same task open and moves its due date to the next occurrence.
    var advanceDueOnCompletion: ((DueDate) -> DueDate)?
    private(set) var createdDrafts: [TaskDraft] = []
    private(set) var openTasksCalls = 0
    private(set) var appliedEdits: [AppliedEdit] = []
    private var revision = 100

    init(source: TaskSource, tasks: [TaskItem] = []) {
        self.source = source
        self.tasks = tasks
    }

    func openTasks() async throws -> [TaskItem] {
        openTasksCalls += 1
        if let readError { throw readError }
        let snapshot = tasks.filter { !$0.isCompleted }
        if let gate { await gate.wait() }
        return snapshot
    }

    func task(id: TaskID) async throws -> TaskItem? {
        tasks.first { $0.id == id }
    }

    func containers() async throws -> [TaskContainer] {
        Array(Set(tasks.map(\.container)))
    }

    func apply(_ edit: TaskEdit, to id: TaskID, expectedVersion: String?) async throws -> TaskItem {
        appliedEdits.append(AppliedEdit(edit: edit, id: id, expectedVersion: expectedVersion))
        if let applyGate { await applyGate.wait() }
        if let applyError { throw applyError }
        if let conflict = conflictOnNextApply {
            conflictOnNextApply = nil
            replace(conflict)
            throw TaskWriteError.conflict(current: conflict)
        }
        guard var item = tasks.first(where: { $0.id == id }) else { throw TaskWriteError.notFound }
        if case .set(let title) = edit.title { item.title = title }
        if case .set(let notes) = edit.notes { item.notes = notes }
        if case .set(let due) = edit.due { item.due = due }
        if case .set(let priority) = edit.priority { item.priority = priority }
        if case .set(let minutes) = edit.estimateMinutes { item.estimateMinutes = minutes }
        if case .set(let completed) = edit.isCompleted { item.isCompleted = completed }
        if case .set(true) = edit.isCompleted, item.recurrence != nil, let due = item.due, let advance = advanceDueOnCompletion {
            item.isCompleted = false
            item.due = advance(due)
        }
        if case .set(let recurrence) = edit.recurrence { item.recurrence = recurrence }
        applyStatusChanges(edit.statusChanges, to: &item)
        if case .set(let change) = edit.assignees {
            item.assignees = AssigneeRules.applying(change, to: item.assignees ?? []).filter { !droppedAssignees.contains($0) }
        }
        revision += 1
        item.version = String(revision)
        replace(item)
        return item
    }

    private(set) var deleted: [(TaskID, String?)] = []
    private(set) var comments: [(body: String, id: TaskID)] = []

    func addComment(_ body: String, to id: TaskID) async throws {
        comments.append((body, id))
    }

    func delete(_ id: TaskID, expectedVersion: String?) async throws {
        deleted.append((id, expectedVersion))
        if let applyError { throw applyError }
        if let conflict = conflictOnNextApply {
            conflictOnNextApply = nil
            replace(conflict)
            throw TaskWriteError.conflict(current: conflict)
        }
        tasks.removeAll { $0.id == id }
    }

    /// Sets the stages and, like GitHub, finishes the item when every writable sub-container is "Done".
    private func applyStatusChanges(_ changes: [String: String], to item: inout TaskItem) {
        guard !changes.isEmpty else { return }
        for index in item.statuses.indices {
            if let change = changes[item.statuses[index].subContainerID] { item.statuses[index].current = change }
        }
        let writable = item.statuses.filter(\.isWritable)
        if !writable.isEmpty, writable.allSatisfy({ $0.current?.lowercased() == "done" }) { item.isCompleted = true }
    }

    func isListed(_ item: TaskItem) -> Bool {
        unlistedReason(item) == nil
    }

    func unlistedReason(_ item: TaskItem) -> UnlistedReason? {
        if requiresPlacementToBeListed, item.statuses.isEmpty {
            return .noProject(others: (item.assignees ?? []).filter { login in viewerLogin.map { $0.lowercased() != login.lowercased() } ?? true })
        }
        if let viewerLogin, !AssigneeRules.contains(item.assignees, viewerLogin) { return .handedOver }
        if let selected = selectedSubContainerIDs, !item.isCompleted {
            let inSelection = item.statuses.filter { selected.contains($0.subContainerID) }
            let openElsewhere = item.statuses.filter { !selected.contains($0.subContainerID) && $0.current?.lowercased() != "done" }
            if !inSelection.isEmpty, inSelection.allSatisfy({ $0.current?.lowercased() == "done" }), !openElsewhere.isEmpty {
                return .doneInSelection(doneIn: inSelection.map(\.subContainerName), openIn: openElsewhere.map(\.subContainerName))
            }
        }
        return nil
    }

    func create(_ draft: TaskDraft) async throws -> TaskItem {
        createdDrafts.append(draft)
        if let applyError { throw applyError }
        revision += 1
        let isIssue = source == .github
        let assignees = (draft.assignees ?? [viewerLogin].compactMap { $0 }).filter { !droppedAssignees.contains($0) }
        let item = TaskItem(
            id: TaskID(source: source, rawValue: "new-\(revision)"), title: draft.title, notes: draft.notes,
            due: draft.due, priority: draft.priority, estimateMinutes: draft.estimateMinutes, isCompleted: false,
            container: TaskContainer(id: draft.containerID ?? "default", name: "Standard", colorHex: nil),
            url: isIssue ? URL(string: "https://github.com/beispiel/app/issues/151") : nil,
            version: String(revision), editableFields: [.title, .notes, .due, .priority],
            recurrence: draft.recurrence, assignees: isIssue ? assignees : nil,
            statuses: isIssue ? draft.subContainerIDs.map {
                SubContainerStatus(subContainerID: $0, subContainerName: $0, current: draft.startStatus ?? "Ready",
                                   options: statusOptions, isWritable: true)
            } : []
        )
        tasks.append(item)
        return item
    }

    private func replace(_ item: TaskItem) {
        if let index = tasks.firstIndex(where: { $0.id == item.id }) {
            tasks[index] = item
        } else {
            tasks.append(item)
        }
    }
}

func makeTask(_ title: String, source: TaskSource, due: DueDate? = nil, version: String = "1") -> TaskItem {
    TaskItem(
        id: TaskID(source: source, rawValue: title), title: title, notes: nil, due: due, priority: nil,
        estimateMinutes: nil, isCompleted: false,
        container: TaskContainer(id: source.rawValue, name: source.rawValue, colorHex: nil),
        url: nil, version: version, editableFields: [.title, .notes, .due, .priority]
    )
}

func testCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.firstWeekday = 2
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    calendar.locale = Locale(identifier: "de_DE")
    return calendar
}

/// Wednesday, 2026-11-18 10:00 in Berlin.
func testNow() -> Date {
    testCalendar().date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 10))!
}

/// Suspends callers until `open()` is called.
@MainActor
final class Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var arrivalObservers: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
            var stillWaiting: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
            for observer in arrivalObservers {
                if waiters.count >= observer.count { observer.continuation.resume() } else { stillWaiting.append(observer) }
            }
            arrivalObservers = stillWaiting
        }
    }

    /// Suspends until `count` callers are parked in `wait()`. No polling, no timing assumptions: a test that
    /// needs a task to be suspended at the gate waits here instead of sleeping or yielding.
    func waitUntilEntered(_ count: Int = 1) async {
        if waiters.count >= count { return }
        await withCheckedContinuation { arrivalObservers.append((count, $0)) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

/// Yields until `condition` holds (bounded), so tests can observe intermediate states.
@MainActor
func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<200 where !condition() {
        await Task.yield()
    }
}
