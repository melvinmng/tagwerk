import Foundation
import Observation
import SwiftData
import TagwerkCore

enum ExperimentKind: String, Codable, CaseIterable {
    case buffer, studyTime, focusLength, custom
}

enum ExperimentConclusion: String, Codable, CaseIterable {
    case tryA, tryB, repeatComparison, undecided
}

/// The wording and scale are frozen when the experiment starts, including if the app language later changes.
struct ExperimentPlan: Codable, Equatable {
    let kind: ExperimentKind
    var question: String
    var prediction = ""
    var a: String
    var b: String
    var eligibility: String
    var metric: String
    var low: String
    var high: String
    var start: PlanDay
    var weeks = 6
    var weekdays: Set<Int> = [2, 5]
    var lectureEnd = 16 * 60

    var isValid: Bool {
        let fields = [question, a, b, eligibility, metric, low, high]
        return fields.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && !a.matches(b) && !low.matches(high)
            && (kind != .buffer || (0...1410).contains(lectureEnd))
            && [4, 6].contains(weeks) && (1...2).contains(weekdays.count)
            && weekdays.isSubset(of: 1...7)
    }

    func label(_ arm: ExperimentArm) -> String { arm == .a ? a : b }

    /// The earlier option must still be possible when the order is drawn.
    var firstOpportunity: Int? {
        switch kind {
        case .buffer: lectureEnd
        case .studyTime: 8 * 60
        case .focusLength: 15 * 60
        case .custom: nil
        }
    }
}

private extension String {
    func matches(_ other: String) -> Bool {
        trimmingCharacters(in: .whitespacesAndNewlines)
            .localizedCaseInsensitiveCompare(other.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }
}

struct PersonalExperiment: Identifiable, Equatable {
    struct Details: Codable, Equatable {
        let plan: ExperimentPlan
        let createdAt: Date
        var stoppedAt: Date?
        var stoppedOn: PlanDay?
        var conclusion: ExperimentConclusion?
    }

    let id: UUID
    var details: Details
    var days: [ExperimentDay]
    var plan: ExperimentPlan { details.plan }
    var end: PlanDay { days.last?.day ?? plan.start }
    var rated: Int { days.filter { $0.rating != nil }.count }

    func isActive(on routineDay: PlanDay) -> Bool {
        details.stoppedOn == nil && routineDay <= end
    }

    func entry(on day: PlanDay) -> ExperimentDay? {
        days.first { $0.day == day }
    }

    func afterStop(_ day: PlanDay) -> Bool {
        guard let stop = details.stoppedOn else { return false }
        return day > stop || (day == stop && entry(on: day)?.firstEntry == nil)
    }

    func canRecord(on day: PlanDay, today: PlanDay) -> Bool {
        day <= today && !afterStop(day) && entry(on: day) != nil
    }
}

@Model
final class ExperimentRecord {
    @Attribute(.unique) var id: UUID = UUID()
    var detailsData: Data = Data()

    init(id: UUID, details: PersonalExperiment.Details) throws {
        self.id = id
        self.detailsData = try JSONEncoder().encode(details)
    }
}

@Model
final class ExperimentDayRecord {
    @Attribute(.unique) var key: String = ""
    var experimentID: UUID = UUID()
    var dayData: Data = Data()

    init(id: UUID, entry: ExperimentDay) throws {
        self.key = Self.key(id, entry.day)
        self.experimentID = id
        self.dayData = try JSONEncoder().encode(entry)
    }

    static func key(_ id: UUID, _ day: PlanDay) -> String { "\(id.uuidString)/\(day.dayKey)" }
}

/// One local writer shared by the review, routine and planning views. Only publish values after the transaction commits.
/// A separate context keeps a failed save or rollback from affecting pending edits elsewhere in Tagwerk.
@MainActor
@Observable
final class ExperimentStore {
    enum Failure: Error, Equatable { case unreadable, invalidPlan, alreadyRunning, unavailable }

    private let context: ModelContext
    private let now: () -> Date
    let calendar: Calendar
    private(set) var experiments: [PersonalExperiment] = []
    private(set) var loadFailed = false
    var today: PlanDay { RoutineSchedule.routineDay(at: now(), calendar: calendar) }
    var calendarDay: PlanDay { PlanDay(date: now(), calendar: calendar) }
    var active: PersonalExperiment? { experiments.first { $0.isActive(on: today) } }

    init(container: ModelContainer, now: @escaping () -> Date, calendar: Calendar) {
        context = ModelContext(container)
        context.autosaveEnabled = false
        self.now = now
        self.calendar = calendar
        reload()
    }

