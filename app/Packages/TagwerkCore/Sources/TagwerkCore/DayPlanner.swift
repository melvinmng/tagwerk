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
