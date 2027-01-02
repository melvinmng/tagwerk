import Foundation

/// Classic grades retain their original raw values.
public enum RecallRating: String, Codable, Sendable, CaseIterable {
    case easy    // Sits firmly in memory, quality 5.
    case good    // Correct with ordinary effort, quality 4.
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
    public let fsrsState: FSRS6.State?

    public enum ScheduleError: Error {
        case invalidDay
        case arithmeticOverflow
    }

    private static let minimumEase = 130
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()
    private static let lastDay = PlanDay(year: 9999, month: 12, day: 31)
    private static let calendarSpan = PlanDay(year: 1, month: 1, day: 1).days(to: lastDay, calendar: calendar)

    public func isDue(on today: PlanDay) -> Bool {
        today >= dueDay
    }

    /// The first two successes schedule 1 and 6 days. Later intervals use the
    /// previous ease, rounded up to whole days.
    /// SM-2 ease deltas for grades 5, 3 and 1 are +10, -14 and -54 hundredths.
    /// Ease starts at 2.50 and has a floor of 1.30, including after lapses.
    /// Throws if the review or resulting due date falls outside years 1...9999.
    public static func review(_ rating: RecallRating, on day: PlanDay, previous: Self? = nil) throws -> Self {
        let count = previous?.repetitions ?? 0
        let ease = previous?.easeHundredths ?? 250
        let delta: Int
        switch rating {
        case .easy: delta = 10
        case .good: delta = 0
        case .hard: delta = -14
        case .again: delta = -54
        }

        let (updatedEase, easeOverflow) = ease.addingReportingOverflow(delta)
        let (successes, countOverflow) = count.addingReportingOverflow(1)
        guard !easeOverflow, !countOverflow else { throw ScheduleError.arithmeticOverflow }

        let interval: Int
        if let previous, rating != .again, count >= 2 {
            interval = try scaledInterval(previous.intervalDays, ease: ease)
        } else {
            interval = rating != .again && count == 1 ? 6 : 1
        }
        return try Self(day: day, repetitions: rating == .again ? 0 : successes,
                        interval: interval, ease: max(minimumEase, updatedEase))
    }

    private static func scaledInterval(_ days: Int, ease: Int) throws -> Int {
        let (product, overflow) = days.multipliedReportingOverflow(by: ease)
        guard !overflow else { throw ScheduleError.arithmeticOverflow }
        return product / 100 + (product % 100 == 0 ? 0 : 1)
    }

    static func fsrs(_ rating: RecallRating, on day: PlanDay, previous: Self?, retention: Double) throws -> Self {
        guard (1...9999).contains(day.year), (1...12).contains(day.month), (1...31).contains(day.day) else {
            throw ScheduleError.invalidDay
        }
        let elapsed = previous?.lastReviewDay.days(to: day, calendar: calendar) ?? 0
        let state = try FSRS6.review(rating.grade, elapsedDays: elapsed, previous: previous?.fsrsState,
                                     retention: retention)
        return try Self(day: day, repetitions: 0, interval: state.intervalDays, ease: 250, fsrsState: state)
    }

