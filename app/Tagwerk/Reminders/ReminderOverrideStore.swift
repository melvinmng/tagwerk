import Foundation
import Observation
import RemindersKit
import SwiftData
import TagwerkCore

/// Reads and writes the per-entry reminder lists (plan P4). Reading never inserts a record.
@MainActor
@Observable
final class ReminderOverrideStore {
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let now: () -> Date
    /// Counts every change, so the notification plan can notice that an override changed.
    private(set) var revision = 0

    init(context: ModelContext, now: @escaping () -> Date = Date.init) {
        self.context = context
        self.now = now
    }

    /// The records were replaced behind the store (a restore): everything that follows `revision` reads them again.
    func noteExternalChange() {
        revision += 1
    }

    /// All readable overrides by `itemKey`.
    func overrides() -> [String: [ReminderOverride]] {
        let records = (try? context.fetch(FetchDescriptor<ReminderOverrideRecord>())) ?? []
        return Dictionary(grouping: records.compactMap(\.override), by: \.itemKey)
    }

    func overrides(for itemKey: String) -> [ReminderOverride] {
        let descriptor = FetchDescriptor<ReminderOverrideRecord>(predicate: #Predicate { $0.itemKey == itemKey })
        let records = (try? context.fetch(descriptor)) ?? []
        return records.compactMap(\.override)
    }

    /// Stores the override, replacing one with the same item and scope. `anchorDue` is the due date the alarms of an Apple
    /// reminder were written for; left as it is unless set (`.set(nil)` forgets it).
    func save(_ override: ReminderOverride, anchorDue: FieldChange<DueDate?> = .unchanged) throws {
        let key = ReminderOverrideRecord.key(itemKey: override.itemKey, scope: override.scope)
        let record: ReminderOverrideRecord
        if let existing = try fetch(key: key) {
            existing.update(from: override, at: now())
            record = existing
        } else {
            record = ReminderOverrideRecord(override, updatedAt: now())
            context.insert(record)
        }
        if case .set(let due) = anchorDue { record.anchorDue = due }
        try context.save()
        revision += 1
    }

    func remove(itemKey: String, scope: ReminderOverride.Scope) throws {
        guard let existing = try fetch(key: ReminderOverrideRecord.key(itemKey: itemKey, scope: scope)) else { return }
        context.delete(existing)
        try context.save()
        revision += 1
    }

    func removeAll(itemKey: String) throws {
        guard Self.deleteRecords(itemKey: itemKey, in: context) > 0 else { return }
        try context.save()
        revision += 1
    }

    /// Removes "only this one" overrides of repeating tasks whose due date lies before `today`: the series moved on.
    @discardableResult
    func removeStaleOnlyDue(today: PlanDay) -> Int {
        let records = (try? context.fetch(FetchDescriptor<ReminderOverrideRecord>())) ?? []
        var removed = 0
        for record in records {
            guard case .onlyDue(let due)? = record.override?.scope, PlanDay(due) < today else { continue }
            context.delete(record)
            removed += 1
        }
        if removed > 0, (try? context.save()) != nil { revision += 1 }
        return removed
    }

    /// A repeating local task was moved to another due date by hand: its "only this one" list goes along, because it belongs to
    /// this occurrence, which is still the same one. A list that exists for the new due date already stays. Does not save (the
    /// write of the task saves); returns whether a record changed.
    @discardableResult
    static func moveOnlyDue(itemKey: String, from oldDue: DueDate, to newDue: DueDate, in context: ModelContext) -> Bool {
        guard oldDue != newDue else { return false }
        let oldKey = ReminderOverrideRecord.key(itemKey: itemKey, scope: .onlyDue(oldDue))
        let newKey = ReminderOverrideRecord.key(itemKey: itemKey, scope: .onlyDue(newDue))
        let descriptor = FetchDescriptor<ReminderOverrideRecord>(predicate: #Predicate { $0.itemKey == itemKey })
        let records = (try? context.fetch(descriptor)) ?? []
        guard let old = records.first(where: { $0.key == oldKey }) else { return false }
        if records.contains(where: { $0.key == newKey }) {
            context.delete(old)
        } else if let moved = old.override {
            context.delete(old)
            context.insert(ReminderOverrideRecord(ReminderOverride(itemKey: itemKey, scope: .onlyDue(newDue), storage: moved.storage,
                                                                    offsets: moved.offsets), updatedAt: old.updatedAt))
        } else {
            return false
        }
        return true
    }

    /// Deletes every record of an entry without saving (used by the deletion of a local task, which saves itself).
    @discardableResult
    static func deleteRecords(itemKey: String, in context: ModelContext) -> Int {
        let descriptor = FetchDescriptor<ReminderOverrideRecord>(predicate: #Predicate { $0.itemKey == itemKey })
        let records = (try? context.fetch(descriptor)) ?? []
        for record in records { context.delete(record) }
        return records.count
    }

    private func fetch(key: String) throws -> ReminderOverrideRecord? {
        var descriptor = FetchDescriptor<ReminderOverrideRecord>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }
}

/// The time-of-day alarms Tagwerk wrote for Apple reminders, and the due date they match (see `AlarmAnchorReconciler`). Apple
/// reminders keep one list for all repetitions (`.always`, written to EventKit). Alarms made in the Reminders app and
/// distances before the due date are not part of it: only a time of day has to be written again when the due date moves.
extension ReminderOverrideStore: AlarmAnchorStore {
    private static let recordPrefix = ReminderOverride.key(task: TaskID(source: .reminders, rawValue: ""))

    func writtenAlarms() -> [String: WrittenAlarms] {
        var result: [String: WrittenAlarms] = [:]
        for record in appleListRecords() where record.itemKey.hasPrefix(Self.recordPrefix) {
            guard let alarms = Self.timeOfDayAlarms(of: record) else { continue }
            result[String(record.itemKey.dropFirst(Self.recordPrefix.count))] = alarms
        }
        return result
    }

    func writtenAlarms(forReminder id: String) -> WrittenAlarms? {
        let itemKey = ReminderOverride.key(task: TaskID(source: .reminders, rawValue: id))
        return appleListRecords().first { $0.itemKey == itemKey }.flatMap(Self.timeOfDayAlarms(of:))
    }

    /// Does not change `revision`: the anchor does not alter any notification.
    func setAnchors(_ anchors: [String: DueDate]) {
        var changed = false
        for record in appleListRecords() where record.itemKey.hasPrefix(Self.recordPrefix) {
            guard let due = anchors[String(record.itemKey.dropFirst(Self.recordPrefix.count))], record.anchorDue != due else { continue }
            record.anchorDue = due
            changed = true
        }
        if changed { try? context.save() }
    }

    private func appleListRecords() -> [ReminderOverrideRecord] {
        let storage = ReminderOverride.Storage.eventKit.rawValue
        let always = "always"
        let descriptor = FetchDescriptor<ReminderOverrideRecord>(predicate: #Predicate { $0.storageRaw == storage && $0.scopeRaw == always })
        return (try? context.fetch(descriptor)) ?? []
    }

    /// `nil` for a list without a time-of-day alarm, which has nothing to keep on its due date.
    private static func timeOfDayAlarms(of record: ReminderOverrideRecord) -> WrittenAlarms? {
        let timeOfDay = (record.override?.offsets ?? []).filter { if case .at = $0 { true } else { false } }
        return timeOfDay.isEmpty ? nil : WrittenAlarms(offsets: timeOfDay, anchor: record.anchorDue)
    }
}
