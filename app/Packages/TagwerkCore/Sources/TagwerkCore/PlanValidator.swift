// The shared check of a day plan, whoever made it (design §5.11): the existing hard rules decide what is accepted; the soft
// rule (strain stretches) and the cost are measured on what remains. A plan from the planner and a plan from the model are
// judged by the same code, so their warnings and costs are comparable.

/// The verdict on a day plan.
public struct PlanAssessment: Sendable, Hashable {
    /// The blocks that passed the hard rules.
    public var accepted: [PlanBlock]
    /// The blocks that failed them, with the rule broken.
    public var violations: [PlanViolation]
    /// Soft findings on the accepted blocks (never a reason to reject). Their `cause` is `nil`: the search is not known.
    public var warnings: [DayPlanWarning]
    public var cost: PlanCost

    public init(accepted: [PlanBlock], violations: [PlanViolation], warnings: [DayPlanWarning], cost: PlanCost) {
        self.accepted = accepted
        self.violations = violations
        self.warnings = warnings
        self.cost = cost
    }
}

public enum PlanValidator {
    /// Checks `output` against the hard rules of `validate(_:input:)`, then measures warnings and cost of the accepted blocks
    /// together with the existing blocks of the day. The rank used for the inversions is that of the planner, so the cost of
    /// a plan from `planDay` is the same here.
    public static func assess(_ output: DayPlanOutput, input: PlanInput, loads: LoadContext,
                              rules: DayPlannerRules) -> PlanAssessment {
        let verdict = validate(.day(output), input: input)
        var accepted: [PlanBlock] = []
        if case .day(let plan) = verdict.accepted { accepted = plan.blocks }

        let solver = DayPlanSolver(request: DayPlanRequest(input: input, loads: loads, rules: rules))
        let rankIndex = Dictionary(solver.candidates.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { first, _ in first })
        var assessed: [AssessedBlock] = []
        if let day = input.days.first {
            for block in accepted {
                guard let wall = wallMinutes(of: block.start) else { continue }
                let start = day.elapsedMinutes(forWall: wall)
                assessed.append(AssessedBlock(taskKey: block.taskId, range: start..<(start + block.minutes),
                                              load: solver.candidates.first { $0.key == block.taskId }?.load))
            }
        }
        let warnings = DayPlanAssessment.warnings(
            newBlocks: assessed, fixedBlocks: solver.fixedSlots.map(\.block), breakers: solver.breakerRanges, rules: rules,
            unrated: solver.candidates.filter { $0.load == nil }.count, total: solver.candidates.count, cause: nil)
        let cost = DayPlanAssessment.cost(newBlocks: assessed, fixedSlots: solver.fixedSlots, breakers: solver.breakers,
                                          separation: solver.separation, rules: rules, rankIndex: rankIndex)
        return PlanAssessment(accepted: accepted, violations: verdict.violations, warnings: warnings, cost: cost)
    }

    /// Minutes since midnight of a "HH:mm" text; `nil` for anything else.
    static func wallMinutes(of text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let hours = Int(parts[0]), let minutes = Int(parts[1]),
              (0..<24).contains(hours), (0..<60).contains(minutes) else { return nil }
        return hours * 60 + minutes
    }
}
