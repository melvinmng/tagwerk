import Foundation
import Testing
import TagwerkCore
@testable import RemindersKit

/// Every write that changes the due date of a reminder rewrites the time-of-day alarms Tagwerk wrote for it, whichever
/// screen made the change: the provider is the one place all of them pass through.
@MainActor
struct RemindersTaskProviderReanchorTests {
    let store = FakeReminderStore()
    let id = TaskID(source: .reminders, rawValue: "r1")
    let evening = ReminderOffset.at(daysBefore: 1, hour: 18, minute: 0)
    let twoHours = ReminderOffset.before(amount: 2, unit: .hours)
    let timed = DueDate(year: 2026, month: 3, day: 27, hour: 14)

    init() {
        store.listInfos = [ListInfo(id: "list", title: "Liste", colorHex: nil, kind: .local)]
        store.records["r1"] = ReminderRecord(id: "r1", title: "Abgabe", notes: nil, due: timed, ekPriority: 0, isCompleted: false,
                                             listID: "list", lastModified: Date(timeIntervalSince1970: 1))
    }

    /// `written` are the offsets the app reports as written by Tagwerk for the reminder.
    private func provider(written: [ReminderOffset]? = nil) -> RemindersTaskProvider {
        let offsets = written ?? [evening, twoHours]
        return RemindersTaskProvider(store: store, selectedListIDs: { nil }, timeOfDayAlarms: { _ in offsets })
    }

    private func dueEdit(_ due: DueDate?) -> TaskEdit {
        var edit = TaskEdit()
        edit.due = .set(due)
        return edit
    }

    @Test func changedDueTime_reanchorsOnlyTheTimeOfDayAlarms() async throws {
        _ = try await provider().apply(dueEdit(DueDate(year: 2026, month: 3, day: 27, hour: 10)), to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.count == 1)
        #expect(store.reanchorCalls.first?.offsets == [evening])  // "2 hours before" moves with the due date on its own
        #expect(store.reanchorCalls.first?.oldDue == timed)
        #expect(store.reanchorCalls.first?.id == "r1")
    }

    @Test func dateOnlyMove_reanchors() async throws {
        _ = try await provider().apply(dueEdit(DueDate(year: 2026, month: 3, day: 30, hour: 14)), to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.count == 1)
        #expect(store.reanchorCalls.first?.oldDue == timed)
    }

    @Test func timedToAllDay_andBack_reanchorsBothWays() async throws {
        let sut = provider()
        let allDay = DueDate(year: 2026, month: 3, day: 27)
        _ = try await sut.apply(dueEdit(allDay), to: id, expectedVersion: nil)
        _ = try await sut.apply(dueEdit(timed), to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.map(\.oldDue) == [timed, allDay])
    }

    @Test func unchangedDue_reanchorsNothing() async throws {
        var edit = TaskEdit()
        edit.title = .set("Neuer Titel")
        _ = try await provider().apply(edit, to: id, expectedVersion: nil)
        _ = try await provider().apply(dueEdit(timed), to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.isEmpty)
    }

    @Test func withoutTimeOfDayAlarms_reanchorsNothing() async throws {
        // No override at all, or only distances: nothing of Tagwerk's has to be rewritten.
        for written in [[], [twoHours, .before(amount: 1, unit: .days)]] as [[ReminderOffset]] {
            _ = try await provider(written: written).apply(dueEdit(DueDate(year: 2026, month: 3, day: 28, hour: 9)), to: id,
                                                           expectedVersion: nil)
            _ = try await provider(written: written).apply(dueEdit(timed), to: id, expectedVersion: nil)
        }
        #expect(store.reanchorCalls.isEmpty)
    }

    @Test func removedDue_reanchorsNothing() async throws {
        _ = try await provider().apply(dueEdit(nil), to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.isEmpty)
    }

    @Test func dueWithoutEarlierDue_reanchorsNothing() async throws {
        store.records["r1"]?.due = nil
        _ = try await provider().apply(dueEdit(timed), to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.isEmpty)
    }

    @Test func completingARepeatingReminder_andUndoingIt_reanchorsToTheOccurrenceThatCounts() async throws {
        store.records["r1"]?.recurrence = Recurrence(rule: .weekly(interval: 1, weekdays: []), start: PlanDay(timed), end: nil, count: nil)
        store.advanceDueOnCompletion = { DueDate(year: $0.year, month: $0.month, day: $0.day + 7, hour: $0.hour) }
        let next = DueDate(year: 2026, month: 4, day: 3, hour: 14)
        let sut = provider()

        var complete = TaskEdit()
        complete.isCompleted = .set(true)
        let advanced = try await sut.apply(complete, to: id, expectedVersion: nil)
        #expect(advanced.due == next)
        #expect(!advanced.isCompleted)
        #expect(store.reanchorCalls.map(\.oldDue) == [timed])

        // "Rückgängig": the earlier occurrence comes back, and the alarms count from it again.
        var undo = TaskEdit()
        undo.isCompleted = .set(false)
        undo.due = .set(timed)
        let restored = try await sut.apply(undo, to: id, expectedVersion: nil)
        #expect(restored.due == timed)
        #expect(store.reanchorCalls.map(\.oldDue) == [timed, next])
        #expect(store.reanchorCalls.allSatisfy { $0.offsets == [evening] })
    }

    @Test func failingReanchor_doesNotFailTheWriteOfTheDueDate() async throws {
        store.reanchorError = TaskWriteError.failed("Kein Zugriff")
        let moved = DueDate(year: 2026, month: 3, day: 28, hour: 9)
        let saved = try await provider().apply(dueEdit(moved), to: id, expectedVersion: nil)
        #expect(saved.due == moved)
        #expect(store.records["r1"]?.due == moved)
    }
}
