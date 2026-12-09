import Foundation
import Testing
import TagwerkCore
@testable import RemindersKit

/// A due date can move without a write from Tagwerk (edited in the Reminders app, a repeating reminder completed there). The
/// load that follows writes the time-of-day alarms again for the due date the reminder has now.
@MainActor
struct AlarmAnchorReconcileTests {
    let store = FakeReminderStore()
    let anchors = FakeAlarmAnchorStore()
    let evening = ReminderOffset.at(daysBefore: 1, hour: 18, minute: 0)
    let timed = DueDate(year: 2026, month: 3, day: 22, hour: 14)

    init() {
        store.listInfos = [ListInfo(id: "list", title: "Liste", colorHex: nil, kind: .local)]
        store.records["r1"] = ReminderRecord(id: "r1", title: "Abgabe", notes: nil, due: timed, ekPriority: 0, isCompleted: false,
                                             listID: "list", lastModified: Date(timeIntervalSince1970: 1))
        anchors.written["r1"] = WrittenAlarms(offsets: [evening], anchor: timed)
    }

    private var provider: RemindersTaskProvider {
        RemindersTaskProvider(store: store, selectedListIDs: { nil }, alarmAnchors: anchors)
    }

    @Test func dueDateThatStillMatchesTheAnchor_costsNoWrite() async throws {
        _ = try await provider.openTasks()
        #expect(store.reanchorCalls.isEmpty)
        #expect(anchors.setCalls.isEmpty)
        #expect(anchors.batchReads == 1)
    }

    @Test func timeChangedOutsideTagwerk_isReconciledOnLoad() async throws {
        let moved = DueDate(year: 2026, month: 3, day: 22, hour: 9)
        store.modifyExternally("r1") { $0.due = moved }
        let tasks = try await provider.openTasks()
        #expect(tasks.first?.due == moved)
        #expect(store.reanchorCalls.count == 1)
        #expect(store.reanchorCalls.first?.offsets == [evening])
        #expect(store.reanchorCalls.first?.oldDue == timed)
        #expect(store.reanchorCalls.first?.id == "r1")
        #expect(anchors.written["r1"]?.anchor == moved)
    }

    @Test func repeatingReminderCompletedOutsideTagwerk_onTheDayOfTheDaylightSavingChange_isReconciled() async throws {
        // Europe/Berlin: 29 March 2026, 02:00 -> 03:00. The Reminders app moved the weekly reminder from 22 to 29 March.
        store.records["r1"]?.recurrence = Recurrence(rule: .weekly(interval: 1, weekdays: []), start: PlanDay(timed), end: nil, count: nil)
        let next = DueDate(year: 2026, month: 3, day: 29, hour: 14)
        store.modifyExternally("r1") { $0.due = next }
        _ = try await provider.openTasks()
        #expect(store.reanchorCalls.map(\.oldDue) == [timed])
        #expect(anchors.written["r1"]?.anchor == next)
    }

    @Test func failedRewrite_isTriedAgainOnTheNextLoad() async throws {
        let moved = DueDate(year: 2026, month: 3, day: 22, hour: 9)
        store.modifyExternally("r1") { $0.due = moved }
        store.reanchorError = TaskWriteError.failed("Kein Zugriff")
        let sut = provider
        let tasks = try await sut.openTasks()
        #expect(tasks.first?.due == moved)  // the load itself does not fail
        #expect(anchors.written["r1"]?.anchor == timed)
        #expect(anchors.setCalls.isEmpty)

        store.reanchorError = nil
        _ = try await sut.openTasks()
        #expect(store.reanchorCalls.map(\.oldDue) == [timed])
        #expect(anchors.written["r1"]?.anchor == moved)
    }

    @Test func secondLoad_isANoOp() async throws {
        store.modifyExternally("r1") { $0.due = DueDate(year: 2026, month: 3, day: 22, hour: 9) }
        let sut = provider
        _ = try await sut.openTasks()
        let saves = store.saveCount
        _ = try await sut.openTasks()
        _ = try await sut.openTasks()
        #expect(store.reanchorCalls.count == 1)
        #expect(anchors.setCalls.count == 1)
        #expect(store.saveCount == saves)
    }

    @Test func listWithoutAnchor_getsTheDueDateAsAnchor_withoutARewrite() async throws {
        anchors.written["r1"] = WrittenAlarms(offsets: [evening], anchor: nil)
        let sut = provider
        _ = try await sut.openTasks()
        #expect(store.reanchorCalls.isEmpty)
        #expect(anchors.setCalls == [["r1": timed]])
        _ = try await sut.openTasks()
        #expect(anchors.setCalls.count == 1)
    }

    @Test func deletedReminder_isSkipped_andItsRecordStays() async throws {
        anchors.written["gone"] = WrittenAlarms(offsets: [evening], anchor: timed)
        store.modifyExternally("r1") { $0.due = DueDate(year: 2026, month: 3, day: 22, hour: 9) }
        _ = try await provider.openTasks()
        #expect(store.reanchorCalls.map(\.id) == ["r1"])
        #expect(anchors.written["gone"]?.anchor == timed)
        #expect(anchors.setCalls.allSatisfy { $0.keys.sorted() == ["r1"] })
    }

    @Test func reminderThatLostItsDueDate_isSkipped_andKeepsItsAnchor() async throws {
        store.modifyExternally("r1") { $0.due = nil }
        _ = try await provider.openTasks()
        #expect(store.reanchorCalls.isEmpty)
        #expect(anchors.setCalls.isEmpty)
        #expect(anchors.written["r1"]?.anchor == timed)
    }

    @Test func reminderOutsideTheLoadedLists_isNotTouched() async throws {
        store.listInfos.append(ListInfo(id: "other", title: "Andere", colorHex: nil, kind: .local))
        store.modifyExternally("r1") { $0.due = DueDate(year: 2026, month: 3, day: 22, hour: 9) }
        let sut = RemindersTaskProvider(store: store, selectedListIDs: { ["other"] }, alarmAnchors: anchors)
        _ = try await sut.openTasks()
        #expect(store.reanchorCalls.isEmpty)
        #expect(anchors.written["r1"]?.anchor == timed)
    }

    @Test func severalReminders_areReconciledAndTheirAnchorsWrittenTogether() async throws {
        store.records["r2"] = ReminderRecord(id: "r2", title: "Zweite", notes: nil, due: timed, ekPriority: 0, isCompleted: false,
                                             listID: "list", lastModified: Date(timeIntervalSince1970: 1))
        anchors.written["r2"] = WrittenAlarms(offsets: [evening], anchor: timed)
        let later = DueDate(year: 2026, month: 4, day: 3, hour: 14)
        store.modifyExternally("r1") { $0.due = later }
        store.modifyExternally("r2") { $0.due = later }
        _ = try await provider.openTasks()
        #expect(Set(store.reanchorCalls.map(\.id)) == ["r1", "r2"])
        #expect(anchors.setCalls == [["r1": later, "r2": later]])
    }

    @Test func withoutAnchorStore_nothingIsReconciled() async throws {
        store.modifyExternally("r1") { $0.due = DueDate(year: 2026, month: 3, day: 22, hour: 9) }
        _ = try await RemindersTaskProvider(store: store, selectedListIDs: { nil }).openTasks()
        #expect(store.reanchorCalls.isEmpty)
    }
}
