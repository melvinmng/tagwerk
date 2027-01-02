import Foundation

/// A reusable, ordered plan. The target and the preview selection belong to a single use.
public struct PlaybookTemplate: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var steps: [PlaybookStep]
    /// Explicit non-working dates, independent of regional assumptions and calendar permissions.
    public var holidays: Set<PlanDay>

    public init(id: UUID = UUID(), title: String = "", steps: [PlaybookStep] = [], holidays: Set<PlanDay> = []) {
        self.id = id
        self.title = title
        self.steps = steps
        self.holidays = holidays
    }

    public var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !steps.isEmpty
            && steps.allSatisfy(\.isValid) && Set(steps.map(\.id)).count == steps.count
    }

    /// Apply the signed calendar-day offset first. Only the resulting date can roll back.
    public func preview(target: PlanDay, calendar: Calendar) throws -> [PlaybookPreviewStep] {
        guard isValid else { throw Failure.invalidTemplate }
        let start = target.startDate(in: calendar)
        guard PlanDay(date: start, calendar: calendar) == target else { throw Failure.invalidDate }
        return try steps.map { step in
            guard var date = calendar.date(byAdding: .day, value: step.offsetDays, to: start) else {
                throw Failure.invalidDate
            }
            let original = PlanDay(date: date, calendar: calendar)
            if step.movesToPreviousWorkday {
                while calendar.isDateInWeekend(date) || holidays.contains(PlanDay(date: date, calendar: calendar)) {
                    guard let prior = calendar.date(byAdding: .day, value: -1, to: date), prior < date else {
                        throw Failure.invalidDate
                    }
                    date = prior
                }
            }
            let due = PlanDay(date: date, calendar: calendar)
            guard due.startDate(in: calendar) == calendar.startOfDay(for: date) else { throw Failure.invalidDate }
            return PlaybookPreviewStep(step: step, original: original, due: due)
        }
    }

    public enum Failure: Error, Equatable { case invalidTemplate, invalidDate }
}

public struct PlaybookStep: Identifiable, Codable, Equatable, Sendable {
    public static let offsets = -36_500...36_500
    public static let effortMinutes = 1...525_600

    public let id: UUID
    public var title: String
    public var offsetDays: Int
    public var movesToPreviousWorkday: Bool
    public var estimateMinutes: Int
    public var load: CognitiveLoad
    public var priority: Priority
    public var source: TaskSource
    public var checklist: [String]
    public var note: String?

    public init(id: UUID = UUID(), title: String = "", offsetDays: Int = 0, movesToPreviousWorkday: Bool = false,
                estimateMinutes: Int = 30, load: CognitiveLoad = .medium, priority: Priority = .p3,
                source: TaskSource = .local, checklist: [String] = [], note: String? = nil) {
        self.id = id
        self.title = title
        self.offsetDays = offsetDays
        self.movesToPreviousWorkday = movesToPreviousWorkday
        self.estimateMinutes = estimateMinutes
        self.load = load
        self.priority = priority
        self.source = source
        self.checklist = checklist
        self.note = note
    }

    public var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && Self.offsets.contains(offsetDays) && Self.effortMinutes.contains(estimateMinutes)
    }
}

public struct PlaybookPreviewStep: Identifiable, Equatable, Sendable {
    public var id: UUID { step.id }
    public let step: PlaybookStep
    public let original: PlanDay
    public let due: PlanDay
}

/// Keep individually marked deadlines from hidden calendars, without exposing unrelated events from those calendars.
public struct PlaybookEventOptions: Sendable {
    public let events: [CalendarEvent]
    public let deadlines: Set<String>

    public init(events: [CalendarEvent], visible: Set<String>?, deadlines: Set<String>, interval: DateInterval) {
        self.deadlines = deadlines
        self.events = events.filter {
            !$0.isCancelled && $0.start >= interval.start && $0.start < interval.end
                && (visible?.contains($0.calendarID) != false || deadlines.contains($0.id))
        }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }
}
