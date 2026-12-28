import Foundation

/// A participant keeps their original assignment even when the day goes differently.
public enum ExperimentArm: String, Codable, Sendable, CaseIterable {
    case a, b
}

public enum ExperimentActual: String, Codable, Sendable, CaseIterable {
    case a, b, other
}

public enum ExperimentContext: String, Codable, Sendable, CaseIterable {
    case exam, littleSleep, timePressure, other
}

public enum ExperimentOmission: String, Codable, Sendable {
    case skipped, cancelled
}

public enum ExperimentEntry: Sendable {
    case rating(Int)
    case actual(ExperimentActual)
    case context(ExperimentContext)
    case omit(ExperimentOmission)
    case restore
}

/// The first date of a pair is its stable key within the experiment. No matching after observing the outcomes.
public struct ExperimentDay: Identifiable, Codable, Equatable, Sendable {
    public var id: PlanDay { day }
    public let day: PlanDay
    public let pair: PlanDay
    public let arm: ExperimentArm
    public private(set) var released = false
    public private(set) var rating: Int?
    public private(set) var actual: ExperimentActual?
    public private(set) var context: ExperimentContext?
    public private(set) var omission: ExperimentOmission?
    public private(set) var firstEntry: Date?
    public private(set) var lastEdit: Date?
    /// A snapshot on entry only. No event identifiers, titles or calendar data are stored.
    public private(set) var hadConflict: Bool?

    public static func schedule(start: PlanDay, weekdays: Set<Int>, weeks: Int, calendar: Calendar,
                                aFirst: () -> Bool = { Bool.random() }) -> [Self]? {
        guard [4, 6].contains(weeks), (1...2).contains(weekdays.count),
              weekdays.allSatisfy({ (1...7).contains($0) }) else { return nil }
        var days: [Self] = []
        for offset in 0..<7 {
            let first = start.adding(days: offset, calendar: calendar)
            guard weekdays.contains(first.weekday(in: calendar)) else { continue }
            for week in stride(from: 0, to: weeks, by: 2) {
                let date = first.adding(days: week * 7, calendar: calendar)
                let other = date.adding(days: 7, calendar: calendar)
                let ab = aFirst()
                days.append(Self(day: date, pair: date, arm: ab ? .a : .b))
                days.append(Self(day: other, pair: date, arm: ab ? .b : .a))
            }
        }
        return days.sorted { $0.day < $1.day }
    }

    /// The caller checks that the original occasion is still editable. Tapping the same value again clears it.
    public mutating func record(_ entry: ExperimentEntry, at date: Date, conflict: Bool? = nil) {
        switch entry {
        case .rating(let score):
            guard omission == nil, (1...5).contains(score) else { return }
            rating = rating == score ? nil : score
        case .actual(let value):
            guard omission == nil else { return }
            actual = actual == value ? nil : value
        case .context(let value):
            guard omission == nil else { return }
            context = context == value ? nil : value
        case .omit(let reason):
            omission = reason
            rating = nil
            actual = nil
            context = nil
        case .restore:
            guard omission != nil else { return }
            omission = nil
        }
        if let conflict { hadConflict = conflict }
        if firstEntry == nil { firstEntry = date }
        lastEdit = date
    }

    public mutating func toggleRelease() {
        guard arm == .a, omission == nil else { return }
        released.toggle()
    }

    /// An elapsed-time interval, never an event. A nonexistent local wall time cannot silently move the experiment.
    public func buffer(startMinutes: Int, calendar: Calendar) -> Range<Int>? {
        guard arm == .a, !released, omission == nil, (0...1410).contains(startMinutes) else { return nil }
        let start = day.elapsedMinutes(forWallMinutes: startMinutes, calendar: calendar)
        let end = day.elapsedMinutes(forWallMinutes: startMinutes + 30, calendar: calendar)
        guard end - start == 30, day.wallMinutes(forElapsedMinutes: start, calendar: calendar) == startMinutes,
              day.wallMinutes(forElapsedMinutes: end, calendar: calendar) == startMinutes + 30 else { return nil }
        return start..<end
    }
}

public struct ExperimentPair: Identifiable, Equatable, Sendable {
    public var id: PlanDay { a.pair }
    public let a: ExperimentDay
    public let b: ExperimentDay
    public var marked: Bool { a.context != nil || b.context != nil }
    public var complete: Bool { a.rating != nil && b.rating != nil && a.omission == nil && b.omission == nil }
}

/// The unfiltered records remain available for coverage and the per-pair breakdown.
public struct ExperimentComparison: Sendable {
    public let pairs: [ExperimentPair]
    // Keep the original pairs in each row so the counts and displayed ratings always use the same filter.
    public private(set) var higherAPairs: [ExperimentPair] = []
    public private(set) var higherBPairs: [ExperimentPair] = []
    public private(set) var equalPairs: [ExperimentPair] = []
    public private(set) var excluded = 0
    public var higherA: Int { higherAPairs.count }
    public var higherB: Int { higherBPairs.count }
    public var equal: Int { equalPairs.count }
    public var compared: Int { higherA + equal + higherB }

    public init(days: [ExperimentDay], omittingMarked: Bool = false) {
        pairs = Dictionary(grouping: days, by: \.pair).values.compactMap { group -> ExperimentPair? in
            guard group.count == 2, let a = group.first(where: { $0.arm == .a }),
                  let b = group.first(where: { $0.arm == .b }) else { return nil }
            return ExperimentPair(a: a, b: b)
        }.sorted { $0.id < $1.id }

        for pair in pairs where pair.complete {
            guard let a = pair.a.rating, let b = pair.b.rating else { continue }
            if omittingMarked && pair.marked {
                excluded += 1
            } else if a > b {
                higherAPairs.append(pair)
            } else if a < b {
                higherBPairs.append(pair)
            } else {
                equalPairs.append(pair)
            }
        }
    }

    /// Counts only rated days with a known answer. A missing or unclear answer is never a negative answer.
    public func observedA(whenPlanned arm: ExperimentArm) -> (count: Int, known: Int) {
        let rated = pairs.map { arm == .a ? $0.a : $0.b }.filter { $0.rating != nil && $0.omission == nil }
        let count = rated.filter { $0.actual == .a }.count
        return (count, count + rated.filter { $0.actual == .b }.count)
    }
}
