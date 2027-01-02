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

/// A fixed draw with random access to individual days. Calendar arithmetic is independent of
/// time-zone changes because the experiment stores civil dates, not instants.
public struct ExperimentSchedule: RandomAccessCollection, Equatable, Sendable {
    private let start: PlanDay
    private let calendar: Calendar
    private let offsets: [Int]
    private let draws: [Bool]
    public let seed: UInt64?
    public let startIndex = 0
    public let endIndex: Int

    // Foundation calendar day offsets must fit a signed 32-bit component.
    public static func valid(weeks: Int, weekdays: Set<Int>) -> Bool {
        weeks >= 2 && weeks.isMultiple(of: 2) && weeks <= Int(Int32.max) / 7
            && !weekdays.isEmpty && weekdays.isSubset(of: 1...7)
    }

    fileprivate init?(start: PlanDay, weekdays: Set<Int>, weeks: Int, calendar: Calendar,
                      seed: UInt64?, aFirst: () -> Bool) {
        guard Self.valid(weeks: weeks, weekdays: weekdays) else { return nil }
        var civil = calendar
        civil.timeZone = .gmt
        // Reject unrepresentable offsets before passing them to Foundation. Calendar can
        // silently clamp dates, so also check the round trip of the final selected day.
        guard let years = civil.maximumRange(of: .year), years.contains(start.year),
              (1...12).contains(start.month), (1...31).contains(start.day),
              PlanDay(date: start.startDate(in: civil), calendar: civil) == start else { return nil }
        let weekday = start.weekday(in: civil)
        let offsets = (0..<7).filter { weekdays.contains((weekday - 1 + $0) % 7 + 1) }
        guard let last = offsets.last else { return nil }
        let distance = (weeks - 1) * 7 + last
        let end = start.adding(days: distance, calendar: civil)
        guard start.days(to: end, calendar: civil) == distance else { return nil }
        self.start = start
        self.calendar = civil
        self.offsets = offsets
        endIndex = weeks * offsets.count
        // Small experiments retain the original one-draw-per-pair order and full rows.
        // For longer ones the persisted seed fixes every assignment before any rating.
        if let seed {
            self.seed = seed
            draws = []
        } else if endIndex / 2 <= UInt64.bitWidth {
            self.seed = nil
            draws = (0..<(endIndex / 2)).map { _ in aFirst() }
        } else {
            var bits: UInt64 = 0
            for _ in 0..<UInt64.bitWidth {
                bits = (bits << 1) | (aFirst() ? 1 : 0)
            }
            self.seed = bits
            draws = []
        }
    }

    public func count(before day: PlanDay) -> Int {
        guard day > start else { return 0 }
        let distance = start.days(to: day, calendar: calendar)
        let fullWeeks = distance / 7
        return Swift.min(endIndex, fullWeeks * offsets.count + offsets.prefix { $0 < distance % 7 }.count)
    }

    public func index(of day: PlanDay) -> Int? {
        let index = count(before: day)
        return indices.contains(index) && self[index].day == day ? index : nil
    }

    public subscript(index: Int) -> ExperimentDay {
        precondition(indices.contains(index))
        let week = index / offsets.count
        let slot = index % offsets.count
        let date = start.adding(days: week * 7 + offsets[slot], calendar: calendar)
        let first = week.isMultiple(of: 2)
        let pair = first ? date : date.adding(days: -7, calendar: calendar)
        let draw = slot * (endIndex / offsets.count / 2) + week / 2
        let ab = seed.map { Self.aFirst(seed: $0, draw: draw) } ?? draws[draw]
        return ExperimentDay(day: date, pair: pair, arm: ab == first ? .a : .b)
    }

    public func pair(containing day: PlanDay) -> [ExperimentDay]? {
        guard let index = index(of: day) else { return nil }
        return pair(at: index / (2 * offsets.count) * offsets.count + index % offsets.count)
    }

    public func pair(at index: Int) -> [ExperimentDay] {
        precondition((0..<(endIndex / 2)).contains(index))
        let first = index / offsets.count * 2 * offsets.count + index % offsets.count
        return [self[first], self[first + offsets.count]]
    }

    /// Indexed SplitMix64. This mapping is part of the persisted draw and must stay stable.
    private static func aFirst(seed: UInt64, draw: Int) -> Bool {
        var value = seed &+ (UInt64(draw) &+ 1) &* 0x9E3779B97F4A7C15
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return (value ^ (value >> 31)).isMultiple(of: 2)
    }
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
                                seed: UInt64? = nil, aFirst: () -> Bool = { Bool.random() }) -> ExperimentSchedule? {
        ExperimentSchedule(start: start, weekdays: weekdays, weeks: weeks, calendar: calendar,
                           seed: seed, aFirst: aFirst)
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
