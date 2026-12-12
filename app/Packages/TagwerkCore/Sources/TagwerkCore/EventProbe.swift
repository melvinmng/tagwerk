import Foundation

// Event probe (design 2026-12-12-event-probe-design.md): what a draft event would cost. The app runs the day plan
// pipeline twice (without and with the draft) and hands both results to `probeImpact`, which only compares them.
// Capacity, free stretches, "too late" and the deadline set come from the rules that already exist: `capacity(_:)`,
// `freeGaps`, `nextFreeSlot`, `isLate` and `importantDeadlines`. Pure functions, no I/O.

// MARK: - Input types

/// One day of a probe, taken from the day plan the planning views use.
///
/// Units: `blocks`, `events` and `draft` count elapsed minutes since the start of the day, like `CapacityInput` and
/// `PlanInputDay`. The draft is never part of `events` or `blocks`; the "after" day carries it in `draft` only.
public struct ProbeDay: Sendable, Hashable {
    public var day: PlanDay
    /// `DayPlan.capacityInput`, unchanged.
    public var capacityInput: CapacityInput
    /// `DayPlan.planInput`, unchanged.
    public var planInput: PlanInputDay
    /// Time blocks of the day.
    public var blocks: [ProbeBlock]
    /// Busy, unlinked events, without the draft.
    public var events: [ProbeEvent]
    /// Tasks without a time block, in the order of the day list.
    public var untimed: [ProbeUntimedTask]
    /// Set in the "after" day only.
    public var draft: ProbePlacement?

    public init(day: PlanDay, capacityInput: CapacityInput, planInput: PlanInputDay, blocks: [ProbeBlock] = [],
                events: [ProbeEvent] = [], untimed: [ProbeUntimedTask] = [], draft: ProbePlacement? = nil) {
        self.day = day
        self.capacityInput = capacityInput
        self.planInput = planInput
        self.blocks = blocks
        self.events = events
        self.untimed = untimed
        self.draft = draft
    }
}

public struct ProbeBlock: Sendable, Hashable, Identifiable {
    /// Event ID.
    public var id: String
    public var taskKey: String
    public var title: String
    /// Elapsed minutes since the start of the day.
    public var range: Range<Int>
    /// The earlier of due date and anchor of the task.
    public var limit: DueDate?
    /// `ImportantDeadline.id` the task belongs to.
    public var deadlineID: String?

    public init(id: String, taskKey: String, title: String, range: Range<Int>, limit: DueDate? = nil,
                deadlineID: String? = nil) {
        self.id = id
        self.taskKey = taskKey
        self.title = title
        self.range = range
        self.limit = limit
        self.deadlineID = deadlineID
    }
}

public struct ProbeEvent: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    /// Elapsed minutes since the start of the day.
    public var range: Range<Int>

    public init(id: String, title: String, range: Range<Int>) {
        self.id = id
        self.title = title
        self.range = range
    }
}

public struct ProbeUntimedTask: Sendable, Hashable {
    public var taskKey: String
    public var title: String
    public var minutes: Int
    /// The task has no effort and counts with the default duration.
    public var usesDefaultDuration: Bool

    public init(taskKey: String, title: String, minutes: Int, usesDefaultDuration: Bool = false) {
        self.taskKey = taskKey
        self.title = title
        self.minutes = minutes
        self.usesDefaultDuration = usesDefaultDuration
    }
}

/// Where the draft sits on one day after the pipeline ran.
public struct ProbePlacement: Sendable, Hashable {
    /// Elapsed minutes since the start of the day; `nil` for an all-day draft.
    public var range: Range<Int>?
    /// The trips of the draft (without buffer).
    public var travel: [Range<Int>]
    public var isAllDay: Bool
    /// Set when the draft was recognised as a time block of a task.
    public var linkedTaskKey: String?
    /// The target calendar is a deadline calendar.
    public var isDeadline: Bool

    public init(range: Range<Int>?, travel: [Range<Int>] = [], isAllDay: Bool = false, linkedTaskKey: String? = nil,
                isDeadline: Bool = false) {
        self.range = range
        self.travel = travel
        self.isAllDay = isAllDay
        self.linkedTaskKey = linkedTaskKey
        self.isDeadline = isDeadline
    }
}

/// Open effort that has to be done before a limit.
public struct ProbeDemand: Sendable, Hashable {
    public var taskKey: String
    public var title: String
    public var minutes: Int
    public var limit: DueDate
    /// `nil`: the limit belongs to no deadline of the probe range. The effort still counts for later deadlines.
    public var deadlineID: String?

