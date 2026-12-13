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

// MARK: - Impact

/// Compares the day plans without and with the draft. Pure; calls `capacity(_:)`, `freeGaps`, `nextFreeSlot` and `isLate`.
///
/// Both lists must describe the same days; otherwise the result is empty. The order of the lists does not matter.
public func probeImpact(before: [ProbeDay], after: [ProbeDay], context: ProbeContext) -> ProbeImpact {
    let before = before.sorted { $0.day < $1.day }
    let after = after.sorted { $0.day < $1.day }
    guard before.map(\.day) == after.map(\.day) else {
        return ProbeImpact(days: [], deadlineRisks: [], alreadyAtRisk: [], coverage: context.coverage, score: ProbeScore(),
                           hasConsequences: false)
    }
    var placed: [PlanDay: [Range<Int>]] = [:]
    let days = after.indices.map { index in
        dayImpact(before: before[index], index: index, afterDays: after, context: context, placed: &placed)
    }
    let deadlines = assessDeadlines(before: before, after: after, days: days, context: context)
    let score = ProbeScore(
        newDeadlineRisks: deadlines.risks.count,
        displacedBlockMinutes: days.flatMap(\.displacedBlocks).reduce(0) { $0 + $1.overlapMinutes },
        overlappedEvents: days.reduce(0) { $0 + $1.overlappedEvents.count },
        addedOverflowMinutes: days.reduce(0) { $0 + max(0, $1.after.untimedOverflowMinutes - $1.before.untimedOverflowMinutes) },
        lostFreeMinutes: days.reduce(0) { $0 + max(0, $1.before.freeMinutes - $1.after.freeMinutes) })
    // Lost free time alone is no consequence: a draft in a free stretch "fits without consequences".
    let hasConsequences = score.newDeadlineRisks + score.displacedBlockMinutes + score.overlappedEvents
        + score.addedOverflowMinutes > 0
    return ProbeImpact(days: days, deadlineRisks: deadlines.risks, alreadyAtRisk: deadlines.alreadyAtRisk,
                       coverage: context.coverage, score: score, hasConsequences: hasConsequences)
}

private func dayImpact(before: ProbeDay, index: Int, afterDays: [ProbeDay], context: ProbeContext,
                       placed: inout [PlanDay: [Range<Int>]]) -> ProbeImpact.Day {
    let after = afterDays[index]
    let afterCapacity = capacity(after.capacityInput)
    var result = ProbeImpact.Day(day: after.day, before: capacity(before.capacityInput), after: afterCapacity)
    result.newlyUnfitting = newlyUnfitting(before: before, after: after, beforeCapacity: result.before, afterCapacity: afterCapacity)
    guard let draft = after.draft else { return result }
    result.notes = notes(of: draft, on: after, capacity: afterCapacity, context: context)
    if let range = draft.range {
        result.overlappedEvents = after.events.filter { $0.range.overlaps(range) }.sorted(by: ordered)
    }
    let area = collisionArea(of: after)
    for block in after.blocks.sorted(by: ordered) {
        let overlap = overlapMinutes(of: block.range, with: area)
        guard overlap > 0 else { continue }
        let replacement = replacementSlot(for: block, onDayAt: index, in: afterDays, context: context, placed: &placed)
        result.displacedBlocks.append(.init(block: block, overlapMinutes: overlap, replacement: replacement))
    }
    return result
}

private func ordered(_ lhs: ProbeEvent, _ rhs: ProbeEvent) -> Bool {
    (lhs.range.lowerBound, lhs.id) < (rhs.range.lowerBound, rhs.id)
}

private func ordered(_ lhs: ProbeBlock, _ rhs: ProbeBlock) -> Bool {
    (lhs.range.lowerBound, lhs.id) < (rhs.range.lowerBound, rhs.id)
}

