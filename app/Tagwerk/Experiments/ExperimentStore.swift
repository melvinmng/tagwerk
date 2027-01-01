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

    // Set iteration order differs across processes. Identical plans must produce
    // identical cloud fingerprints, including when re-encoded after an import.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(question, forKey: .question)
        try container.encode(prediction, forKey: .prediction)
        try container.encode(a, forKey: .a)
        try container.encode(b, forKey: .b)
        try container.encode(eligibility, forKey: .eligibility)
        try container.encode(metric, forKey: .metric)
        try container.encode(low, forKey: .low)
        try container.encode(high, forKey: .high)
        try container.encode(start, forKey: .start)
        try container.encode(weeks, forKey: .weeks)
        try container.encode(weekdays.sorted(), forKey: .weekdays)
        try container.encode(lectureEnd, forKey: .lectureEnd)
    }

    var isValid: Bool {
        let fields = [question, a, b, eligibility, metric, low, high]
        return fields.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && !a.matches(b) && !low.matches(high)
            && (kind != .buffer || (0...1410).contains(lectureEnd))
            && ExperimentSchedule.valid(weeks: weeks, weekdays: weekdays)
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
        // Absent for existing experiments, whose individual rows are authoritative.
        var drawSeed: UInt64?
        var stoppedAt: Date?
        var stoppedOn: PlanDay?
        var conclusion: ExperimentConclusion?
    }

    let id: UUID
    var details: Details
    // Seeded plans persist only touched pairs. Other plans keep all of their original rows.
    var days: [ExperimentDay]
    var schedule: ExperimentSchedule?
    var dayCount: Int { schedule?.count ?? days.count }
    var firstDay: PlanDay { schedule?.first?.day ?? days.first?.day ?? plan.start }
    var plan: ExperimentPlan { details.plan }
    var end: PlanDay { schedule?.last?.day ?? days.last?.day ?? plan.start }
    var rated: Int { days.filter { $0.rating != nil }.count }

    func isOpen(on routineDay: PlanDay) -> Bool {
        details.stoppedOn == nil && routineDay <= end
    }

    func isActive(on routineDay: PlanDay) -> Bool {
        isOpen(on: routineDay) && firstDay <= routineDay
    }

    func entry(on day: PlanDay) -> ExperimentDay? {
        if let saved = days.first(where: { $0.day == day }) { return saved }
        guard let schedule, let index = schedule.index(of: day) else { return nil }
        return schedule[index]
    }

    func pairs(in range: Range<Int>, results: ExperimentComparison) -> [ExperimentPair] {
        guard let schedule else { return Array(results.pairs[range]) }
        let entries = range.flatMap { index in
            schedule.pair(at: index).map { planned in entry(on: planned.day) ?? planned }
        }
        return ExperimentComparison(days: entries).pairs
    }

    func counts(today: PlanDay) -> (missing: Int, open: Int, stopped: Int) {
        func before(_ day: PlanDay) -> Int {
            schedule?.count(before: day) ?? days.filter { $0.day < day }.count
        }
        let eligible = details.stoppedOn.map { stop in
            before(stop) + (entry(on: stop)?.firstEntry == nil ? 0 : 1)
        } ?? dayCount
        let elapsed = min(eligible, before(today))
        let answered = days.filter { ($0.rating != nil || $0.omission != nil) && !afterStop($0.day) }
        let past = answered.filter { $0.day < today }.count
        return (elapsed - past, eligible - elapsed - (answered.count - past), dayCount - eligible)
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

    @ObservationIgnored private var context: ModelContext
    @ObservationIgnored var didSave: (@MainActor () -> Void)?
    private let now: () -> Date
    private let isEnabled: () -> Bool
    let calendar: Calendar
    private(set) var experiments: [PersonalExperiment] = []
    private(set) var loadFailed = false
    var today: PlanDay { RoutineSchedule.routineDay(at: now(), calendar: calendar) }
    var calendarDay: PlanDay { PlanDay(date: now(), calendar: calendar) }
    var active: PersonalExperiment? { planned(on: today) }

    /// The review keeps future draws accessible without treating them as today's assignment.
    var openExperiments: [PersonalExperiment] {
        let day = today
        return experiments.filter { $0.isOpen(on: day) }.sorted { $0.firstDay < $1.firstDay }
    }

    var history: [PersonalExperiment] {
        let day = today
        return experiments.filter { !$0.isOpen(on: day) }
    }

    /// All planning effects use the module's current setting. Disabling it preserves the draw.
    func planned(on day: PlanDay) -> PersonalExperiment? {
        guard isEnabled(), !loadFailed else { return nil }
        return experiments.first { $0.isActive(on: day) }
    }

    var focusSuggestion: ExperimentArm? {
        let day = today
        guard let experiment = planned(on: day),
              experiment.plan.kind == .focusLength, let entry = experiment.entry(on: day),
              entry.omission == nil else { return nil }
        return entry.arm
    }

    init(container: ModelContainer, now: @escaping () -> Date, calendar: Calendar,
         isEnabled: @escaping () -> Bool = { true }) {
        context = ModelContext(container)
        self.now = now
        self.isEnabled = isEnabled
        self.calendar = calendar
        load()
    }

    func reload() {
        // A restore or cloud import may have replaced rows in the main context.
        // Discard all previously registered objects before reading or editing again.
        context = ModelContext(context.container)
        load()
    }

    private func load() {
        context.autosaveEnabled = false
        do {
            let records = try ExperimentRecords(in: context)
            experiments = try ExperimentBackup.validated(records.values, calendar: calendar).sorted {
                $0.details.createdAt > $1.details.createdAt
            }
            loadFailed = false
        } catch {
            experiments = []
            loadFailed = true
        }
    }

    func experiment(_ id: UUID) -> PersonalExperiment? { experiments.first { $0.id == id } }

    func recordable(on day: PlanDay) -> (experiment: PersonalExperiment, entry: ExperimentDay)? {
        guard isEnabled(), !loadFailed else { return nil }
        let current = today
        for experiment in experiments where experiment.canRecord(on: day, today: current) {
            if let entry = experiment.entry(on: day) {
                return (experiment, entry)
            }
        }
        return nil
    }

    func buffer(on day: PlanDay) -> Range<Int>? {
        guard day >= calendarDay, let experiment = planned(on: day), experiment.plan.kind == .buffer else { return nil }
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
        guard openExperiments.isEmpty else { throw Failure.alreadyRunning }
        guard plan.isValid, plan.start >= earliestStart(for: plan),
              let draw = ExperimentDay.schedule(start: plan.start, weekdays: plan.weekdays, weeks: plan.weeks,
                                                calendar: calendar, aFirst: aFirst) else { throw Failure.invalidPlan }
        let details = PersonalExperiment.Details(plan: plan, createdAt: now(), drawSeed: draw.seed)
        let days = draw.seed == nil ? Array(draw) : []
        let id = UUID()
        try persist {
            context.insert(try ExperimentRecord(id: id, details: details))
            for day in days { context.insert(try ExperimentDayRecord(id: id, entry: day)) }
        }
        let experiment = PersonalExperiment(id: id, details: details, days: days, schedule: draw.seed == nil ? nil : draw)
        experiments.insert(experiment, at: 0)
        return id
    }

    func record(_ entry: ExperimentEntry, id: UUID, on day: PlanDay, conflict: Bool? = nil) throws {
        guard let experiment = experiment(id), experiment.canRecord(on: day, today: today) else { throw Failure.unavailable }
        let timestamp = now()
        try editDay(id: id, on: day) { $0.record(entry, at: timestamp, conflict: conflict) }
    }

    func canToggleRelease(id: UUID, on day: PlanDay) -> Bool {
        guard let experiment = planned(on: day), experiment.id == id, experiment.plan.kind == .buffer,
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
        let timestamp = now()
        let day = RoutineSchedule.routineDay(at: timestamp, calendar: calendar)
        guard experiment(id)?.isOpen(on: day) == true else { throw Failure.unavailable }
        try editDetails(id) {
            $0.stoppedAt = timestamp
            $0.stoppedOn = day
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
        guard let index = experiments.firstIndex(where: { $0.id == id }) else { throw Failure.unavailable }
        if let dayIndex = experiments[index].days.firstIndex(where: { $0.day == day }) {
            var entry = experiments[index].days[dayIndex]
            edit(&entry)
            try persist {
                let identifier = ExperimentDayRecord.key(id, day)
                let query = FetchDescriptor<ExperimentDayRecord>(predicate: #Predicate { $0.key == identifier })
                guard let row = try context.fetch(query).first else { throw Failure.unavailable }
                row.dayData = try JSONEncoder().encode(entry)
            }
            experiments[index].days[dayIndex] = entry
        } else {
            guard var pair = experiments[index].schedule?.pair(containing: day),
                  let position = pair.firstIndex(where: { $0.day == day }) else { throw Failure.unavailable }
            edit(&pair[position])
            try persist {
                for entry in pair { context.insert(try ExperimentDayRecord(id: id, entry: entry)) }
            }
            experiments[index].days.append(contentsOf: pair)
            experiments[index].days.sort { $0.day < $1.day }
        }
    }

    private func persist(_ work: () throws -> Void) throws {
        guard !loadFailed else { throw Failure.unreadable }
        do {
            try work()
            try context.save()
            didSave?()
        } catch {
            context.rollback()
            throw error
        }
    }
}