    public init(taskKey: String, title: String, minutes: Int, limit: DueDate, deadlineID: String? = nil) {
        self.taskKey = taskKey
        self.title = title
        self.minutes = minutes
        self.limit = limit
        self.deadlineID = deadlineID
    }
}

// MARK: - Coverage

/// Which days a probe computes and which deadlines it can check (design section 6, cases A to C).
public struct ProbeCoverage: Sendable, Hashable {
    public enum Case: Sendable, Hashable {
        /// The draft ends at most 7 days from today: all days to 13 days after it are computed.
        case near
        /// The upper limit applies: 21 days from today; deadlines after the last day are not checked.
        case capped
        /// The draft lies beyond the upper limit: only the days from the draft on are computed.
        case far
    }

    public var kind: Case
    public var range: ClosedRange<PlanDay>
    /// Case B: the last computed day; deadlines after it are not checked.
    public var deadlinesUncheckedAfter: PlanDay?
    /// Case C: the first day of the draft; deadlines before it are not checked.
    public var deadlinesUncheckedBefore: PlanDay?
    /// `false` in case C: the time between today and the draft is unknown, so "not enough time" is not evaluated.
    public var checksRemainingTime: Bool

    public init(kind: Case, range: ClosedRange<PlanDay>, deadlinesUncheckedAfter: PlanDay? = nil,
                deadlinesUncheckedBefore: PlanDay? = nil, checksRemainingTime: Bool = true) {
        self.kind = kind
        self.range = range
        self.deadlinesUncheckedAfter = deadlinesUncheckedAfter
        self.deadlinesUncheckedBefore = deadlinesUncheckedBefore
        self.checksRemainingTime = checksRemainingTime
    }
}

/// The days to compute for a draft on `firstDay...lastDay`: from today to `followingDays` after the last day of the draft,
/// at most `maximumDays` days. With a draft beyond that limit the range starts at the draft instead. Pure.
public func probeCoverage(today: PlanDay, firstDay: PlanDay, lastDay: PlanDay, calendar: Calendar,
                          followingDays: Int = 13, maximumDays: Int = 21) -> ProbeCoverage {
    let last = max(firstDay, lastDay)
    // The last day of the draft up to which the basic rule stays inside the limit (7 days after today for 13 and 21).
    let nearLimit = today.adding(days: max(0, maximumDays - 1 - followingDays), calendar: calendar)
    let cappedEnd = today.adding(days: maximumDays - 1, calendar: calendar)
    if last <= nearLimit {
        let end = max(today, last.adding(days: followingDays, calendar: calendar))
        return ProbeCoverage(kind: .near, range: today...end)
    }
    if last <= cappedEnd {
        return ProbeCoverage(kind: .capped, range: today...cappedEnd, deadlinesUncheckedAfter: cappedEnd)
    }
    let start = max(firstDay, today)
    var end = last.adding(days: followingDays, calendar: calendar)
    if start.days(to: end, calendar: calendar) + 1 > maximumDays {
        // A draft that spans many days keeps all its days; only the days after it are cut.
        end = max(last, start.adding(days: maximumDays - 1, calendar: calendar))
    }
    return ProbeCoverage(kind: .far, range: start...end, deadlinesUncheckedBefore: start, checksRemainingTime: false)
}

// MARK: - Context

public struct ProbeContext: Sendable {
    public var today: PlanDay
    /// Elapsed minutes since midnight of today.
    public var nowMinutes: Int
    public var earliestWorkDay: PlanDay
    /// `importantDeadlines(...)` for the probe range.
    public var deadlines: [ImportantDeadline]
    public var demands: [ProbeDemand]
    public var coverage: ProbeCoverage
    public var calendar: Calendar

    public init(today: PlanDay, nowMinutes: Int, earliestWorkDay: PlanDay, deadlines: [ImportantDeadline],
                demands: [ProbeDemand], coverage: ProbeCoverage, calendar: Calendar) {
        self.today = today
        self.nowMinutes = nowMinutes
        self.earliestWorkDay = earliestWorkDay
        self.deadlines = deadlines
        self.demands = demands
        self.coverage = coverage
        self.calendar = calendar
    }
}

// MARK: - Result types

public enum ProbeNote: Sendable, Hashable {
    case dayOff, outsideWorkHours, insideLunch, allDay, inThePast, becameBlock, isDeadline
}

/// Lexicographic: smaller is better (design section 6).
public struct ProbeScore: Sendable, Hashable, Comparable {
    public var newDeadlineRisks: Int
    public var displacedBlockMinutes: Int
    public var overlappedEvents: Int
    public var addedOverflowMinutes: Int
    public var lostFreeMinutes: Int