private func notes(of draft: ProbePlacement, on day: ProbeDay, capacity: DayCapacity,
                   context: ProbeContext) -> Set<ProbeNote> {
    var notes: Set<ProbeNote> = []
    if draft.isAllDay { notes.insert(.allDay) }
    if draft.linkedTaskKey != nil { notes.insert(.becameBlock) }
    if draft.isDeadline { notes.insert(.isDeadline) }
    guard let range = draft.range else { return notes }
    if capacity.isDayOff {
        notes.insert(.dayOff)
    } else {
        if let hours = day.planInput.elapsedHours, !range.overlaps(hours.startMinutes..<hours.endMinutes) {
            notes.insert(.outsideWorkHours)
        }
        if let lunch = day.planInput.elapsedLunch, lunch.lowerBound <= range.lowerBound, range.upperBound <= lunch.upperBound {
            notes.insert(.insideLunch)
        }
    }
    if day.day < context.today || (day.day == context.today && range.lowerBound < context.nowMinutes) {
        notes.insert(.inThePast)
    }
    return notes
}

/// The time the draft keeps from blocks: its interval with buffer (none inside the lunch break or a trip) joined with its
/// own trips. The rule `validateBlocks` uses to reject a block with `.overlapsEvent`. A draft that became a time block
/// takes no time and has no collision area. Elapsed minutes.
private func collisionArea(of day: ProbeDay) -> [Range<Int>] {
    guard let draft = day.draft, draft.linkedTaskKey == nil, let range = draft.range else { return [] }
    let input = day.capacityInput
    let buffered = bufferedEventIntervals([range], lunch: input.lunch, travel: input.travelIntervals, buffer: input.bufferMinutes)
    return buffered + draft.travel
}

/// How many minutes of `range` lie inside `area`; overlapping parts of the area count once.
private func overlapMinutes(of range: Range<Int>, with area: [Range<Int>]) -> Int {
    var union: [Range<Int>] = []
    for interval in area.filter({ !$0.isEmpty }).sorted(by: { $0.lowerBound < $1.lowerBound }) {
        if let last = union.last, interval.lowerBound <= last.upperBound {
            union[union.count - 1] = last.lowerBound..<max(last.upperBound, interval.upperBound)
        } else {
            union.append(interval)
        }
    }
    return union.reduce(0) { total, interval in
        let lower = max(range.lowerBound, interval.lowerBound), upper = min(range.upperBound, interval.upperBound)
        return total + max(0, upper - lower)
    }
}

/// The first stretch from now on that holds the whole block and ends before the limit of its task: on its own day without
/// the block, then on the following days. Places given to earlier blocks count as taken. `nil` when there is none.
private func replacementSlot(for block: ProbeBlock, onDayAt index: Int, in days: [ProbeDay], context: ProbeContext,
                             placed: inout [PlanDay: [Range<Int>]]) -> ProbeSlot? {
    let minutes = block.range.count
    for position in index..<days.count {
        let day = days[position]
        if day.day < context.today { continue }
        var planInput = day.planInput
        if position == index, let own = planInput.blocks.firstIndex(of: block.range) { planInput.blocks.remove(at: own) }
        planInput.blocks += placed[day.day] ?? []
        let from = day.day == context.today ? context.nowMinutes : nil
        // `nextFreeSlot` falls back to a shortened stretch; a block has to fit as a whole.
        guard let found = nextFreeSlot(planInput, after: 0, minutes: minutes, fromMinutes: from), found.count >= minutes else {
            continue
        }
        let range = found.lowerBound..<(found.lowerBound + minutes)
        let late = isLate(day: day.day, endMinutes: planInput.wallMinutes(forElapsed: range.upperBound), limit: block.limit,
                          today: context.today, earliestWorkDay: context.earliestWorkDay, nowMinutes: context.nowMinutes)
        // Later stretches and later days are later still.
        if late { return nil }
        placed[day.day, default: []].append(range)
        return ProbeSlot(day: day.day, range: range)
    }
    return nil
}


// MARK: - Tasks without a time block

/// The tasks of the day list that no longer fit into the free time: walking the list in its order, the first task with which
/// the sum exceeds the free time and every task after it. The free time is the one `untimedOverflowMinutes` compares with.
private func unfittingTasks(of day: ProbeDay, capacity: DayCapacity) -> [ProbeUntimedTask] {
    guard !capacity.isDayOff else { return [] }
    let free = max(0, capacity.remainingMinutes ?? capacity.freeMinutes)
    var sum = 0
    var overflowing = false
    return day.untimed.filter { task in
        sum += task.minutes
        if sum > free { overflowing = true }
        return overflowing
    }
}

