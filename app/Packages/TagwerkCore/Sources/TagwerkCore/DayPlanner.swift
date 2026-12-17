import Foundation

// The rule-based day planner (design §5). A pure function from a request to a proposal: no clock, no randomness, no
// collation, no input or output. The caller passes everything, including "now" (inside `PlanInput`).

/// An existing time block of the day with the load of its task.
public struct FixedBlock: Sendable, Hashable {
    /// Elapsed minutes since the start of the day, as `PlanInputDay.blocks`.
    public var range: Range<Int>
    /// `nil` when the task is not rated or cannot be found.
    public var load: CognitiveLoad?

    public init(range: Range<Int>, load: CognitiveLoad?) {
        self.range = range
        self.load = load
    }
}

/// The loads the planner and the validator need besides the plan input.
public struct LoadContext: Sendable, Hashable {
    /// Resolved load per task key; a missing key means unrated.
    public var taskLoads: [String: CognitiveLoad]
    /// Loads of the existing blocks. They are matched to `PlanInputDay.blocks` by their time; a block without an entry here
    /// counts as unrated.
    public var fixedBlocks: [FixedBlock]

    public init(taskLoads: [String: CognitiveLoad] = [:], fixedBlocks: [FixedBlock] = []) {
        self.taskLoads = taskLoads
        self.fixedBlocks = fixedBlocks
    }
}

/// Everything the planner needs. `input` holds one planning day and the candidate tasks (design §5.1): tasks that are not
/// done, assigned to or due on the day and without a block on it. Existing blocks and events are never moved.
public struct DayPlanRequest: Sendable, Hashable {
    public var input: PlanInput
    public var loads: LoadContext
    public var rules: DayPlannerRules

    public init(input: PlanInput, loads: LoadContext = LoadContext(), rules: DayPlannerRules = DayPlannerRules()) {
        self.input = input
        self.loads = loads
        self.rules = rules
    }
}

// MARK: - Proposal

/// Why a block stands where it stands (design §5.9); the first applicable line.
public enum PlacementReason: String, Sendable, Hashable, Codable {
    /// The task has a deadline with a time; the block ends before it.
    case deadline
    /// The start follows the recovery rule: the pause after the block before is kept free.
    case pauseBefore
    /// The block moved away from the rank order so that demanding tasks do not follow each other.
    case alternation
    /// The block moved away from the rank order so that a task of higher rank still finds room.
    case madeRoom
    case recovery
    /// The next task by rank went into the first gap that fits.
    case firstFit
}

/// One block of the proposal.
public struct DayPlacement: Sendable, Hashable {
    public var taskKey: String
    /// Elapsed minutes since the start of the day.
    public var start: Int
    public var minutes: Int
    /// `nil` when the task is not rated.
    public var load: CognitiveLoad?
    public var reason: PlacementReason
    /// For `firstFit`: earlier free gaps existed, but all were shorter than this many minutes.
    public var earlierGapsShorterThan: Int?

    public var end: Int { start + minutes }

    public init(taskKey: String, start: Int, minutes: Int, load: CognitiveLoad?, reason: PlacementReason,
                earlierGapsShorterThan: Int? = nil) {
        self.taskKey = taskKey
        self.start = start
        self.minutes = minutes
        self.load = load
        self.reason = reason
        self.earlierGapsShorterThan = earlierGapsShorterThan
    }
}

/// Why a candidate got no block (design §5.10). The reasons "rejected by the person" and "failed on apply" belong to the app.
public enum LeftOverReason: Sendable, Hashable {
    /// No gap lets a block end before the deadline; `longestMinutesBeforeDeadline` is the most free time in a row before it.
    case deadlineUnreachable(longestMinutesBeforeDeadline: Int)
    /// Even the empty gaps of the day are shorter than the block.
    case noGapLargeEnough(neededMinutes: Int, longestGapMinutes: Int)
    /// There would have been room, but tasks of higher rank use it.
    case takenByHigherRank(neededMinutes: Int, longestRemainingGapMinutes: Int)
    case recoveryNotPlaced
    /// The finished plan failed the check of the existing rules; a programming error that is handled, not hidden.
    case validationFailed

    public var code: String {
        switch self {
        case .deadlineUnreachable: "deadlineUnreachable"
        case .noGapLargeEnough: "noGapLargeEnough"
        case .takenByHigherRank: "takenByHigherRank"
        case .recoveryNotPlaced: "recoveryNotPlaced"
        case .validationFailed: "validationFailed"
        }
    }
}

/// A candidate that got no block.
public struct DayLeftOver: Sendable, Hashable {
    public var taskKey: String
    public var minutes: Int
    public var reason: LeftOverReason

    public init(taskKey: String, minutes: Int, reason: LeftOverReason) {
        self.taskKey = taskKey
        self.minutes = minutes
        self.reason = reason
    }
}

