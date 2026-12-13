import Foundation
import Testing
@testable import TagwerkCore

struct DayPlanSolverTests {
    private func hourDue(_ hour: Int, _ minute: Int = 0) -> DueDate {
        DueDate(year: 2026, month: 11, day: 18, hour: hour, minute: minute)
    }

    /// Decodes the candidates in rank order and returns the start per key (nil = not placed).
    private func starts(_ scenario: DayScenario, order: [Int]? = nil, variant: DecodeVariant = .direct) -> [String: Int?] {
        let solver = DayPlanSolver(request: scenario.request())
        let plan = solver.decode(order: order ?? Array(solver.candidates.indices), variant: variant)
        var result: [String: Int?] = [:]
        for (index, candidate) in solver.candidates.enumerated() {
            result[candidate.key] = plan.starts[index] >= 0 ? plan.starts[index] : nil
        }
        return result
    }

    @Test func direct_putsEachTaskIntoTheFirstGapThatFits() {
        let scenario = DayScenario(tasks: [ScenarioTask("local:a", 60), ScenarioTask("local:b", 30)])
        let result = starts(scenario)
        #expect(result["local:a"] == .some(9 * 60))
        #expect(result["local:b"] == .some(10 * 60))
    }

    @Test func direct_skipsAGapThatIsTooShort() {
        // The gap 09:00-09:50 is too short for 60 minutes; the next one starts after the event and its buffer.
        let scenario = DayScenario(events: [600..<630], tasks: [ScenarioTask("local:a", 60)])
        #expect(starts(scenario)["local:a"] == .some(10 * 60 + 40))
    }

    @Test func gapStart_isRoundedUpToTheGrid() {
        // The event ends at 10:28; with the buffer the gap starts at 10:38 and the block at 10:40.
        let scenario = DayScenario(events: [540..<628], tasks: [ScenarioTask("local:a", 30)])
        #expect(starts(scenario)["local:a"] == .some(10 * 60 + 40))
    }

    @Test func deadline_limitsTheEnd() {
        // Free from 10:10 to 12:00; a block of 60 minutes would end at 11:10, after the deadline at 11:00.
        let scenario = DayScenario(events: [540..<600], tasks: [ScenarioTask("local:a", 60, due: hourDue(11))])
        #expect(starts(scenario)["local:a"] == .some(nil))
        let later = DayScenario(events: [540..<600], tasks: [ScenarioTask("local:a", 60, due: hourDue(11, 10))])
        #expect(starts(later)["local:a"] == .some(10 * 60 + 10))
    }

    @Test func noGap_leavesTheTaskUnplaced() {
        let scenario = DayScenario(events: [540..<720, 780..<1080], tasks: [ScenarioTask("local:a", 30)])
        #expect(starts(scenario)["local:a"] == .some(nil))
    }

    @Test func taskLongerThanEveryGap_isNotShortened() {
        // The longest gap of the day is the afternoon, 13:00-18:00 (300 minutes).
        let scenario = DayScenario(tasks: [ScenarioTask("local:a", 360)])
        #expect(starts(scenario)["local:a"] == .some(nil))
    }

    @Test func order_decidesWhoGetsTheGap() {
        // 09:00-12:00 holds one of the two 150-minute blocks; the afternoon holds the other.
        let scenario = DayScenario(tasks: [ScenarioTask("local:a", 150), ScenarioTask("local:b", 150)])
        let forward = starts(scenario, order: [0, 1])
        #expect(forward["local:a"] == .some(9 * 60) && forward["local:b"] == .some(13 * 60))
        let backward = starts(scenario, order: [1, 0])
        #expect(backward["local:b"] == .some(9 * 60) && backward["local:a"] == .some(13 * 60))
    }

    @Test func spread_picksTheStartThatRaisesTheOverrunLeast() {
        // An existing demanding block 09:00-10:00. Directly after it (10:10) a second one would form a stretch of 120 minutes.
        let fixed = FixedBlock(range: 540..<600, load: .high)
        let scenario = DayScenario(fixed: [fixed], tasks: [ScenarioTask("local:a", 60, .high)])
        #expect(starts(scenario, variant: .direct)["local:a"] == .some(10 * 60 + 10))
        #expect(starts(scenario, variant: .spread)["local:a"] == .some(13 * 60))
    }