    func reload() {
        do {
            let definitions = try context.fetch(FetchDescriptor<ExperimentRecord>())
            let rows = try context.fetch(FetchDescriptor<ExperimentDayRecord>())
            let grouped = Dictionary(grouping: rows, by: \.experimentID)
            let decoder = JSONDecoder()
            let loaded = try definitions.map { record in
                let details = try decoder.decode(PersonalExperiment.Details.self, from: record.detailsData)
                let entries = try (grouped[record.id] ?? []).map { row in
                    let entry = try decoder.decode(ExperimentDay.self, from: row.dayData)
                    guard row.key == ExperimentDayRecord.key(record.id, entry.day) else { throw Failure.unreadable }
                    return entry
                }.sorted { $0.day < $1.day }
                guard details.plan.isValid, entries.count == details.plan.weeks * details.plan.weekdays.count,
                      ExperimentComparison(days: entries).pairs.count * 2 == entries.count else { throw Failure.unreadable }
                return PersonalExperiment(id: record.id, details: details, days: entries)
            }
            experiments = loaded.sorted { $0.details.createdAt > $1.details.createdAt }
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }

    func experiment(_ id: UUID) -> PersonalExperiment? { experiments.first { $0.id == id } }

    func recordable(on day: PlanDay) -> (experiment: PersonalExperiment, entry: ExperimentDay)? {
        let current = today
        for experiment in experiments where experiment.canRecord(on: day, today: current) {
            if let entry = experiment.entry(on: day) {
                return (experiment, entry)
            }
        }
        return nil
    }

    func buffer(on day: PlanDay) -> Range<Int>? {
        guard day >= calendarDay, let experiment = active, experiment.plan.kind == .buffer else { return nil }
        return experiment.entry(on: day)?.buffer(startMinutes: experiment.plan.lectureEnd, calendar: calendar)
    }

    func earliestStart(for plan: ExperimentPlan) -> PlanDay {
        let instant = now()
        let current = PlanDay(date: instant, calendar: calendar)
        guard plan.weekdays.contains(current.weekday(in: calendar)), let cutoff = plan.firstOpportunity,
              instant > current.date(wallMinutes: cutoff, calendar: calendar) else { return current }
        return current.adding(days: 1, calendar: calendar)
    }

    @discardableResult
    func start(_ plan: ExperimentPlan, aFirst: () -> Bool = { Bool.random() }) throws -> UUID {
        guard active == nil else { throw Failure.alreadyRunning }
        guard plan.isValid, plan.start >= earliestStart(for: plan),
              let days = ExperimentDay.schedule(start: plan.start, weekdays: plan.weekdays, weeks: plan.weeks,
                                                calendar: calendar, aFirst: aFirst) else { throw Failure.invalidPlan }
        let details = PersonalExperiment.Details(plan: plan, createdAt: now())
        let id = UUID()
        try persist {
            context.insert(try ExperimentRecord(id: id, details: details))
            for day in days { context.insert(try ExperimentDayRecord(id: id, entry: day)) }
        }
        experiments.insert(PersonalExperiment(id: id, details: details, days: days), at: 0)
        return id
    }

    func record(_ entry: ExperimentEntry, id: UUID, on day: PlanDay, conflict: Bool? = nil) throws {
        guard let experiment = experiment(id), experiment.canRecord(on: day, today: today) else { throw Failure.unavailable }
        let timestamp = now()
        try editDay(id: id, on: day) { $0.record(entry, at: timestamp, conflict: conflict) }
    }

    func canToggleRelease(id: UUID, on day: PlanDay) -> Bool {
        guard let experiment = active, experiment.id == id, experiment.plan.kind == .buffer,
              day >= calendarDay, var entry = experiment.entry(on: day) else { return false }
        if entry.released { entry.toggleRelease() }
        guard let window = entry.buffer(startMinutes: experiment.plan.lectureEnd, calendar: calendar) else { return false }
        let end = day.startDate(in: calendar).addingTimeInterval(TimeInterval(window.upperBound * 60))
        return now() < end
    }

    func toggleRelease(id: UUID, on day: PlanDay) throws {
        guard canToggleRelease(id: id, on: day) else { throw Failure.unavailable }
        try editDay(id: id, on: day) { $0.toggleRelease() }
    }

    func stop(_ id: UUID) throws {
        guard active?.id == id else { throw Failure.unavailable }
        let timestamp = now()
        try editDetails(id) {
            $0.stoppedAt = timestamp
            $0.stoppedOn = RoutineSchedule.routineDay(at: timestamp, calendar: calendar)
        }
    }

    func conclude(_ id: UUID, with conclusion: ExperimentConclusion?) throws {
        try editDetails(id) { $0.conclusion = conclusion }
    }

    func delete(_ id: UUID) throws {
        try persist {
            let record = try definition(id)
            let query = FetchDescriptor<ExperimentDayRecord>(predicate: #Predicate { $0.experimentID == id })
            for row in try context.fetch(query) { context.delete(row) }
            context.delete(record)
        }
        experiments.removeAll { $0.id == id }
    }

    private func definition(_ id: UUID) throws -> ExperimentRecord {
        let query = FetchDescriptor<ExperimentRecord>(predicate: #Predicate { $0.id == id })
        guard let row = try context.fetch(query).first else { throw Failure.unavailable }
        return row
    }

    private func editDetails(_ id: UUID, edit: (inout PersonalExperiment.Details) -> Void) throws {
        guard let index = experiments.firstIndex(where: { $0.id == id }) else { throw Failure.unavailable }
        var details = experiments[index].details
        edit(&details)
        try persist {
            let row = try definition(id)
            row.detailsData = try JSONEncoder().encode(details)
        }
        experiments[index].details = details
    }

    private func editDay(id: UUID, on day: PlanDay, edit: (inout ExperimentDay) -> Void) throws {
        guard let index = experiments.firstIndex(where: { $0.id == id }),
              let dayIndex = experiments[index].days.firstIndex(where: { $0.day == day }) else { throw Failure.unavailable }
        var entry = experiments[index].days[dayIndex]
        edit(&entry)
        try persist {
            let identifier = ExperimentDayRecord.key(id, day)
            let query = FetchDescriptor<ExperimentDayRecord>(predicate: #Predicate { $0.key == identifier })
            guard let row = try context.fetch(query).first else { throw Failure.unavailable }
            row.dayData = try JSONEncoder().encode(entry)
        }
        experiments[index].days[dayIndex] = entry
    }

    private func persist(_ work: () throws -> Void) throws {
        guard !loadFailed else { throw Failure.unreadable }
        do {
            try work()
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}
