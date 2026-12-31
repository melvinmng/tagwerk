import Foundation
import SwiftData
import TagwerkCore

/// An experiment is one portable value. A deletion or conflict must cover its frozen
/// definition, original draw and observations together, including both halves of each pair.
struct ExperimentBackup: Codable, Equatable {
    static let modelName = "ExperimentRecord"
    static let dayModelName = "ExperimentDayRecord"
    enum Failure: Error { case invalidData, conflictingID, overlappingPlans }

    let id: UUID
    let details: PersonalExperiment.Details
    let days: [ExperimentDay]

    static func ratingCount(in values: [Self]) -> Int {
        values.reduce(0) { count, value in count + value.days.count { $0.rating != nil } }
    }

    /// Use the same checks for the local store, encrypted files and private snapshots.
    /// Never enumerate a seeded schedule, even when it contains millions of untouched days.
    static func validated(_ values: [Self], calendar: Calendar = .tagwerk) throws -> [PersonalExperiment] {
        var seen = Set<UUID>()
        let experiments = try values.map { value in
            guard seen.insert(value.id).inserted else { throw Failure.conflictingID }
            return try value.experiment(calendar: calendar)
        }
        // A receiving device can still be on the previous routine day. Compare the
        // frozen civil dates, independent of the current time or the device's zone.
        // An early stop permits another experiment to start even on the same day.
        let draws = experiments.filter { $0.details.stoppedOn == nil }.sorted { $0.firstDay < $1.firstDay }
        for (earlier, later) in zip(draws, draws.dropFirst()) where earlier.end >= later.firstDay {
            throw Failure.overlappingPlans
        }
        return experiments
    }

    private func experiment(calendar: Calendar) throws -> PersonalExperiment {
        let plan = details.plan
        // For full-row draws only the dates and pair keys come from the schedule.
        // The persisted A/B assignments remain authoritative.
        guard plan.isValid,
              let draw = ExperimentDay.schedule(start: plan.start, weekdays: plan.weekdays, weeks: plan.weeks,
                                                calendar: calendar, seed: details.drawSeed ?? 0),
              let end = draw.last?.day,
              details.drawSeed != nil || days.count == draw.count,
              (details.stoppedAt == nil) == (details.stoppedOn == nil) else { throw Failure.invalidData }
        if let stop = details.stoppedOn {
            var civil = calendar
            civil.timeZone = .gmt
            guard stop <= end, civil.maximumRange(of: .year)?.contains(stop.year) == true,
                  (1...12).contains(stop.month), (1...31).contains(stop.day),
                  PlanDay(date: stop.startDate(in: civil), calendar: civil) == stop else { throw Failure.invalidData }
        }
        var previous: PlanDay?
        var pending: [PlanDay: ExperimentArm] = [:]
        for entry in days {
            guard previous.map({ $0 < entry.day }) ?? true,
                  (plan.start...end).contains(entry.day), (1...12).contains(entry.day.month), (1...31).contains(entry.day.day),
                  let index = draw.index(of: entry.day) else { throw Failure.invalidData }
            let planned = draw[index]
            guard planned.pair == entry.pair, details.drawSeed == nil || planned.arm == entry.arm else {
                throw Failure.invalidData
            }
            if entry.day == entry.pair {
                pending[entry.pair] = entry.arm
            } else {
                guard let first = pending.removeValue(forKey: entry.pair), first != entry.arm else { throw Failure.invalidData }
            }
            let answered = entry.rating != nil || entry.actual != nil || entry.context != nil
            guard entry.rating.map({ (1...5).contains($0) }) ?? true,
                  entry.omission == nil || !answered,
                  !entry.released || (plan.kind == .buffer && entry.arm == .a),
                  (entry.firstEntry == nil) == (entry.lastEdit == nil),
                  entry.firstEntry != nil || (!answered && entry.omission == nil && entry.hadConflict == nil) else {
                throw Failure.invalidData
            }
            previous = entry.day
        }
        guard pending.isEmpty else { throw Failure.invalidData }
        return PersonalExperiment(id: id, details: details, days: days, schedule: details.drawSeed == nil ? nil : draw)
    }