    private init(day: PlanDay, repetitions: Int, interval: Int, ease: Int, fsrsState: FSRS6.State? = nil) throws {
        // UTC is a fixed arithmetic frame for civil dates, never the user's time zone.
        let calendar = Self.calendar
        guard (1...9999).contains(day.year), (1...12).contains(day.month), (1...31).contains(day.day),
              let date = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)),
              PlanDay(date: date, calendar: calendar) == day,
              interval > 0, interval <= day.days(to: Self.lastDay, calendar: calendar),
              let target = calendar.date(byAdding: .day, value: interval, to: date) else {
            throw ScheduleError.invalidDay
        }
        let due = PlanDay(date: target, calendar: calendar)
        guard due > day, due <= Self.lastDay else { throw ScheduleError.invalidDay }
        self.fsrsState = fsrsState
        version = fsrsState == nil ? 1 : 2
        lastReviewDay = day
        self.repetitions = repetitions
        intervalDays = interval
        easeHundredths = ease
        dueDay = due
    }

    // A streak needs at least six successes to offset a lapse (-54). For a
    // given final ease, six easy reviews give the smallest possible interval
    // among such streaks. Bound the post-lapse ease by the calendar itself.
    private static let maximumRestartEase: Int = {
        var finalEase = 250 + 54
        // The first multiplier alone must fit within the available span.
        while finalEase - 40 <= calendarSpan * 100 / 6 {
            var days = 6
            for offset in [40, 30, 20, 10] {
                guard let next = try? scaledInterval(days, ease: finalEase - offset),
                      next <= calendarSpan else { return finalEase - 54 - 2 }
                days = next
            }
            finalEase += 2 // All ease changes preserve even hundredths.
        }
        return finalEase - 54 - 2
    }()

    private struct Step: Hashable {
        let count: Int
        let interval: Int
        let ease: Int
    }

    // Minimum growth exceeds the calendar span after 50 multiplications.
    // No loop depends on a decoded repetition count.
    private static let minimumIntervals: [Int] = {
        var intervals = [1, 1, 6]
        var days = 6
        while let next = try? scaledInterval(days, ease: minimumEase), next > days, next <= calendarSpan {
            intervals.append(next)
            days = next
        }
        return intervals
    }()

    private static func isReachable(count: Int, interval: Int, ease: Int) -> Bool {
        guard minimumIntervals.indices.contains(count), (1...calendarSpan).contains(interval),
              ease >= minimumEase, ease.isMultiple(of: 2) else { return false }

        // Reverse each possible grade. With ease > 1, at most one integer
        // predecessor interval can round up to the supplied interval.
        var visited = Set<Step>()
        func matches(_ step: Step) -> Bool {
            guard step.interval >= minimumIntervals[step.count],
                  step.ease <= maximumRestartEase + 10 * step.count,
                  visited.insert(step).inserted else { return false }
            if step.count <= 1 { return step.interval == 1 }
            if step.count == 2 { return step.interval == 6 }
            let priorEases = step.ease == minimumEase
                ? Array(stride(from: minimumEase, through: minimumEase + 14, by: 2))
                : [step.ease - 10, step.ease, step.ease + 14]
            for priorEase in priorEases where priorEase >= minimumEase {
                let priorDays = step.interval * 100 / priorEase
                guard priorDays >= 6, (try? scaledInterval(priorDays, ease: priorEase)) == step.interval else {
                    continue
                }
                if matches(Step(count: step.count - 1, interval: priorDays, ease: priorEase)) { return true }
            }
            return false
        }
        return matches(Step(count: count, interval: interval, ease: ease))
    }

    // Derive dueDay on restore so two stored dates cannot disagree with the interval.
    private enum CodingKeys: String, CodingKey {
        case version, lastReviewDay, repetitions, intervalDays, easeHundredths, fsrsState
    }

    /// Use for standalone JSON to validate numbers beyond Decimal precision.
    public static func decodeJSON(_ data: Data) throws -> Self {
        let bytes = Data(try RecallExchange.utf8(data).utf8)
        let input = try RecallJSON(bytes, fractionalKeys: ["stability", "difficulty"])
        let value = try JSONDecoder().decode(Self.self, from: input.data)
        if value.version == 1 { _ = try RecallJSON(bytes) }
        return value
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let version = try values.decode(RecallInteger.self, forKey: .version).value
        if version == 2, values.contains(.fsrsState) {
            let state = try values.decode(FSRS6.State.self, forKey: .fsrsState)
            guard state.stability.isFinite, state.stability >= 0.001, (1...10).contains(state.difficulty),
                  (1...36_500).contains(state.intervalDays),
                  try values.decode(RecallInteger.self, forKey: .intervalDays).value == state.intervalDays,
                  try values.decode(RecallInteger.self, forKey: .repetitions).value == 0,
                  try values.decode(RecallInteger.self, forKey: .easeHundredths).value == 250 else {
                throw DecodingError.dataCorruptedError(forKey: .fsrsState, in: values,
                                                        debugDescription: "Invalid FSRS state.")
            }
            try self.init(day: values.decode(RecallDay.self, forKey: .lastReviewDay).value,
                          repetitions: 0, interval: state.intervalDays, ease: 250, fsrsState: state)
            return
        }
        guard version == 1, !values.contains(.fsrsState) else {
            throw DecodingError.dataCorruptedError(forKey: .version, in: values,
                                                   debugDescription: "Unsupported recall schedule version.")
        }
        let count = try values.decode(RecallInteger.self, forKey: .repetitions).value
        let interval = try values.decode(RecallInteger.self, forKey: .intervalDays).value
        let ease = try values.decode(RecallInteger.self, forKey: .easeHundredths).value
        guard Self.isReachable(count: count, interval: interval, ease: ease) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Invalid recall schedule values."))
        }
        let day = try values.decode(RecallDay.self, forKey: .lastReviewDay).value
        do {
            try self.init(day: day, repetitions: count, interval: interval, ease: ease)
        } catch {
            throw DecodingError.dataCorruptedError(forKey: .lastReviewDay, in: values,
                                                   debugDescription: "Invalid review or due day.")
        }
    }
}