/// The tasks that fitted before the draft and do not fit now.
private func newlyUnfitting(before: ProbeDay, after: ProbeDay, beforeCapacity: DayCapacity,
                            afterCapacity: DayCapacity) -> [ProbeUntimedTask] {
    let unfittingBefore = Set(unfittingTasks(of: before, capacity: beforeCapacity).map(\.taskKey))
    return unfittingTasks(of: after, capacity: afterCapacity).filter { !unfittingBefore.contains($0.taskKey) }
}

// MARK: - Deadlines

/// The limit a deadline stands for: its time when it has one, otherwise its whole day.
private func limit(of deadline: ImportantDeadline, calendar: Calendar) -> DueDate {
    if let time = deadline.time { return DueDate(date: time, includeTime: true, calendar: calendar) }
    return DueDate(year: deadline.day.year, month: deadline.day.month, day: deadline.day.day)
}

/// The earlier of two limits; `nil` is no limit. A limit without a time lies at the end of its day, like in `isLate`, so a
/// time on the same day is earlier. The app uses it for the limit of a task (earlier of due date and anchor).
public func earlierLimit(_ lhs: DueDate?, _ rhs: DueDate?) -> DueDate? {
    guard let lhs else { return rhs }
    guard let rhs else { return lhs }
    return isNotAfter(lhs, rhs) ? lhs : rhs
}

/// Orders limits by time; a limit without a time lies at the end of its day (`isLate` includes the whole day).
private func isNotAfter(_ lhs: DueDate, _ rhs: DueDate) -> Bool {
    func key(_ due: DueDate) -> [Int] {
        [due.year, due.month, due.day, due.hour.map { $0 * 60 + (due.minute ?? 0) } ?? Int.max]
    }
    return key(lhs).lexicographicallyPrecedes(key(rhs)) || key(lhs) == key(rhs)
}

/// Free time from now until `limit`: the free stretches of every day up to it, on its day only the part before its time.
private func freeMinutes(until limit: DueDate, in days: [ProbeDay], context: ProbeContext) -> Int {
    let limitDay = PlanDay(limit)
    return days.reduce(0) { total, day in
        guard day.day >= context.today, day.day <= limitDay else { return total }
        let gaps = freeGaps(day.planInput, fromMinutes: day.day == context.today ? context.nowMinutes : nil)
        guard day.day == limitDay, let hour = limit.hour else { return total + gaps.reduce(0) { $0 + $1.count } }
        let cutoff = day.planInput.elapsedMinutes(forWall: hour * 60 + (limit.minute ?? 0))
        return total + gaps.reduce(0) { $0 + max(0, min($1.upperBound, cutoff) - $1.lowerBound) }
    }
}

/// The minutes of a draft that became a time block of `taskKey`, from now until `limit` (on its day only before its time).
private func draftBlockMinutes(of taskKey: String, until limit: DueDate, in days: [ProbeDay], context: ProbeContext) -> Int {
    let limitDay = PlanDay(limit)
    return days.reduce(0) { total, day in
        guard day.day >= context.today, day.day <= limitDay, let draft = day.draft, draft.linkedTaskKey == taskKey,
              let range = draft.range else { return total }
        let from = day.day == context.today ? max(range.lowerBound, context.nowMinutes) : range.lowerBound
        var to = range.upperBound
        if day.day == limitDay, let hour = limit.hour {
            to = min(to, day.planInput.elapsedMinutes(forWall: hour * 60 + (limit.minute ?? 0)))
        }
        return total + max(0, to - from)
    }
}

/// Elapsed minute of `time` on `day`.
private func elapsedMinute(of time: Date, on day: PlanDay, calendar: Calendar) -> Int {
    Int(time.timeIntervalSince(day.startDate(in: calendar)) / 60)
}

