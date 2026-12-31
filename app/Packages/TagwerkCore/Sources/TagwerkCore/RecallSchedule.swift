import Foundation

/// Three SM-2 grades shared by all recall activities.
public enum RecallRating: String, Codable, Sendable, CaseIterable {
    case easy    // Sits firmly in memory, quality 5.
    case hard    // Recalled with difficulty, quality 3.
    case again   // Forgotten, quality 1.
}

/// A local, day-based SM-2 variant. A missing schedule represents an unseen item.
///
/// Pass the local Gregorian day using PlanDay(date:calendar:). Travel changes today's
/// date but preserves the due date's civil fields. Each call records one deliberate
/// review, including early or same-day practice. The caller orders and deduplicates events.
/// No retries are scheduled within the day. A lapse restarts the successful repetition count.
public struct RecallSchedule: Codable, Equatable, Sendable {
    public let version: Int
    public let lastReviewDay: PlanDay
    public let repetitions: Int
    public let intervalDays: Int
    public let easeHundredths: Int
    public let dueDay: PlanDay

    public enum ScheduleError: Error {
        case invalidDay
    }

    private static let maximumInterval = 36_500
    private static let easeRange = 130...300

    public func isDue(on today: PlanDay) -> Bool {
        today >= dueDay
    }

    /// The first two successes schedule 1 and 6 days. Later intervals use the
    /// previous ease, rounded up to whole days and capped at 36,500 days.
    /// SM-2 ease deltas for grades 5, 3 and 1 are +10, -14 and -54 hundredths.
    /// Ease starts at 2.50 and is bounded to 1.30...3.00, including after lapses.
    /// Throws if the review or resulting due date falls outside years 1...9999.
    public static func review(_ rating: RecallRating, on day: PlanDay, previous: Self? = nil) throws -> Self {
        let count = previous?.repetitions ?? 0
        let ease = previous?.easeHundredths ?? 250
        let delta: Int
        switch rating {
        case .easy: delta = 10
        case .hard: delta = -14
        case .again: delta = -54
        }

        let interval: Int
        if rating == .again || count == 0 {
            interval = 1
        } else if count == 1 {
            interval = 6
        } else {
            interval = min(maximumInterval, ((previous?.intervalDays ?? 0) * ease + 99) / 100)
        }
        let nextCount = rating == .again ? 0 : min(count, Int.max - 1) + 1
        return try Self(day: day, repetitions: nextCount, interval: interval,
                        ease: min(easeRange.upperBound, max(easeRange.lowerBound, ease + delta)))
    }

    private init(day: PlanDay, repetitions: Int, interval: Int, ease: Int) throws {
        // UTC is a fixed arithmetic frame for civil dates, never the user's time zone.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard (1...9999).contains(day.year), (1...12).contains(day.month), (1...31).contains(day.day),
              PlanDay(date: day.startDate(in: calendar), calendar: calendar) == day else {
            throw ScheduleError.invalidDay
        }
        let due = day.adding(days: interval, calendar: calendar)
        guard due > day, due.year <= 9999 else { throw ScheduleError.invalidDay }
        version = 1
        lastReviewDay = day
        self.repetitions = repetitions
        intervalDays = interval
        easeHundredths = ease
        dueDay = due
    }

    // Derive dueDay on restore so two stored dates cannot disagree with the interval.
    private enum CodingKeys: String, CodingKey {
        case version, lastReviewDay, repetitions, intervalDays, easeHundredths
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard try values.decode(Int.self, forKey: .version) == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: values,
                                                   debugDescription: "Unsupported recall schedule version.")
        }
        let count = try values.decode(Int.self, forKey: .repetitions)
        let interval = try values.decode(Int.self, forKey: .intervalDays)
        let ease = try values.decode(Int.self, forKey: .easeHundredths)
        let validInterval: Bool
        switch count {
        case 0, 1: validInterval = interval == 1
        case 2: validInterval = interval == 6
        case 3...:
            // Even the lowest ease advances six days to at least eight.
            validInterval = (8...Self.maximumInterval).contains(interval)
        default: validInterval = false
        }
        guard validInterval, Self.easeRange.contains(ease) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Invalid recall schedule values."))
        }
        let day = try values.decode(PlanDay.self, forKey: .lastReviewDay)
        do {
            try self.init(day: day, repetitions: count, interval: interval, ease: ease)
        } catch {
            throw DecodingError.dataCorruptedError(forKey: .lastReviewDay, in: values,
                                                   debugDescription: "Invalid review or due day.")
        }
    }
}
