import Foundation
import Testing
import TagwerkCore
@testable import RemindersKit

/// Every write that changes the due date of a reminder rewrites the time-of-day alarms Tagwerk wrote for it, whichever
/// screen made the change: the provider is the one place all of them pass through. The alarms are rewritten from the due date
/// they were written for (the anchor), and the anchor follows.
@MainActor
struct RemindersTaskProviderReanchorTests {
    let store = FakeReminderStore()
    let anchors = FakeAlarmAnchorStore()
    let id = TaskID(source: .reminders, rawValue: "r1")
    let evening = ReminderOffset.at(daysBefore: 1, hour: 18, minute: 0)
    let timed = DueDate(year: 2026, month: 3, day: 27, hour: 14)

    init() {
        store.listInfos = [ListInfo(id: "list", title: "Liste", colorHex: nil, kind: .local)]
        store.records["r1"] = ReminderRecord(id: "r1", title: "Abgabe", notes: nil, due: timed, ekPriority: 0, isCompleted: false,
                                             listID: "list", lastModified: Date(timeIntervalSince1970: 1))
    }

    /// `anchor` is the due date the written alarms match; `nil` is a list written before anchors were stored. `written: false`
    /// is a reminder without any time-of-day alarm of Tagwerk's.
    private func provider(anchor: DueDate? = nil, written: Bool = true) -> RemindersTaskProvider {
        if written { anchors.written["r1"] = WrittenAlarms(offsets: [evening], anchor: anchor) }
        return RemindersTaskProvider(store: store, selectedListIDs: { nil }, alarmAnchors: anchors)
    }

    private func dueEdit(_ due: DueDate?) -> TaskEdit {
        var edit = TaskEdit()
        edit.due = .set(due)
        return edit
    }

    @Test func changedDueTime_reanchorsFromTheAnchor_andMovesIt() async throws {
        let moved = DueDate(year: 2026, month: 3, day: 27, hour: 10)
        _ = try await provider(anchor: timed).apply(dueEdit(moved), to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.count == 1)
        #expect(store.reanchorCalls.first?.offsets == [evening])
        #expect(store.reanchorCalls.first?.oldDue == timed)
        #expect(store.reanchorCalls.first?.id == "r1")
        #expect(anchors.setCalls == [["r1": moved]])
    }

    @Test func listWithoutAnchor_reanchorsFromTheDueDateTheReminderHad() async throws {
        let moved = DueDate(year: 2026, month: 3, day: 30, hour: 14)
        _ = try await provider(anchor: nil).apply(dueEdit(moved), to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.map(\.oldDue) == [timed])
        #expect(anchors.written["r1"]?.anchor == moved)
    }

    @Test func anchorBehindTheDueDate_winsOverTheDueDateTheReminderHad() async throws {
        // The due date was moved in the Reminders app and no load has caught up yet: the alarms still match the older one.
        let older = DueDate(year: 2026, month: 3, day: 20, hour: 14)
        let moved = DueDate(year: 2026, month: 3, day: 28, hour: 14)
        _ = try await provider(anchor: older).apply(dueEdit(moved), to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.map(\.oldDue) == [older])
        #expect(anchors.written["r1"]?.anchor == moved)
    }

    @Test func anyWriteCatchesUpWithAnAnchorBehindTheDueDate() async throws {
        let older = DueDate(year: 2026, month: 3, day: 20, hour: 14)
        var edit = TaskEdit()
        edit.title = .set("Neuer Titel")
        _ = try await provider(anchor: older).apply(edit, to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.map(\.oldDue) == [older])
        #expect(anchors.written["r1"]?.anchor == timed)
    }

    @Test func timedToAllDay_andBack_reanchorsBothWays() async throws {
        let sut = provider(anchor: timed)
        let allDay = DueDate(year: 2026, month: 3, day: 27)
        _ = try await sut.apply(dueEdit(allDay), to: id, expectedVersion: nil)
        _ = try await sut.apply(dueEdit(timed), to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.map(\.oldDue) == [timed, allDay])
        #expect(anchors.setCalls == [["r1": allDay], ["r1": timed]])
    }

    @Test func unchangedDue_withMatchingAnchor_writesNothing() async throws {
        var edit = TaskEdit()
        edit.title = .set("Neuer Titel")
        _ = try await provider(anchor: timed).apply(edit, to: id, expectedVersion: nil)
        _ = try await provider(anchor: timed).apply(dueEdit(timed), to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.isEmpty)
        #expect(anchors.setCalls.isEmpty)
    }

    @Test func unchangedDue_withoutAnchor_onlyAdoptsTheDueDate() async throws {
        var edit = TaskEdit()
        edit.title = .set("Neuer Titel")
        _ = try await provider(anchor: nil).apply(edit, to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.isEmpty)
        #expect(anchors.setCalls == [["r1": timed]])
    }

    @Test func withoutTimeOfDayAlarms_touchesNothing() async throws {
        let sut = provider(written: false)
        _ = try await sut.apply(dueEdit(DueDate(year: 2026, month: 3, day: 28, hour: 9)), to: id, expectedVersion: nil)
        _ = try await sut.apply(dueEdit(timed), to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.isEmpty)
        #expect(anchors.setCalls.isEmpty)
    }

    @Test func removedDue_reanchorsNothing_andKeepsTheAnchor() async throws {
        _ = try await provider(anchor: timed).apply(dueEdit(nil), to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.isEmpty)
        #expect(anchors.written["r1"]?.anchor == timed)
        // The due date comes back later: the alarms still count from the one they were written for.
        let back = DueDate(year: 2026, month: 4, day: 2, hour: 14)
        _ = try await provider(anchor: timed).apply(dueEdit(back), to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.map(\.oldDue) == [timed])
    }

    @Test func completingARepeatingReminder_andUndoingIt_followsTheOccurrenceThatCounts() async throws {
        store.records["r1"]?.recurrence = Recurrence(rule: .weekly(interval: 1, weekdays: []), start: PlanDay(timed), end: nil, count: nil)
        let next = DueDate(year: 2026, month: 4, day: 3, hour: 14)
        store.advanceDueOnCompletion = { _ in next }
        let sut = provider(anchor: timed)

        var complete = TaskEdit()
        complete.isCompleted = .set(true)
        let advanced = try await sut.apply(complete, to: id, expectedVersion: nil)
        #expect(advanced.due == next)
        #expect(store.reanchorCalls.map(\.oldDue) == [timed])

        // "Rückgängig": the earlier occurrence comes back, and the alarms count from it again.
        var undo = TaskEdit()
        undo.isCompleted = .set(false)
        undo.due = .set(timed)
        let restored = try await sut.apply(undo, to: id, expectedVersion: nil)
        #expect(restored.due == timed)
        #expect(store.reanchorCalls.map(\.oldDue) == [timed, next])
        #expect(anchors.written["r1"]?.anchor == timed)
    }

    @Test func failingReanchor_doesNotFailTheWrite_andKeepsTheAnchorForAnotherTry() async throws {
        store.reanchorError = TaskWriteError.failed("Kein Zugriff")
        let moved = DueDate(year: 2026, month: 3, day: 28, hour: 9)
        let saved = try await provider(anchor: timed).apply(dueEdit(moved), to: id, expectedVersion: nil)
        #expect(saved.due == moved)
        #expect(store.records["r1"]?.due == moved)
        #expect(anchors.written["r1"]?.anchor == timed)
        #expect(anchors.setCalls.isEmpty)
    }
}
