import Foundation
import Testing
@testable import TagwerkCore

/// The shared check of day plans (design §5.11) and the acceptance test AT-13.
struct PlanValidatorTests {
    private func block(_ key: String, _ start: String, _ minutes: Int) -> PlanBlock {
        PlanBlock(taskId: "local:\(key)", start: start, minutes: minutes, reason: "firstFit")
    }

    private func assess(_ scenario: DayScenario, _ blocks: [PlanBlock]) -> PlanAssessment {
        PlanValidator.assess(DayPlanOutput(blocks: blocks, unscheduled: [], risks: [], estimates: []),
                             input: scenario.planInput(), loads: scenario.loadContext(), rules: scenario.rules)
    }

    private func base(events: [Range<Int>] = []) -> DayScenario {
        DayScenario(events: events, tasks: [
            AcceptanceScenarios.task("a", 60, .high, .p2), AcceptanceScenarios.task("b", 60, .high, .p2),
            AcceptanceScenarios.task("c", 30, .low, .p3),
        ])
    }

    // MARK: Hard rules: a block that breaks one is not accepted and names the rule

    @Test func unknownTask_isRejected() {
        let result = assess(base(), [block("zzz", "09:00", 60)])
        #expect(result.accepted.isEmpty)
        #expect(result.violations.map(\.reason) == [.unknownTask])
    }

    @Test func duplicate_isRejected() {
        let result = assess(base(), [block("a", "09:00", 30), block("a", "10:00", 30)])
        #expect(result.accepted.map(\.taskId) == ["local:a"])
        #expect(result.violations.map(\.reason) == [.duplicate])
    }

    @Test func invalidTime_isRejected() {
        let result = assess(base(), [block("a", "9 Uhr", 60)])
        #expect(result.accepted.isEmpty)
        #expect(result.violations.map(\.reason) == [.invalidTime])
    }

    @Test func outsideWorkHours_isRejected() {
        let result = assess(base(), [block("a", "08:45", 60), block("b", "17:30", 60)])
        #expect(result.accepted.isEmpty)
        #expect(result.violations.map(\.reason) == [.outsideWorkHours, .outsideWorkHours])
    }

    @Test func lunchBreak_isRejected() {
        let result = assess(base(), [block("a", "11:30", 60)])
        #expect(result.violations.map(\.reason) == [.overlapsLunch])
    }

    @Test func event_isRejected() {
        let result = assess(base(events: [600..<660]), [block("a", "10:30", 60)])
        #expect(result.violations.map(\.reason) == [.overlapsEvent])
    }

    @Test func overlappingBlocks_theSecondIsRejected() {
        let result = assess(base(), [block("a", "09:00", 60), block("b", "09:30", 60)])
        #expect(result.accepted.map(\.taskId) == ["local:a"])
        #expect(result.violations.map(\.reason) == [.overlapsBlock])
    }

    @Test func inThePast_isRejected() {
        var scenario = base()
        scenario.now = 10 * 60
        let result = assess(scenario, [block("a", "09:00", 60)])
        #expect(result.violations.map(\.reason) == [.inThePast])
    }

    @Test func afterTheDueTime_isRejected() {
        var scenario = base()
        scenario.tasks[0].due = AcceptanceScenarios.today(10)
        let result = assess(scenario, [block("a", "09:30", 60)])
        #expect(result.violations.map(\.reason) == [.afterDue])
    }

    @Test func aRejectedBlockDoesNotCountInTheCostOrTheWarnings() {
        // The only block is rejected, so nothing is measured.
        let result = assess(base(), [block("a", "11:30", 60)])
        #expect(result.accepted.isEmpty)
        #expect(result.warnings.isEmpty)
        #expect(result.cost == PlanCost(excessQuarterHours: 0, inversions: 0, variety: .light))
    }

    // MARK: The soft rule only warns