    public init(newDeadlineRisks: Int = 0, displacedBlockMinutes: Int = 0, overlappedEvents: Int = 0,
                addedOverflowMinutes: Int = 0, lostFreeMinutes: Int = 0) {
        self.newDeadlineRisks = newDeadlineRisks
        self.displacedBlockMinutes = displacedBlockMinutes
        self.overlappedEvents = overlappedEvents
        self.addedOverflowMinutes = addedOverflowMinutes
        self.lostFreeMinutes = lostFreeMinutes
    }

    private var components: [Int] {
        [newDeadlineRisks, displacedBlockMinutes, overlappedEvents, addedOverflowMinutes, lostFreeMinutes]
    }

    public static func < (lhs: ProbeScore, rhs: ProbeScore) -> Bool {
        lhs.components.lexicographicallyPrecedes(rhs.components)
    }
}

public struct ProbeSlot: Sendable, Hashable {
    public var day: PlanDay
    /// Elapsed minutes since the start of the day.
    public var range: Range<Int>

    public init(day: PlanDay, range: Range<Int>) {
        self.day = day
        self.range = range
    }
}

/// A start time worth checking as an alternative to the draft (filled by the alternatives strand).
public struct ProbeCandidate: Sendable, Hashable {
    public enum Rule: Sendable, Hashable { case sameDayNearest, sameTimeOtherDay, nextFreeSlot }

    public var day: PlanDay
    /// Wall-clock minutes since midnight.
    public var startWallMinutes: Int
    public var rule: Rule

    public init(day: PlanDay, startWallMinutes: Int, rule: Rule) {
        self.day = day
        self.startWallMinutes = startWallMinutes
        self.rule = rule
    }
}

public struct ProbeImpact: Sendable, Hashable {
    public struct Day: Sendable, Hashable {
        public var day: PlanDay
        /// `capacity(before.capacityInput)`.
        public var before: DayCapacity
        /// `capacity(after.capacityInput)`.
        public var after: DayCapacity
        public var overlappedEvents: [ProbeEvent]
        public var displacedBlocks: [DisplacedBlock]
        public var newlyUnfitting: [ProbeUntimedTask]
        public var notes: Set<ProbeNote>

        public init(day: PlanDay, before: DayCapacity, after: DayCapacity, overlappedEvents: [ProbeEvent] = [],
                    displacedBlocks: [DisplacedBlock] = [], newlyUnfitting: [ProbeUntimedTask] = [],
                    notes: Set<ProbeNote> = []) {
            self.day = day
            self.before = before
            self.after = after
            self.overlappedEvents = overlappedEvents
            self.displacedBlocks = displacedBlocks
            self.newlyUnfitting = newlyUnfitting
            self.notes = notes
        }
    }

    public struct DisplacedBlock: Sendable, Hashable {
        public var block: ProbeBlock
        public var overlapMinutes: Int
        /// `nil`: no place before the limit.
        public var replacement: ProbeSlot?

        public init(block: ProbeBlock, overlapMinutes: Int, replacement: ProbeSlot? = nil) {
            self.block = block
            self.overlapMinutes = overlapMinutes
            self.replacement = replacement
        }
    }

    public struct DeadlineRisk: Sendable, Hashable {
        public enum Reason: Sendable, Hashable {
            case collides
            case blockWithoutSlot(taskKey: String)
            case notEnoughTime(missingMinutes: Int)
        }

        public var deadline: ImportantDeadline
        public var reasons: [Reason]
        /// Open effort up to the deadline plus the displaced minutes (0 when "not enough time" is not evaluated).
        public var neededMinutes: Int
        public var freeMinutesBefore: Int
        public var freeMinutesAfter: Int

        public init(deadline: ImportantDeadline, reasons: [Reason], neededMinutes: Int, freeMinutesBefore: Int,
                    freeMinutesAfter: Int) {
            self.deadline = deadline
            self.reasons = reasons
            self.neededMinutes = neededMinutes
            self.freeMinutesBefore = freeMinutesBefore
            self.freeMinutesAfter = freeMinutesAfter
        }
    }

    public var days: [Day]
    /// Newly at risk only.
    public var deadlineRisks: [DeadlineRisk]
    public var alreadyAtRisk: [ImportantDeadline]
    /// What was checked and what was not.
    public var coverage: ProbeCoverage
    public var score: ProbeScore
    public var hasConsequences: Bool

    public init(days: [Day], deadlineRisks: [DeadlineRisk], alreadyAtRisk: [ImportantDeadline], coverage: ProbeCoverage,
                score: ProbeScore, hasConsequences: Bool) {
        self.days = days
        self.deadlineRisks = deadlineRisks
        self.alreadyAtRisk = alreadyAtRisk
        self.coverage = coverage
        self.score = score
        self.hasConsequences = hasConsequences
    }
}
