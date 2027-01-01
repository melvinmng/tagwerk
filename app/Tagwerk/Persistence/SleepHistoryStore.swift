import Foundation
import SwiftData

/// Only completed recordings made by the Tagwerk timer are portable.
@Model
final class SleepNightRecord {
    static let tagwerk = "tagwerk"
    @Attribute(.unique) var id: UUID
    var sourceRaw: String
    var start: Date
    var end: Date
    var snores: Int?
    var timeZoneID: String?

    init(_ night: Night) {
        id = night.id
        sourceRaw = Self.tagwerk
        start = night.start
        end = night.end
        snores = night.snores
        timeZoneID = night.timeZoneID
    }

    var night: Night {
        Night(id: id, start: start, end: end, snores: snores, timeZoneID: timeZoneID)
    }
}

extension Night {
    var isValid: Bool {
        guard start >= .distantPast, end <= .distantFuture, start <= end, (snores ?? 0) >= 0 else { return false }
        if let timeZoneID { return TimeZone(identifier: timeZoneID) != nil }
        return true
    }
}

@MainActor
public struct SleepHistoryStore {
    enum Failure: Error, Equatable { case invalidData, conflictingID, staleEdit, pendingMigration }

    static let legacyKey = "wake.nights"
    private let context: ModelContext
    private let save: (ModelContext) throws -> Void

    public init(context: ModelContext) {
        self.init(context: context, save: { try $0.save() })
    }

    init(context: ModelContext, save: @escaping (ModelContext) throws -> Void) {
        self.context = context
        self.save = save
    }

    /// The wake instant assigns each night to exactly one half-open interval. Build the
    /// boundaries with the reporting calendar, including on 23- and 25-hour days.
    public func nights(endingIn interval: Range<Date>? = nil) throws -> [Night] {
        let source = SleepNightRecord.tagwerk
        var descriptor = FetchDescriptor<SleepNightRecord>(predicate: #Predicate { $0.sourceRaw == source })
        if let interval {
            let from = interval.lowerBound
            let until = interval.upperBound
            descriptor.predicate = #Predicate { $0.sourceRaw == source && $0.end >= from && $0.end < until }
        }
        let nights = try context.fetch(descriptor).map(\.night)
        guard nights.allSatisfy(\.isValid), Set(nights.map(\.id)).count == nights.count else { throw Failure.invalidData }
        return nights.sorted { lhs, rhs in
            if lhs.end != rhs.end { return lhs.end > rhs.end }
            if lhs.start != rhs.start { return lhs.start > rhs.start }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    /// Resolve a queued local export without reading unrelated nights or a different source.
    func night(id: UUID) throws -> Night? {
        let source = SleepNightRecord.tagwerk
        let descriptor = FetchDescriptor<SleepNightRecord>(predicate: #Predicate { $0.sourceRaw == source && $0.id == id })
        guard let night = try context.fetch(descriptor).first?.night else { return nil }
        guard night.isValid else { throw Failure.invalidData }
        return night
    }

    /// Validate the complete legacy array before writing. A crash between save and
    /// removal replays identical UUIDs safely. Conflicting bytes stay recoverable.
    func migrate(defaults: UserDefaults) throws {
        guard let value = defaults.object(forKey: Self.legacyKey) else { return }
        // Only this known, origin-less timer format is local by definition. Never
        // discard unknown fields (for example an imported sample's provenance).
        let keys: Set<String> = ["id", "start", "end", "snores", "timeZoneID"]
        guard let data = value as? Data,
              let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              rows.allSatisfy({ keys.isSuperset(of: $0.keys) }) else { throw Failure.invalidData }
        let nights = try JSONDecoder().decode([Night].self, from: data)
        try insert(nights)
        guard defaults.data(forKey: Self.legacyKey) == data else { throw Failure.pendingMigration }
        defaults.removeObject(forKey: Self.legacyKey)
    }

    func insert(_ nights: [Night]) throws {
        guard !nights.isEmpty else { return }
        var known: [UUID: Night] = [:]
        let records = try context.fetch(FetchDescriptor<SleepNightRecord>())
        for record in records where record.sourceRaw == SleepNightRecord.tagwerk {
            known[record.id] = record.night
        }
        let reserved = Set(records.filter { $0.sourceRaw != SleepNightRecord.tagwerk }.map(\.id))
        var additions: [Night] = []
        for night in nights {
            guard night.isValid else { throw Failure.invalidData }
            guard !reserved.contains(night.id) else { throw Failure.conflictingID }
            if let existing = known[night.id] {
                guard existing == night else { throw Failure.conflictingID }
            } else {
                known[night.id] = night
                additions.append(night)
            }
        }
        guard !additions.isEmpty else {
            // An identical row can still be an unsaved insertion in the shared context.
            if context.hasChanges { try context.save() }
            return
        }
        try commit {
            for night in additions { context.insert(SleepNightRecord(night)) }
        }
    }

    func remove(_ nights: [Night]) throws {
        let records = try nights.map(matching)
        try commit {
            for record in records { context.delete(record) }
        }
    }

    func setEnd(of original: Night, to end: Date) throws {
        let record = try matching(original)
        guard end > original.start, end <= .distantFuture else { throw Failure.invalidData }
        try commit { record.end = end }
    }

    private func matching(_ night: Night) throws -> SleepNightRecord {
        let id = night.id
        let descriptor = FetchDescriptor<SleepNightRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try context.fetch(descriptor).first,
              record.sourceRaw == SleepNightRecord.tagwerk, record.night == night else { throw Failure.staleEdit }
        return record
    }

    // Use the observed app context for incremental sync. Flush unrelated edits before
    // starting so a failed sleep write can only roll back its own changes.
    private func commit(_ mutate: () -> Void) throws {
        if context.hasChanges { try context.save() }
        mutate()
        do { try save(context) }
        catch {
            context.rollback()
            throw error
        }
    }
}
