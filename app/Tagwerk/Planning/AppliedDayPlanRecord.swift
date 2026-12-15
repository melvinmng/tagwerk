import Foundation
import SwiftData
import TagwerkCore

/// The blocks that "Anwenden" wrote for one day and the planned days the tasks had before, kept for "Rückgängig" (day planner
/// design §7, DT8a). It lives until the end of the day, until another plan is applied for the day, or until its blocks are gone.
struct AppliedDayPlan: Codable, Equatable {
    /// One block that was written.
    struct Block: Codable, Equatable {
        var taskKey: String
        /// The calendar event of the block when it was written.
        var eventID: String
        var start: Date
        var minutes: Int

        var end: Date { start.addingTimeInterval(TimeInterval(minutes * 60)) }
    }

    /// The planned day a task had before its block was written; `day == nil` means it had none.
    struct Assignment: Codable, Equatable {
        var taskKey: String
        var day: PlanDay?
    }

    var day: PlanDay
    var appliedAt: Date
    /// The suggestion batch the blocks come from. Blocks of the same batch (one by one with ✓, or all at once) add up; a block of
    /// another batch starts a new plan.
    var batchID: UUID
    var blocks: [Block]
    var previousAssignments: [Assignment]
}

/// SwiftData record holding one applied plan as JSON. Not part of the backup: it names calendar events of this device.
@Model
final class AppliedDayPlanRecord {
    var dayKey: Int = 0
    var appliedAt: Date = Date()
    var payload: Data = Data()

    init(dayKey: Int, appliedAt: Date, payload: Data) {
        self.dayKey = dayKey
        self.appliedAt = appliedAt
        self.payload = payload
    }
}

/// Reads and writes the applied plans (`AppliedDayPlanRecord`); at most one per day.
@MainActor
final class AppliedDayPlanStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func plan(on day: PlanDay) -> AppliedDayPlan? {
        let key = SuggestionStore.key(day)
        return records().first { $0.dayKey == key }.flatMap { try? JSONDecoder().decode(AppliedDayPlan.self, from: $0.payload) }
    }

    /// Stores `plan` as the only one of its day.
    func save(_ plan: AppliedDayPlan) {
        let key = SuggestionStore.key(plan.day)
        guard let payload = try? JSONEncoder().encode(plan) else { return }
        for record in records() where record.dayKey == key { context.delete(record) }
        context.insert(AppliedDayPlanRecord(dayKey: key, appliedAt: plan.appliedAt, payload: payload))
        try? context.save()
    }

    func remove(day: PlanDay) {
        let key = SuggestionStore.key(day)
        let stale = records().filter { $0.dayKey == key }
        guard !stale.isEmpty else { return }
        for record in stale { context.delete(record) }
        try? context.save()
    }

    /// Drops the plans of days before `today`: the undo state ends with its day. Housekeeping only; it plans nothing.
    func prune(before today: PlanDay) {
        let cutoff = SuggestionStore.key(today)
        let stale = records().filter { $0.dayKey < cutoff }
        guard !stale.isEmpty else { return }
        for record in stale { context.delete(record) }
        try? context.save()
    }

    private func records() -> [AppliedDayPlanRecord] {
        (try? context.fetch(FetchDescriptor<AppliedDayPlanRecord>())) ?? []
    }
}