/// Why a stretch is longer than the focus length.
public enum StrainCause: String, Sendable, Hashable, Codable {
    /// No tried plan with the same candidates placed has a smaller overrun.
    case noAlternative
    /// A plan with a smaller overrun exists; the rank order weighed more under the chosen variety.
    case rankKept
    /// The improvement search ran, so a better arrangement may exist that it did not find.
    case notExhaustive
}

/// A soft finding (design §5.10). Warnings never block anything.
public enum DayPlanWarning: Sendable, Hashable, Codable {
    /// Two or more blocks in a row, without relief, carry more load than the focus length. `taskKeys` are the new blocks of
    /// the stretch; `cause` is `nil` where the planner's search is not known (an assessed plan from elsewhere).
    case strainStretch(taskKeys: [String], startMinute: Int, endMinute: Int, loadMinutes: Int, focusMinutes: Int,
                       cause: StrainCause?)
    /// One block alone carries more load than the focus length.
    case longBlock(taskKey: String, loadMinutes: Int, focusMinutes: Int)
    case recoveryNotPlaced
    /// At least half of the candidates are not rated, so the variety rule works only in part.
    case unratedShare(unrated: Int, total: Int)

    public var code: String {
        switch self {
        case .strainStretch: "strainStretch"
        case .longBlock: "longBlock"
        case .recoveryNotPlaced: "recoveryNotPlaced"
        case .unratedShare: "unratedShare"
        }
    }
}

/// The result of `planDay`.
public struct DayPlanProposal: Sendable, Hashable {
    /// Chronological.
    public var placements: [DayPlacement]
    /// In rank order.
    public var leftOver: [DayLeftOver]
    public var warnings: [DayPlanWarning]
    public var cost: PlanCost
    /// Every order of the candidates was tried; otherwise the plan is a local optimum of the improvement search.
    public var searchedEveryOrder: Bool

    public var leftOverMinutes: Int { leftOver.reduce(0) { $0 + $1.minutes } }

    public init(placements: [DayPlacement], leftOver: [DayLeftOver], warnings: [DayPlanWarning], cost: PlanCost,
                searchedEveryOrder: Bool) {
        self.placements = placements
        self.leftOver = leftOver
        self.warnings = warnings
        self.cost = cost
        self.searchedEveryOrder = searchedEveryOrder
    }
}