    /// The plan and assignments are immutable. Reusing an ID for a different draw
    /// must never replace a local experiment, even if every pair is valid in isolation.
    static func checkIdentities(_ values: [Self], against existing: [Self]) throws {
        var known: [UUID: Self] = [:]
        for value in existing { known[value.id] = value }
        for value in values {
            guard let prior = known[value.id] else { continue }
            guard prior.details.plan == value.details.plan, prior.details.createdAt == value.details.createdAt,
                  prior.details.drawSeed == value.details.drawSeed,
                  value.details.drawSeed != nil || prior.days.map(\.arm) == value.days.map(\.arm) else {
                throw Failure.conflictingID
            }
        }
    }

    @MainActor
    static func collect(in context: ModelContext) throws -> [Self] {
        let values = try ExperimentRecords(in: context).values
        _ = try validated(values)
        return values
    }

    @MainActor
    static func replace(_ values: [Self], in context: ModelContext) throws {
        _ = try validated(values)
        var records = try ExperimentRecords(in: context)
        _ = try validated(records.values)
        try checkIdentities(values, against: records.values)
        try records.replace(with: values, in: context)
    }
}

/// A throwing fetch of both tables. Never turn a failed query, broken key or orphan into a deletion.
@MainActor
struct ExperimentRecords {
    private var definitions: [UUID: (record: ExperimentRecord, details: PersonalExperiment.Details)] = [:]
    private var rows: [String: (record: ExperimentDayRecord, day: ExperimentDay)] = [:]
    let values: [ExperimentBackup]

    init(in context: ModelContext) throws {
        let decoder = JSONDecoder()
        let plans = try context.fetch(FetchDescriptor<ExperimentRecord>())
        let entries = try context.fetch(FetchDescriptor<ExperimentDayRecord>())
        var grouped: [UUID: [ExperimentDay]] = [:]
        for row in entries {
            let day = try decoder.decode(ExperimentDay.self, from: row.dayData)
            guard row.key == ExperimentDayRecord.key(row.experimentID, day.day), rows[row.key] == nil else {
                throw ExperimentBackup.Failure.invalidData
            }
            rows[row.key] = (row, day)
            grouped[row.experimentID, default: []].append(day)
        }
        var result: [ExperimentBackup] = []
        for record in plans {
            guard definitions[record.id] == nil else { throw ExperimentBackup.Failure.conflictingID }
            let details = try decoder.decode(PersonalExperiment.Details.self, from: record.detailsData)
            definitions[record.id] = (record, details)
            let days = (grouped.removeValue(forKey: record.id) ?? []).sorted { $0.day < $1.day }
            result.append(ExperimentBackup(id: record.id, details: details, days: days))
        }
        guard grouped.isEmpty else { throw ExperimentBackup.Failure.invalidData }
        values = result.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// Stage changes in the caller's transaction. Keep existing unique keys in place.
    fileprivate mutating func replace(with incoming: [ExperimentBackup], in context: ModelContext) throws {
        let encoder = JSONEncoder()
        for value in incoming {
            if let prior = definitions.removeValue(forKey: value.id) {
                if prior.details != value.details { prior.record.detailsData = try encoder.encode(value.details) }
            } else {
                context.insert(try ExperimentRecord(id: value.id, details: value.details))
            }
            for day in value.days {
                if let prior = rows.removeValue(forKey: ExperimentDayRecord.key(value.id, day.day)) {
                    if prior.day != day { prior.record.dayData = try encoder.encode(day) }
                } else {
                    context.insert(try ExperimentDayRecord(id: value.id, entry: day))
                }
            }
        }
        for row in rows.values { context.delete(row.record) }
        for definition in definitions.values { context.delete(definition.record) }
    }
}
