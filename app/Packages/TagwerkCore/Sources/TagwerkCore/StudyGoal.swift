import Foundation

/// Source identities survive renames and reordering. No note text or book contents are copied.
public enum StudySource: Codable, Equatable, Sendable {
    case book(id: String, chapterID: UUID? = nil)
    case note(UUID)
    case task(TaskID)
}

/// A manual date stays civil. A calendar occurrence must be resolved again before planning.
public enum StudyExam: Codable, Equatable, Sendable {
    case manual(PlanDay)
    case event(EventReference)

    // Keep the storage format local to study goals. EventReference is shared with other domains.
    private enum Stored: Codable {
        case manual(PlanDay)
        case event(eventKey: String, externalID: String?, calendarID: String, title: String, start: Date)
    }

    public init(from decoder: Decoder) throws {
        switch try Stored(from: decoder) {
        case .manual(let day):
            self = .manual(day)
        case let .event(key, externalID, calendarID, title, start):
            self = .event(EventReference(eventKey: key, externalID: externalID, calendarID: calendarID,
                                         title: title, start: start))
        }
    }

    public func encode(to encoder: Encoder) throws {
        let stored: Stored
        switch self {
        case .manual(let day):
            stored = .manual(day)
        case .event(let event):
            stored = .event(eventKey: event.eventKey, externalID: event.externalID, calendarID: event.calendarID,
                            title: event.title, start: event.start)
        }
        try stored.encode(to: encoder)
    }

    func day(calendar: Calendar, resolve: (EventReference) -> EventReferenceMatch) -> PlanDay? {
        switch self {
        case .manual(let day): return day
        case .event(let reference):
            switch resolve(reference) {
            case .exact(let event), .moved(let event):
                guard !event.isCancelled else { return nil }
                return PlanDay(date: event.start, calendar: calendar)
            case .candidate, .missing, .unknown: return nil
            }
        }
    }
}

public struct StudyUnit: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var prompt: String?
    public var sources: [StudySource]
    /// Includes the first active recall. Later attempts use reviewMinutes, even after a lapse.
    public var initialMinutes: Int
    /// Actual preparation completed before the first answer. A proposal alone earns no credit.
    public var preparedMinutes: Int
    public var reviewMinutes: Int
    public private(set) var schedule: RecallSchedule?

    public init(id: UUID = UUID(), title: String, prompt: String? = nil, sources: [StudySource] = [],
                initialMinutes: Int, reviewMinutes: Int, preparedMinutes: Int = 0, schedule: RecallSchedule? = nil) {
        self.id = id
        self.title = title
        self.prompt = prompt
        self.sources = sources
        self.initialMinutes = initialMinutes
        self.preparedMinutes = preparedMinutes
        self.reviewMinutes = reviewMinutes
        self.schedule = schedule
    }

    /// Call once per deliberate answer, in order. A forecast never changes this state.
    public mutating func recordRecall(_ rating: RecallRating, on day: PlanDay) throws {
        schedule = try RecallSchedule.review(rating, on: day, previous: schedule)
    }
}

/// Scope membership is resolved against current access rights, never persisted as a card list.
public enum StudyGoalScope: Codable, Hashable, Sendable {
    case folder(UUID)
    case note(UUID)
    case deck(UUID)
    case book(id: String, chapterID: UUID? = nil)
    case task(TaskID)
}

public struct StudyCardPace: Codable, Equatable, Sendable {
    public let initialSeconds: Int
    public let reviewSeconds: Int

    public init(initialSeconds: Int = 45, reviewSeconds: Int = 20) {
        self.initialSeconds = initialSeconds
        self.reviewSeconds = reviewSeconds
    }

    var isValid: Bool { initialSeconds > 0 && reviewSeconds > 0 }
}

public struct StudyGoal: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var exam: StudyExam
    /// Whole calendar days immediately before the exam, in addition to the exam day itself.
    public var bufferDays: Int
    public var units: [StudyUnit]
    public var scopes: [StudyGoalScope]?
    public var cardPace: StudyCardPace?

    public var hasStudyMaterial: Bool { !units.isEmpty || scopes?.isEmpty == false }
    var requiresCardArchive: Bool { scopes != nil || cardPace != nil }

    public init(id: UUID = UUID(), title: String, exam: StudyExam, bufferDays: Int = 0, units: [StudyUnit],
                scopes: [StudyGoalScope]? = nil, cardPace: StudyCardPace? = nil) {
        self.id = id
        self.title = title
        self.exam = exam
        self.bufferDays = bufferDays
        self.units = units
        self.scopes = scopes
        self.cardPace = cardPace
    }
}