/// Plans one day by rules (design §5). Pure: the same request gives the same proposal, whatever the order of the lists in it.
/// Existing events and blocks are never touched; the proposal only adds blocks.
///
/// - Parameters:
///   - exhaustiveLimit: up to this many candidates every order is tried (tests lower or raise it to compare the searches).
///   - maximumPasses: upper bound of the passes of the improvement search; `nil` allows as many passes as candidates.
public func planDay(_ request: DayPlanRequest, exhaustiveLimit: Int = DayPlannerConstants.exhaustiveLimit,
                    maximumPasses: Int? = nil) -> DayPlanProposal {
    let solver = DayPlanSolver(request: request)
    let found = solver.search(exhaustiveLimit: exhaustiveLimit, maximumPasses: maximumPasses)
    let plan = found.plan
    let identity = Array(solver.candidates.indices)
    let baseline = solver.decode(order: identity, variant: .direct)
    let traced = solver.decode(order: found.order, variant: found.variant, recordSteps: true)

    // How the overflow of the baseline compares with the chosen plan: positive when the baseline leaves a candidate of
    // higher rank unplaced.
    var overflowOrder = 0
    for index in identity {
        let left = baseline.starts[index] < 0, right = plan.starts[index] < 0
        if left != right { overflowOrder = left ? 1 : -1; break }
    }

    var placements: [DayPlacement] = []
    for step in traced.steps {
        let candidate = solver.candidates[step.candidate]
        var reason = PlacementReason.firstFit
        if candidate.limit != nil {
            reason = .deadline
        } else if step.start != step.gapStart {
            reason = .pauseBefore
        } else if baseline.starts[step.candidate] >= 0, baseline.starts[step.candidate] != step.start {
            if overflowOrder > 0 {
                reason = .madeRoom
            } else if overflowOrder == 0, baseline.excessQuarterHours > plan.excessQuarterHours {
                reason = .alternation
            }
        }
        placements.append(DayPlacement(
            taskKey: candidate.key, start: step.start, minutes: candidate.minutes, load: candidate.load, reason: reason,
            earlierGapsShorterThan: reason == .firstFit && step.earlierGapsAllShorter ? candidate.minutes : nil))
    }
    placements.sort { $0.start < $1.start }

    let longestGap = solver.initialGaps.map(\.length).max() ?? 0
    let longestRemaining = plan.remainingGaps.map(\.length).max() ?? 0
    var leftOver: [DayLeftOver] = []
    for (index, candidate) in solver.candidates.enumerated() where plan.starts[index] < 0 {
        let reason: LeftOverReason
        let beforeDeadline = candidate.limit.map { limit in
            solver.initialGaps.map { max(0, min($0.end, limit) - $0.start) }.max() ?? 0
        }
        if candidate.limitIsUnreachable {
            reason = .deadlineUnreachable(longestMinutesBeforeDeadline: 0)
        } else if let beforeDeadline, beforeDeadline < candidate.minutes {
            reason = .deadlineUnreachable(longestMinutesBeforeDeadline: beforeDeadline)
        } else if candidate.minutes > longestGap {
            reason = .noGapLargeEnough(neededMinutes: candidate.minutes, longestGapMinutes: longestGap)
        } else {
            reason = .takenByHigherRank(neededMinutes: candidate.minutes, longestRemainingGapMinutes: longestRemaining)
        }
        leftOver.append(DayLeftOver(taskKey: candidate.key, minutes: candidate.minutes, reason: reason))
    }

    // Self-check (design §5.7 step 7): the result must pass the existing hard checks. A failure is a programming error; the
    // block moves to the left-over tasks instead of reaching the person.
    if let day = request.input.days.first, !placements.isEmpty {
        let output = DayPlanOutput(blocks: placements.map { DayPlanner.block(for: $0, day: day) }, unscheduled: [], risks: [],
                                   estimates: [])
        let failed = Set(validate(.day(output), input: request.input).violations.map(\.taskId))
        if !failed.isEmpty {
            for placement in placements where failed.contains(placement.taskKey) {
                leftOver.append(DayLeftOver(taskKey: placement.taskKey, minutes: placement.minutes, reason: .validationFailed))
            }
            placements.removeAll { failed.contains($0.taskKey) }
        }
    }
    let rankIndex = Dictionary(solver.candidates.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { first, _ in first })
    leftOver.sort { (rankIndex[$0.taskKey] ?? .max) < (rankIndex[$1.taskKey] ?? .max) }

    let cause: StrainCause
    if solver.candidates.count > exhaustiveLimit {
        cause = .notExhaustive
    } else if let smallest = found.smallestExcessWithSameOverflow, smallest < plan.excessQuarterHours {
        cause = .rankKept
    } else {
        cause = .noAlternative
    }
    let assessed = placements.map { AssessedBlock(taskKey: $0.taskKey, range: $0.start..<$0.end, load: $0.load) }
    var warnings = DayPlanAssessment.warnings(
        newBlocks: assessed, fixedBlocks: solver.fixedSlots.map(\.block), breakers: solver.breakerRanges,
        rules: request.rules, unrated: solver.candidates.filter { $0.load == nil }.count, total: solver.candidates.count,
        cause: cause)
    let cost = DayPlanAssessment.cost(newBlocks: assessed, fixedSlots: solver.fixedSlots, breakers: solver.breakers,
                                      separation: solver.separation, rules: request.rules, rankIndex: rankIndex)

    // DT7a: movement never changes the task order, rank cost or demand statistics.
    let movement = request.rules.movement
    if let day = request.input.days.first, movement.applies(to: day, input: request.input) {
        let key = MovementRule.key(for: day.day)
        let minutes = movement.durationMinutes
        if let start = movement.firstStart(on: day, gaps: plan.remainingGaps) {
            placements.append(DayPlacement(taskKey: key, start: start, minutes: minutes, load: nil, reason: .recovery))
            placements.sort { $0.start < $1.start }
        } else {
            leftOver.append(DayLeftOver(taskKey: key, minutes: minutes, reason: .recoveryNotPlaced))
            warnings.append(.recoveryNotPlaced)
        }
    }

    return DayPlanProposal(placements: placements, leftOver: leftOver, warnings: warnings, cost: cost,
                           searchedEveryOrder: solver.candidates.count <= exhaustiveLimit)
}

enum DayPlanner {
    /// The block of the existing checks for a placement: wall-clock "HH:mm" on the planning day.
    static func block(for placement: DayPlacement, day: PlanInputDay) -> PlanBlock {
        PlanBlock(taskId: placement.taskKey, start: clockText(day.wallMinutes(forElapsed: placement.start)),
                  minutes: placement.minutes, reason: placement.reason.rawValue)
    }

    static func clockText(_ minutes: Int) -> String {
        let hours = minutes / 60 % 24, rest = minutes % 60
        return (hours < 10 ? "0" : "") + String(hours) + ":" + (rest < 10 ? "0" : "") + String(rest)
    }
}

extension DayPlanProposal {
    /// The proposal in the form of the existing checks and of the AI planner's answer: blocks in wall-clock time, with the
    /// code of the reason as text, and the left-over tasks as unscheduled.
    public func output(for input: PlanInput) -> DayPlanOutput {
        guard let day = input.days.first else { return DayPlanOutput(blocks: [], unscheduled: [], risks: [], estimates: []) }
        return DayPlanOutput(
            blocks: placements.filter { $0.reason != .recovery }.map { DayPlanner.block(for: $0, day: day) },
            unscheduled: leftOver.filter { $0.reason != .recoveryNotPlaced }.map { PlanUnscheduled(taskId: $0.taskKey, reason: $0.reason.code) },
            risks: [], estimates: [])
    }
}