    @Test func strainStretch_isAcceptedAndWarnsWithoutACause() {
        // 120 minutes of demanding work in a row against a focus length of 90.
        let result = assess(base(), [block("a", "09:00", 60), block("b", "10:00", 60)])
        #expect(result.violations.isEmpty)
        #expect(result.accepted.count == 2)
        #expect(result.warnings == [.strainStretch(taskKeys: ["local:a", "local:b"], startMinute: 540, endMinute: 660,
                                                   loadMinutes: 120, focusMinutes: 90, cause: nil)])
        #expect(result.cost.excessQuarterHours == 2)
    }

    @Test func strainStretch_withVarietyOff_saysNothing() {
        var scenario = base()
        scenario.rules.variety = .off
        let result = assess(scenario, [block("a", "09:00", 60), block("b", "10:00", 60)])
        #expect(result.violations.isEmpty)
        #expect(result.warnings.isEmpty)
        #expect(result.cost.total == result.cost.inversions)
    }

    @Test func rankInversions_areCounted() {
        // c (low priority) before a (higher priority): one inversion.
        let result = assess(base(), [block("c", "09:00", 30), block("a", "10:00", 60)])
        #expect(result.violations.isEmpty)
        #expect(result.cost.inversions == 1)
    }

    // MARK: The planner and the validator judge the same

    @Test func everyScenario_theProposalPassesAndHasTheSameCost() {
        for (name, scenario) in AcceptanceScenarios.all() {
            let request = scenario.request()
            let proposal = planDay(request)
            let result = PlanValidator.assess(proposal.output(for: request.input), input: request.input,
                                              loads: request.loads, rules: request.rules)
            #expect(result.violations.isEmpty, "\(name)")
            #expect(result.accepted.count == proposal.placements.count, "\(name)")
            #expect(result.cost == proposal.cost, "\(name)")
            #expect(result.warnings.map(\.code) == proposal.warnings.map(\.code), "\(name)")
        }
    }

    @Test func output_carriesTheReasonCodesAndTheLeftOverTasks() {
        let request = AcceptanceScenarios.at04().request()
        let proposal = planDay(request)
        let output = proposal.output(for: request.input)
        #expect(output.blocks.map(\.reason) == proposal.placements.map { $0.reason.rawValue })
        #expect(output.unscheduled.map(\.reason) == ["takenByHigherRank", "noGapLargeEnough"])
        #expect(output.blocks.map(\.start) == proposal.placements.map { clock($0.start) })
    }

    // MARK: AT-13: generated days

    private func generatedScenario(_ generator: inout SeededGenerator) -> DayScenario {
        var scenario = DayScenario()
        scenario.now = 7 * 60 + generator.next(5) * 60
        let start = 6 * 60 + generator.next(5) * 60
        let end = 15 * 60 + generator.next(6) * 60
        scenario.hours = generator.next(12) == 0 ? nil : WorkHours(startMinutes: start, endMinutes: end)
        scenario.lunch = generator.next(4) == 0 ? nil : (12 * 60 + generator.next(2) * 30)..<(13 * 60 + generator.next(2) * 30)
        scenario.buffer = [0, 5, 10, 15][generator.next(4)]
        scenario.events = (0..<generator.next(7)).map { _ in
            let from = 7 * 60 + generator.next(120) * 5
            return from..<(from + 15 + generator.next(24) * 5)
        }
        let fixedLoads: [CognitiveLoad?] = [nil, .low, .medium, .high]
        scenario.fixed = (0..<generator.next(3)).map { _ in
            let from = 8 * 60 + generator.next(100) * 5
            return FixedBlock(range: from..<(from + 30 + generator.next(10) * 5),
                              load: fixedLoads[generator.next(4)])
        }
        let loads: [CognitiveLoad?] = [nil, .low, .medium, .high]
        let priorities: [Priority?] = [nil, .p1, .p2, .p3, .p4]
        scenario.tasks = (0..<(1 + generator.next(12))).map { index in
            let due: DueDate? = generator.next(3) == 0
                ? AcceptanceScenarios.today(9 + generator.next(10), generator.next(4) * 15) : nil
            return ScenarioTask("local:g\(index)", 15 + generator.next(35) * 5, loads[generator.next(4)],
                                priority: priorities[generator.next(5)], due: due)
        }
        scenario.rules = DayPlannerRules(variety: Variety.allCases[generator.next(3)],
                                         focusMinutes: [60, 90, 120][generator.next(3)],
                                         recoveryMinutes: [0, 10, 15][generator.next(3)])
        return scenario
    }

    @Test func at13_generatedDays_theProposalAlwaysPassesTheHardRules() {
        var generator = SeededGenerator(seed: 13)
        for round in 0..<200 {
            let scenario = generatedScenario(&generator)
            let request = scenario.request()
            let proposal = planDay(request)
            let verdict = validate(.day(proposal.output(for: request.input)), input: request.input)
            #expect(verdict.violations.isEmpty, "round \(round): \(verdict.violations)")
            let placed = Set(proposal.placements.map(\.taskKey)), left = Set(proposal.leftOver.map(\.taskKey))
            #expect(placed.isDisjoint(with: left), "round \(round)")
            #expect(placed.count == proposal.placements.count, "round \(round)")
            #expect(!proposal.leftOver.contains { $0.reason == .validationFailed }, "round \(round)")
        }
    }
}
