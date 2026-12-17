import Foundation

// Settings and fixed numbers of the rule-based day planner (design §5.2, §11). Every number of the cost function and every
// threshold lives here and nowhere else.

/// How strongly the planner avoids strings of demanding tasks. The weight is the price of one overrun quarter hour, counted in
/// rank inversions (design §5.6): with "light" avoiding a quarter hour may cost at most two inversions.
public enum Variety: String, Sendable, Codable, CaseIterable, Hashable {
    case off, light, strong

    public var weight: Int {
        switch self {
        case .off: 0
        case .light: 2
        case .strong: 6
        }
    }
}

/// The optional movement block (design §11).
public struct MovementRule: Sendable, Hashable, Codable {
    public var isEnabled: Bool
    public var durationMinutes: Int
    /// Earliest start, in wall-clock minutes since midnight.
    public var windowStartMinutes: Int
    /// Latest end, in wall-clock minutes since midnight.
    public var windowEndMinutes: Int
    /// 1 = Sunday … 7 = Saturday, as `PlanDay.weekday(in:)`.
    public var weekdays: Set<Int>

    public init(isEnabled: Bool = false, durationMinutes: Int = 30, windowStartMinutes: Int = 15 * 60,
                windowEndMinutes: Int = 17 * 60, weekdays: Set<Int> = [2, 3, 4, 5, 6]) {
        self.isEnabled = isEnabled
        self.durationMinutes = durationMinutes
        self.windowStartMinutes = windowStartMinutes
        self.windowEndMinutes = windowEndMinutes
        self.weekdays = weekdays
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let standard = MovementRule()
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? standard.isEnabled
        durationMinutes = try container.decodeIfPresent(Int.self, forKey: .durationMinutes) ?? standard.durationMinutes
        windowStartMinutes = try container.decodeIfPresent(Int.self, forKey: .windowStartMinutes) ?? standard.windowStartMinutes
        windowEndMinutes = try container.decodeIfPresent(Int.self, forKey: .windowEndMinutes) ?? standard.windowEndMinutes
        weekdays = try container.decodeIfPresent(Set<Int>.self, forKey: .weekdays) ?? standard.weekdays
    }
}

/// The settings of the day planner. Missing fields in stored data take their defaults, unknown fields are ignored.
public struct DayPlannerRules: Sendable, Hashable, Codable {
    public var variety: Variety
    /// Minutes of demanding work in a row that are fine without relief (F).
    public var focusMinutes: Int
    /// Length of the pause the planner leaves after a stretch of demanding work (E); 0 = off.
    public var recoveryMinutes: Int
    public var movement: MovementRule

    public static let standard = DayPlannerRules()

    public init(variety: Variety = .light, focusMinutes: Int = 90, recoveryMinutes: Int = 0,
                movement: MovementRule = MovementRule()) {
        self.variety = variety
        self.focusMinutes = focusMinutes
        self.recoveryMinutes = recoveryMinutes
        self.movement = movement
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let standard = DayPlannerRules.standard
        variety = try container.decodeIfPresent(Variety.self, forKey: .variety) ?? standard.variety
        focusMinutes = try container.decodeIfPresent(Int.self, forKey: .focusMinutes) ?? standard.focusMinutes
        recoveryMinutes = try container.decodeIfPresent(Int.self, forKey: .recoveryMinutes) ?? standard.recoveryMinutes
        movement = try container.decodeIfPresent(MovementRule.self, forKey: .movement) ?? standard.movement
    }
}

/// Fixed numbers of the planner (design §5.2).
public enum DayPlannerConstants {
    /// Block starts lie on this grid; a gap that starts between two grid points is rounded up.
    public static let gridMinutes = 5
    /// The shortest block, as in the existing checks.
    public static let minimumBlockMinutes = 15
    /// Up to this many candidates every order is tried; from one more on the improvement search runs.
    public static let exhaustiveLimit = 7
    /// Free time of at least this length between two blocks counts as relief when no recovery length is set.
    public static let defaultSeparationMinutes = 15
}

extension MovementRule {
    /// A calendar identity outside the task key namespace, also used in persisted previews and undo.
    public static func key(for day: PlanDay) -> String {
        String(format: "tagwerk://recovery/%04d-%02d-%02d", day.year, day.month, day.day)
    }

    public static func isMovementURL(_ url: URL?) -> Bool {
        url?.scheme == "tagwerk" && url?.host() == "recovery" && (url?.pathComponents.count ?? 0) > 1
    }

    func applies(to day: PlanInputDay, input: PlanInput) -> Bool {
        isEnabled && input.scope == .day && day.day >= input.today && day.hours != nil && !day.hasMovement
            && weekdays.contains(day.day.weekday(in: day.calendar)) && (15...90).contains(durationMinutes)
            && (0..<1440).contains(windowStartMinutes) && (1...1440).contains(windowEndMinutes)
    }

    func firstStart(on day: PlanInputDay, gaps: [DayGap]) -> Int? {
        let earliest = day.elapsedMinutes(forWall: windowStartMinutes)
        let latest = day.elapsedMinutes(forWall: windowEndMinutes)
        for gap in gaps {
            let start = DayPlanSolver.roundedUp(max(earliest, gap.start))
            if start + durationMinutes <= min(latest, gap.end),
               day.elapsedMinutes(forWall: day.wallMinutes(forElapsed: start)) == start {
                return start
            }
        }
        return nil
    }

    /// Recheck the exact preview time. Existing events and blocks have buffers, siblings of this
    /// proposal only exclude their own intervals, just as in the task decoder.
    public func permits(startMinutes: Int, minutes: Int, input: PlanInput, siblings: [Range<Int>]) -> Bool {
        guard let day = input.days.first, applies(to: day, input: input), minutes == durationMinutes,
              (0..<1440).contains(startMinutes) else { return false }
        let start = day.elapsedMinutes(forWall: startMinutes)
        let range = start..<(start + minutes)
        guard day.wallMinutes(forElapsed: start) == startMinutes,
              !siblings.contains(where: { $0.overlaps(range) }) else { return false }
        let from = day.day == input.today ? input.nowMinutes : nil
        let gaps = freeGaps(day, fromMinutes: from).map { DayGap(start: max(start, $0.lowerBound), end: $0.upperBound) }
        return firstStart(on: day, gaps: gaps) == start
    }
}
