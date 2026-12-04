import Foundation
import OSLog
import SwiftData
import TagwerkCore

/// Keeps the Health values of each day (active energy, other apps' nutrition), so past days do not change when Health answers
/// differently later. Written when a day is loaded and at the day change.
@MainActor
final class DayHealthStore {
    private let context: ModelContext
    private let logger = Logger(subsystem: "local.tagwerk", category: "health")
    private let now: () -> Date

    init(context: ModelContext, now: @escaping () -> Date = { Date() }) {
        self.context = context
        self.now = now
    }

    /// The stored values of `day`; `nil` when nothing was ever stored for it.
    func value(on day: PlanDay) -> DayHealth? { record(on: day)?.value }

    /// Stored values of the days from `first` to `last`, both included, oldest first.
    func values(from first: PlanDay, to last: PlanDay) -> [DayHealth] {
        let lower = first.dayKey, upper = last.dayKey
        let descriptor = FetchDescriptor<DayHealthRecord>(predicate: #Predicate { $0.dayKey >= lower && $0.dayKey <= upper },
                                                          sortBy: [SortDescriptor(\.dayKey)])
        return ((try? context.fetch(descriptor)) ?? []).map(\.value)
    }

    /// Stores a reading of a day. `isToday` replaces the stored values; a past day only takes what Health delivered (see
    /// `DayHealth.merged`). Returns the value that is stored afterwards.
    @discardableResult
    func record(_ reading: DayHealth, isToday: Bool) -> DayHealth {
        let result = stage(reading, isToday: isToday)
        if result.changed { persist() }
        return result.merged
    }

    /// Batches multiple Health day updates into a single context save.
    func record(_ readings: [(reading: DayHealth, isToday: Bool)]) {
        guard !readings.isEmpty else { return }
        var existingByKey: [String: DayHealthRecord] = [:]
        if let minDay = readings.map(\.reading.day).min(), let maxDay = readings.map(\.reading.day).max() {
            let lower = minDay.dayKey, upper = maxDay.dayKey
            let descriptor = FetchDescriptor<DayHealthRecord>(predicate: #Predicate { $0.dayKey >= lower && $0.dayKey <= upper })
            for record in (try? context.fetch(descriptor)) ?? [] {
                existingByKey[record.dayKey] = record
            }
        }
        var anyChanged = false
        for (reading, isToday) in readings {
            if let existing = existingByKey[reading.day.dayKey] {
                let merged = existing.value.merged(with: reading, overwritingUnknown: isToday)
                if merged != existing.value {
                    existing.apply(merged)
                    existing.updatedAt = now()
                    anyChanged = true
                }
            } else {
                let created = DayHealthRecord(reading, updatedAt: now())
                context.insert(created)
                existingByKey[reading.day.dayKey] = created
                anyChanged = true
            }
        }
        if anyChanged { persist() }
    }

    private func stage(_ reading: DayHealth, isToday: Bool) -> (merged: DayHealth, changed: Bool) {
        if let existing = record(on: reading.day) {
            let merged = existing.value.merged(with: reading, overwritingUnknown: isToday)
            if merged != existing.value {
                existing.apply(merged)
                existing.updatedAt = now()
                return (merged, true)
            }
            return (merged, false)
        }
        context.insert(DayHealthRecord(reading, updatedAt: now()))
        return (reading, true)
    }

    private func persist() {
        do {
            try context.save()
        } catch {
            logger.error("Saving stored Health values failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func record(on day: PlanDay) -> DayHealthRecord? {
        let key = day.dayKey
        let descriptor = FetchDescriptor<DayHealthRecord>(predicate: #Predicate { $0.dayKey == key })
        return (try? context.fetch(descriptor))?.first
    }
}