    @Test func spread_takesTheEarlierStartOnATie() {
        // A low-load task adds nothing to any stretch; the earliest start wins.
        let fixed = FixedBlock(range: 540..<600, load: .high)
        let scenario = DayScenario(fixed: [fixed], tasks: [ScenarioTask("local:a", 30, .low)])
        #expect(starts(scenario, variant: .spread)["local:a"] == .some(10 * 60 + 10))
    }

    @Test func recoveryStart_isOfferedWhileThePredecessorEndsLessThanTheRecoveryBeforeTheGap() {
        var scenario = DayScenario(fixed: [FixedBlock(range: 540..<600, load: .high)],
                                   tasks: [ScenarioTask("local:a", 60, .high)])
        // The gap starts at 10:10, ten minutes after the block. With a recovery of 12 minutes the stretch only ends after
        // 12 free minutes, so the start 10:15 (rounded up from 10:12) is the one without overrun.
        scenario.rules.recoveryMinutes = 12
        #expect(starts(scenario, variant: .spread)["local:a"] == .some(10 * 60 + 15))
        // With 10 minutes the predecessor does not end less than the recovery before the gap: no second start, and the
        // gap itself already separates the blocks.
        scenario.rules.recoveryMinutes = 10
        #expect(starts(scenario, variant: .spread)["local:a"] == .some(10 * 60 + 10))
    }

    @Test func recoveryStart_isNotUsedByTheDirectVariant() {
        var scenario = DayScenario(fixed: [FixedBlock(range: 540..<600, load: .high)],
                                   tasks: [ScenarioTask("local:a", 60, .high)])
        scenario.rules.recoveryMinutes = 12
        #expect(starts(scenario, variant: .direct)["local:a"] == .some(10 * 60 + 10))
    }

    @Test func remainder_ofAGapStaysOnTheGrid() {
        // 22 minutes do not end on the grid; the next block starts at the next grid point.
        let scenario = DayScenario(tasks: [ScenarioTask("local:a", 22), ScenarioTask("local:b", 30)])
        let result = starts(scenario)
        #expect(result["local:a"] == .some(9 * 60))
        #expect(result["local:b"] == .some(9 * 60 + 25))
    }

    @Test func inversions_countTheLowerRankedTaskThatStartsFirst() {
        // Ranked a (150), b (150), c (30).
        let scenario = DayScenario(tasks: [ScenarioTask("local:a", 150), ScenarioTask("local:b", 150), ScenarioTask("local:c", 30)])
        let solver = DayPlanSolver(request: scenario.request())
        // Order a, b, c: a takes 09:00-11:30, b only fits in the afternoon, c fills 11:30-12:00 and starts before b.
        let inOrder = solver.decode(order: [0, 1, 2], variant: .direct)
        #expect(inOrder.starts == [9 * 60, 13 * 60, 11 * 60 + 30])
        #expect(inOrder.inversions == 1)
        // Order c, a, b: c 09:00, a 09:30-12:00, b 13:00; c starts before a and before b.
        let reordered = solver.decode(order: [2, 0, 1], variant: .direct)
        #expect(reordered.starts == [9 * 60 + 30, 13 * 60, 9 * 60])
        #expect(reordered.inversions == 2)
    }

    @Test func steps_recordTheGapAndTheShorterGapsBefore() {
        // After the event only 09:00-09:50 and then 10:40-12:00 are free: a 60-minute block goes into the second gap.
        let scenario = DayScenario(events: [600..<630], tasks: [ScenarioTask("local:a", 60)])
        let solver = DayPlanSolver(request: scenario.request())
        let plan = solver.decode(order: [0], variant: .direct, recordSteps: true)
        #expect(plan.steps.count == 1)
        #expect(plan.steps[0].start == 10 * 60 + 40)
        #expect(plan.steps[0].gapStart == 10 * 60 + 40)
        #expect(plan.steps[0].earlierGapsAllShorter)
    }

    @Test func identicalCalls_giveIdenticalPlans() {
        let scenario = DayScenario(tasks: [ScenarioTask("local:a", 60, .high), ScenarioTask("local:b", 45, .high),
                                           ScenarioTask("local:c", 30, .low)])
        let solver = DayPlanSolver(request: scenario.request())
        let first = solver.decode(order: [0, 1, 2], variant: .spread)
        for _ in 0..<20 {
            let again = solver.decode(order: [0, 1, 2], variant: .spread)
            #expect(again.starts == first.starts)
            #expect(again.excessQuarterHours == first.excessQuarterHours)
        }
    }
}