/// The deadlines the draft puts at risk (design section 6). A deadline counts as endangered by the draft when it has a reason
/// that did not exist before: a collision (G1), a displaced block without a place (G2) or, when the time until the deadline
/// is known, effort that does not fit into the free time any more (G3). A deadline that already lacked time before the draft
/// and gets no new reason is listed as "already at risk"; it is not a consequence of the draft.
private func assessDeadlines(before: [ProbeDay], after: [ProbeDay], days: [ProbeImpact.Day],
                             context: ProbeContext) -> (risks: [ProbeImpact.DeadlineRisk], alreadyAtRisk: [ImportantDeadline]) {
    let calendar = context.calendar
    let coverage = context.coverage
    let checked = context.deadlines.filter { deadline in
        guard coverage.range.contains(deadline.day) else { return false }
        if let last = coverage.deadlinesUncheckedAfter, deadline.day > last { return false }
        if let first = coverage.deadlinesUncheckedBefore, deadline.day < first { return false }
        // A limit that cannot be met any more is not enforced, as `isLate` does: any later day is late exactly when it is.
        let due = limit(of: deadline, calendar: calendar)
        return isLate(day: deadline.day.adding(days: 1, calendar: calendar), endMinutes: nil, limit: due, today: context.today,
                      earliestWorkDay: context.earliestWorkDay, nowMinutes: context.nowMinutes)
    }.sorted { lhs, rhs in
        (lhs.day, lhs.time ?? .distantFuture, lhs.id) < (rhs.day, rhs.time ?? .distantFuture, rhs.id)
    }
    let displaced = days.flatMap(\.displacedBlocks)
    let areas = Dictionary(after.map { ($0.day, collisionArea(of: $0)) }, uniquingKeysWith: { first, _ in first })

    var risks: [ProbeImpact.DeadlineRisk] = []
    var alreadyAtRisk: [ImportantDeadline] = []
    for deadline in checked {
        let due = limit(of: deadline, calendar: calendar)
        var reasons: [ProbeImpact.DeadlineRisk.Reason] = []

        // G1: the draft with buffer and trips covers the time of the deadline or cuts into the deadline event.
        if let time = deadline.time {
            let minute = elapsedMinute(of: time, on: deadline.day, calendar: calendar)
            let covered = (areas[deadline.day] ?? []).contains { $0.contains(minute) }
            let cut = deadline.eventID.map { eventID in
                after.contains { day in
                    let area = areas[day.day] ?? []
                    return day.events.contains { event in event.id == eventID && area.contains { $0.overlaps(event.range) } }
                }
            } ?? false
            if covered || cut { reasons.append(.collides) }
        }

        // G2: a displaced block of this deadline has no place before its limit.
        for item in displaced where item.replacement == nil && item.block.deadlineID == deadline.id {
            reasons.append(.blockWithoutSlot(taskKey: item.block.taskKey))
        }

        // G3: open effort until the deadline against free time until then. A necessary condition only.
        var needed = 0, freeBefore = 0, freeAfter = 0
        var wasShort = false
        if coverage.checksRemainingTime {
            let counted = context.demands.filter { isNotAfter($0.limit, due) }
            let countedKeys = Set(counted.map(\.taskKey))
            let effort = counted.reduce(0) { $0 + $1.minutes }
            let displacedMinutes = displaced.filter { countedKeys.contains($0.block.taskKey) }.reduce(0) { $0 + $1.overlapMinutes }
            // A draft that became a time block of a counted task does that task's work: its minutes before the limit leave
            // the free time and the open effort alike, at most the open effort of the task.
            let draftWork = counted.reduce(0) { total, demand in
                total + min(demand.minutes, draftBlockMinutes(of: demand.taskKey, until: due, in: after, context: context))
            }
            needed = effort + displacedMinutes - draftWork
            freeBefore = freeMinutes(until: due, in: before, context: context)
            freeAfter = freeMinutes(until: due, in: after, context: context)
            wasShort = effort > freeBefore
            if needed > freeAfter && !wasShort { reasons.append(.notEnoughTime(missingMinutes: needed - freeAfter)) }
        }

        if !reasons.isEmpty {
            risks.append(.init(deadline: deadline, reasons: reasons, neededMinutes: needed, freeMinutesBefore: freeBefore,
                               freeMinutesAfter: freeAfter))
        } else if wasShort {
            alreadyAtRisk.append(deadline)
        }
    }
    return (risks, alreadyAtRisk)
}
