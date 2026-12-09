import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The time-of-day alarms Tagwerk wrote for an Apple reminder and the due date they match (the anchor), over the real override
/// store, the real provider and a fake Reminders store. All data is invented.
@MainActor
struct AlarmAnchorTests {
    let container: ModelContainer
    let overrides: ReminderOverrideStore
    let store: InMemoryReminderStore
    let id = TaskID(source: .reminders, rawValue: "r1")
    let evening = ReminderOffset.at(daysBefore: 1, hour: 18, minute: 0)
    let twoHours = ReminderOffset.before(amount: 2, unit: .hours)
    /// A Sunday before the change to summer time (Europe/Berlin, 29 March 2026).
    let due = DueDate(year: 2026, month: 3, day: 22, hour: 14)
    let defaults = ReminderDefaults.legacy(leadTimeMinutes: 120)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        overrides = ReminderOverrideStore(context: container.mainContext)
        let record = ReminderRecord(id: "r1", title: "Abgabe", notes: nil, due: due, ekPriority: 0, isCompleted: false, listID: "list",
                                    lastModified: Date(timeIntervalSince1970: 1))
        store = InMemoryReminderStore(lists: [ListInfo(id: "list", title: "Liste", colorHex: nil, kind: .local)], records: [record])
    }

    private var key: String { ReminderOverride.key(task: id) }
    private var provider: RemindersTaskProvider { RemindersTaskProvider(store: store, selectedListIDs: { nil }, alarmAnchors: overrides) }
    private var item: TaskItem {
        let base = makeTask("Abgabe", source: .reminders, due: due)
        return TaskItem(id: id, title: "Abgabe", notes: nil, due: due, priority: nil, estimateMinutes: nil, isCompleted: false,
                        container: base.container, url: nil, version: "1", editableFields: base.editableFields)
    }

    private func writeList(_ offsets: [ReminderOffset], anchor: DueDate? = nil) throws {
        try overrides.save(ReminderOverride(itemKey: key, scope: .always, storage: .eventKit, offsets: offsets),
                           anchorDue: .set(anchor))
    }

    private func anchor() -> DueDate? { overrides.writtenAlarms(forReminder: "r1")?.anchor }

    // MARK: Record and store

    @Test func anchor_roundTripsInTheRecord_andStaysWhenTheListIsSavedAgainWithoutOne() throws {
        let anchored = DueDate(year: 2026, month: 3, day: 29, hour: 14)
        try writeList([evening], anchor: anchored)
        #expect(anchor() == anchored)
        // A save that says nothing about the anchor leaves it; `.set(nil)` forgets it.
        try overrides.save(ReminderOverride(itemKey: key, scope: .always, storage: .eventKit, offsets: [evening, twoHours]))
        #expect(anchor() == anchored)
        try overrides.save(ReminderOverride(itemKey: key, scope: .always, storage: .eventKit, offsets: [evening]), anchorDue: .set(nil))
        #expect(anchor() == nil)
    }

    @Test func recordWrittenBeforeTheAnchorExisted_hasNone() throws {
        // The attribute is optional, so a store from before it was added opens without a mapping and reads `nil`.
        let record = ReminderOverrideRecord(ReminderOverride(itemKey: key, scope: .always, storage: .eventKit, offsets: [evening]))
        #expect(record.anchorDueData == nil && record.anchorDue == nil)
        container.mainContext.insert(record)
        try container.mainContext.save()
        #expect(overrides.writtenAlarms() == ["r1": WrittenAlarms(offsets: [evening], anchor: nil)])
    }

    @Test func settingAnchors_changesNoRevision_andOnlyTheNamedReminders() throws {
        try writeList([evening], anchor: due)
        let other = ReminderOverride.key(task: TaskID(source: .reminders, rawValue: "r2"))
        try overrides.save(ReminderOverride(itemKey: other, scope: .always, storage: .eventKit, offsets: [evening]), anchorDue: .set(due))
        let revision = overrides.revision
        let moved = DueDate(year: 2026, month: 3, day: 29, hour: 14)
        overrides.setAnchors(["r1": moved, "unknown": moved])
        #expect(overrides.revision == revision)
        #expect(overrides.writtenAlarms(forReminder: "r1")?.anchor == moved)
        #expect(overrides.writtenAlarms(forReminder: "r2")?.anchor == due)
    }

    // MARK: The editor writes the anchor

    @Test func editorSave_recordsTheDueDateTheAlarmsWereWrittenFor() async throws {
        let reminders = TaskReminderModel(item: item, overrides: overrides, reminderStore: store, defaults: defaults)
        reminders.list.setList([evening, twoHours])
        try reminders.save(due: due, recurring: false)
        #expect(anchor() == due)
        #expect(store.records["r1"]?.alarms.contains { $0.isEquivalent(to: evening) } == true)
    }

    @Test func editorSave_withUnreconciledMove_firstWritesTheOldAlarmsToTheDueDateTheReminderHasNow() throws {
        try writeList([evening], anchor: due)
        let moved = DueDate(year: 2026, month: 3, day: 29, hour: 14)
        store.records["r1"]?.due = moved  // moved in the Reminders app; no load has caught up
        let reminders = TaskReminderModel(item: item, overrides: overrides, reminderStore: store, defaults: defaults)
        reminders.list.setList([evening, twoHours])
        try reminders.save(due: moved, recurring: false)
        #expect(store.reanchorCalls.map(\.oldDue) == [due])
        #expect(anchor() == moved)
    }

    @Test func editorSave_afterTheDueDateChanged_keepsTheAnchorOnTheNewDueDate_inEitherOrder() async throws {
        let moved = DueDate(year: 2026, month: 3, day: 29, hour: 10)
        let provider = provider
        try writeList([evening], anchor: due)

        // Due date first, then the list (as the editor saves), and the other way round.
        var edit = TaskEdit()
        edit.due = .set(moved)
        _ = try await provider.apply(edit, to: id, expectedVersion: nil)
        #expect(anchor() == moved)
        let reminders = TaskReminderModel(item: item, overrides: overrides, reminderStore: store, defaults: defaults)
        reminders.list.setList([evening, twoHours])
        try reminders.save(due: moved, recurring: false)
        #expect(anchor() == moved)

        var back = TaskEdit()
        back.due = .set(due)
        _ = try await provider.apply(back, to: id, expectedVersion: nil)
        #expect(anchor() == due)
        #expect(store.reanchorCalls.map(\.oldDue) == [due, moved])
    }

    @Test func takingTheListOff_forgetsTheRecordAndItsAnchor() throws {
        try writeList([evening], anchor: due)
        let reminders = TaskReminderModel(item: item, overrides: overrides, reminderStore: store, defaults: defaults)
        reminders.list.useDefault()
        try reminders.save(due: due, recurring: false)
        #expect(overrides.writtenAlarms(forReminder: "r1") == nil)
    }

    // MARK: The provider keeps the anchor

    @Test func providerRewrite_afterAListAction_movesTheAnchor() async throws {
        try writeList([evening], anchor: due)
        let next = DueDate(year: 2026, month: 3, day: 29, hour: 14)
        var edit = TaskEdit()
        edit.due = .set(next)
        _ = try await provider.apply(edit, to: id, expectedVersion: nil)
        #expect(store.reanchorCalls.map(\.oldDue) == [due])
        #expect(anchor() == next)
    }

    @Test func providerRewrite_thatFails_keepsTheAnchor() async throws {
        try writeList([evening], anchor: due)
        store.reanchorError = "Kein Zugriff"
        var edit = TaskEdit()
        edit.due = .set(DueDate(year: 2026, month: 3, day: 29, hour: 14))
        _ = try await provider.apply(edit, to: id, expectedVersion: nil)
        #expect(anchor() == due)
    }

    // MARK: Reconciling on load

    @Test func loadAfterAMoveOutsideTagwerk_rewritesTheAlarms_andRecordsTheAnchor() async throws {
        try writeList([evening, twoHours], anchor: due)
        // Completed in the Reminders app: the weekly reminder moved to the day of the change to summer time.
        let next = DueDate(year: 2026, month: 3, day: 29, hour: 14)
        store.records["r1"]?.due = next
        let tasks = try await provider.openTasks()
        #expect(tasks.first?.due == next)
        #expect(store.reanchorCalls.count == 1)
        #expect(store.reanchorCalls.first?.offsets == [evening])  // the distance moves with the due date on its own
        #expect(store.reanchorCalls.first?.oldDue == due)
        #expect(anchor() == next)
    }

    @Test func secondLoad_changesNothing() async throws {
        try writeList([evening], anchor: due)
        store.records["r1"]?.due = DueDate(year: 2026, month: 3, day: 29, hour: 14)
        let sut = provider
        _ = try await sut.openTasks()
        let revision = overrides.revision
        let saves = store.saveCount
        let alarmWrites = store.alarmWrites
        _ = try await sut.openTasks()
        _ = try await sut.openTasks()
        #expect(store.reanchorCalls.count == 1)
        #expect(store.saveCount == saves && store.alarmWrites == alarmWrites)
        #expect(overrides.revision == revision)
    }

    @Test func failedRewrite_isRetriedOnTheNextLoad() async throws {
        try writeList([evening], anchor: due)
        let next = DueDate(year: 2026, month: 3, day: 29, hour: 14)
        store.records["r1"]?.due = next
        store.reanchorError = "Kein Zugriff"
        let sut = provider
        _ = try await sut.openTasks()
        #expect(anchor() == due)
        store.reanchorError = nil
        _ = try await sut.openTasks()
        #expect(store.reanchorCalls.map(\.oldDue) == [due])
        #expect(anchor() == next)
    }

    @Test func legacyRecord_getsTheDueDateAsAnchor_withoutARewrite() async throws {
        try writeList([evening])
        _ = try await provider.openTasks()
        #expect(store.reanchorCalls.isEmpty)
        #expect(anchor() == due)
    }

    @Test func deletedReminder_orOneWithoutDueDate_isSkipped() async throws {
        try writeList([evening], anchor: due)
        store.records["r1"]?.due = nil
        _ = try await provider.openTasks()
        #expect(store.reanchorCalls.isEmpty)
        #expect(anchor() == due)

        store.records["r1"] = nil
        _ = try await provider.openTasks()
        #expect(store.reanchorCalls.isEmpty)
        #expect(overrides.writtenAlarms(forReminder: "r1")?.anchor == due)  // the record is left alone
    }

    @Test func listWithoutTimeOfDayAlarm_isNeverRewritten() async throws {
        try writeList([twoHours], anchor: due)
        store.records["r1"]?.due = DueDate(year: 2026, month: 3, day: 29, hour: 14)
        _ = try await provider.openTasks()
        #expect(store.reanchorCalls.isEmpty)
    }
}
