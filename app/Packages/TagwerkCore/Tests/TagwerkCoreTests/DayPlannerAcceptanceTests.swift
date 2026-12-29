import Foundation
import Testing
@testable import TagwerkCore

/// The acceptance tests AT-01 to AT-12 of the implementation plan, in the pure function. The expected values come from the
/// tables of the plan (computed with its reference prototype), not from this code.
struct DayPlannerAcceptanceTests {
    private func expect(_ proposal: DayPlanProposal, blocks: [String], leftOver: [String] = [],
                        excess: Int, inversions: Int, cost: Int,
                        sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(describe(proposal) == blocks, sourceLocation: sourceLocation)
        #expect(proposal.leftOver.map(\.taskKey) == leftOver, sourceLocation: sourceLocation)
        #expect(proposal.cost.excessQuarterHours == excess, sourceLocation: sourceLocation)
        #expect(proposal.cost.inversions == inversions, sourceLocation: sourceLocation)
        #expect(proposal.cost.total == cost, sourceLocation: sourceLocation)
    }

    private func plan(_ scenario: DayScenario) -> DayPlanProposal { planDay(scenario.request()) }

    @Test func at01_focusBlocks() {
        expect(plan(AcceptanceScenarios.at01()),
               blocks: ["09:00-10:00 local:a", "10:00-10:30 local:c", "10:30-11:30 local:b", "11:30-12:00 local:e",
                        "13:00-14:30 local:d"],
               excess: 0, inversions: 2, cost: 2)
    }

    @Test func at01b_varietyOff_keepsTheRankOrder() {
        expect(plan(AcceptanceScenarios.at01(variety: .off)),
               blocks: ["09:00-10:00 local:a", "10:00-11:00 local:b", "11:00-11:30 local:c", "11:30-12:00 local:e",
                        "13:00-14:30 local:d"],
               excess: 2, inversions: 1, cost: 1)
    }

    @Test func at02_tightDeadline_beatsPriority() {
        expect(plan(AcceptanceScenarios.at02()),
               blocks: ["10:40-11:40 local:a", "11:40-11:55 local:c", "13:00-14:00 local:b"],
               excess: 0, inversions: 1, cost: 1)
    }

    @Test func at02b_unreachableDeadline_isNotPlacedAfterTheDeadline() {
        expect(plan(AcceptanceScenarios.at02(eventEnd: 660)),
               blocks: ["11:10-11:25 local:c", "13:00-14:00 local:b"], leftOver: ["local:a"],
               excess: 0, inversions: 1, cost: 1)
    }

    @Test func at03_lockedEvents_areNeverTouched() {
        let proposal = plan(AcceptanceScenarios.at03())
        expect(proposal,
               blocks: ["09:00-09:30 local:c", "13:00-14:30 local:b", "16:40-17:40 local:a"],
               excess: 0, inversions: 3, cost: 3)
        // No block touches an event or its buffer: 10:00-11:30 and 15:30-16:30, buffer 10 minutes.
        for placement in proposal.placements {
            #expect(!(placement.start < 700 && placement.end > 590))
            #expect(!(placement.start < 1000 && placement.end > 920))
        }
    }

    @Test func at04_overflow_prefersTheHigherRank() {
        let proposal = plan(AcceptanceScenarios.at04())
        expect(proposal, blocks: ["15:00-15:45 local:a", "17:10-17:55 local:b"], leftOver: ["local:c", "local:d"],
               excess: 0, inversions: 0, cost: 0)
        #expect(proposal.leftOverMinutes == 90)
    }

    @Test func at05_unratedLoad_planesByRankWhateverTheVariety() {
        for variety in Variety.allCases {
            expect(plan(AcceptanceScenarios.at05(variety: variety)),
                   blocks: ["09:00-09:30 local:a", "09:30-10:30 local:b", "10:30-11:00 local:c"],
                   excess: 0, inversions: 0, cost: 0)
        }
    }

    @Test func at05b_unrated_doesNotRelieve() {
        expect(plan(AcceptanceScenarios.at05b()),
               blocks: ["09:00-10:00 local:a", "10:00-10:30 local:b", "10:30-11:00 local:d", "11:00-12:00 local:c"],
               excess: 0, inversions: 1, cost: 1)
    }

    @Test func at06_tie_isDecidedByTheKey() {
        expect(plan(AcceptanceScenarios.at06()),
               blocks: ["09:00-10:00 local:1", "10:00-10:30 local:3", "10:30-11:30 local:2"],
               excess: 0, inversions: 1, cost: 1)
    }

    @Test func at06b_threeEqualTasks_followTheirKeys() {
        let scenario = AcceptanceScenarios.at06b()
        let expected = ["09:00-09:30 local:1", "09:30-10:00 local:2", "10:00-10:30 local:3"]
        expect(plan(scenario), blocks: expected, excess: 0, inversions: 0, cost: 0)
        // Every order of the input list gives the same plan.
        let tasks = scenario.tasks
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            var shuffled = scenario
            shuffled.tasks = order.map { tasks[$0] }
            #expect(describe(plan(shuffled)) == expected)
        }
    }

    @Test func at07_recovery_leavesTheQuarterHourFree() {
        expect(plan(AcceptanceScenarios.at07()), blocks: ["09:00-10:00 local:a", "10:15-11:15 local:b"],
               excess: 0, inversions: 0, cost: 0)
    }

    @Test func at07a_withinTheFocusLength_needsNoPause() {
        expect(plan(AcceptanceScenarios.at07(minutes: 45)), blocks: ["09:00-09:45 local:a", "09:45-10:30 local:b"],
               excess: 0, inversions: 0, cost: 0)
    }

    @Test func at07b_noOtherGap_keepsBothTasks() {
        expect(plan(AcceptanceScenarios.at07(squeezed: true)), blocks: ["09:00-10:00 local:a", "10:00-11:00 local:b"],
               excess: 2, inversions: 0, cost: 4)
    }

    @Test func at08_existingBlock_staysAndTheNewOnesGoAround() {
        let proposal = plan(AcceptanceScenarios.at08())
        expect(proposal, blocks: ["10:40-11:10 local:b", "13:00-14:00 local:a"], excess: 0, inversions: 1, cost: 1)
    }

    @Test func at09_light_acceptsOneOverrunQuarterHour() {
        expect(plan(AcceptanceScenarios.at09(variety: .light)),
               blocks: ["09:00-10:00 local:a", "10:00-10:45 local:b", "10:45-11:15 local:c", "11:15-11:45 local:d",
                        "13:00-13:30 local:e"],
               excess: 1, inversions: 0, cost: 2)
    }

    @Test func at09_strong_reordersToAvoidIt() {
        expect(plan(AcceptanceScenarios.at09(variety: .strong)),
               blocks: ["09:00-10:00 local:a", "10:00-10:30 local:e", "10:30-11:15 local:b", "11:15-11:45 local:c",
                        "13:00-13:30 local:d"],
               excess: 0, inversions: 3, cost: 3)
    }

    @Test func at10_movementUsesTheFirstRemainingGapAfterAllTasks() {
        var scenario = DayScenario(tasks: [
            AcceptanceScenarios.task("a", 90, .high, .p2), AcceptanceScenarios.task("b", 60, .high, .p2),
            AcceptanceScenarios.task("c", 60, .medium, .p3),
        ])
        scenario.rules.movement.isEnabled = true
        let proposal = plan(scenario)
        expect(proposal, blocks: ["09:00-10:30 local:a", "13:00-14:00 local:b", "14:00-15:00 local:c",
                                  "15:00-15:30 tagwerk://recovery/2026-11-18"], excess: 0, inversions: 0, cost: 0)
        #expect(proposal.placements.map(\.reason) == [.firstFit, .alternation, .alternation, .recovery])
        #expect(proposal.warnings.isEmpty)
    }

    @Test func at10b_movementNeverDisplacesTasks() {
        var scenario = AcceptanceScenarios.at04()
        let original = plan(scenario)
        scenario.rules.movement = MovementRule(isEnabled: true, windowEndMinutes: 1080)
        let proposal = plan(scenario)
        #expect(proposal.placements == original.placements)
        #expect(proposal.cost == original.cost)
        #expect(proposal.leftOver == original.leftOver + [DayLeftOver(taskKey: "tagwerk://recovery/2026-11-18",
                                                                     minutes: 30, reason: .recoveryNotPlaced)])
        #expect(proposal.warnings == original.warnings + [.recoveryNotPlaced])
    }

    @Test func movementRespectsWeekdaysGridBufferAndExactWindowEnd() {
        var scenario = DayScenario(events: [900..<932])
        scenario.rules.movement = MovementRule(isEnabled: true, windowEndMinutes: 975, weekdays: [4])
        #expect(describe(plan(scenario)) == ["15:45-16:15 tagwerk://recovery/2026-11-18"])
        scenario.rules.movement.windowEndMinutes -= 1
        #expect(plan(scenario).warnings == [.recoveryNotPlaced])
        scenario.rules.movement.weekdays = [3]
        #expect(plan(scenario) == plan(DayScenario(events: scenario.events)))
    }

    @Test func movementWithNoWeekdaysProducesNoSuggestion() {
        var scenario = DayScenario(events: [])
        let withoutMovement = plan(scenario)
        scenario.rules.movement = MovementRule(isEnabled: true, weekdays: [])
        #expect(plan(scenario) == withoutMovement)
        scenario.rules.movement.weekdays = [4]
        #expect(describe(plan(scenario)).contains { $0.contains("tagwerk://recovery/") })
    }

    @Test func at12_tenTasks_improvementSearch() {
        let proposal = plan(AcceptanceScenarios.at12())
        expect(proposal,
               blocks: ["09:00-09:45 local:t00", "09:45-10:30 local:t01", "10:30-11:15 local:t05", "11:15-12:00 local:t02",
                        "13:00-13:45 local:t03", "13:45-14:30 local:t04", "14:30-15:15 local:t06", "15:15-16:00 local:t07",
                        "16:00-16:45 local:t08", "16:45-17:30 local:t09"],
               excess: 0, inversions: 3, cost: 3)
        #expect(proposal.searchedEveryOrder == false)
    }

    @Test func at12_rankOrderAlone_wouldHaveSixOverrunQuarterHours() {
        // The rank order without the search: the first five (high) tasks in a row, then the low ones.
        let solver = DayPlanSolver(request: AcceptanceScenarios.at12().request())
        let plain = solver.decode(order: Array(solver.candidates.indices), variant: .direct)
        #expect(plain.excessQuarterHours == 6)
        #expect(solver.cost(plain) == 12)
    }

    @Test func at12b_alternatingTasks_keepTheRankOrder() {
        let scenario = AcceptanceScenarios.at12b()
        let proposal = plan(scenario)
        let expected = ["09:00-09:30 local:t00", "09:30-10:00 local:t01", "10:00-10:30 local:t02", "10:30-11:00 local:t03",
                        "11:00-11:30 local:t04", "11:30-12:00 local:t05", "13:00-13:30 local:t06", "13:30-14:00 local:t07",
                        "14:00-14:30 local:t08", "14:30-15:00 local:t09"]
        expect(proposal, blocks: expected, excess: 0, inversions: 0, cost: 0)
        // The lunch break stays free.
        #expect(!proposal.placements.contains { $0.start < 13 * 60 && $0.end > 12 * 60 })
    }

    @Test func at12c_improvementSearch_matchesTheExhaustiveSearchHere() {
        let request = AcceptanceScenarios.at12c().request()
        let improvement = planDay(request)
        let exhaustive = planDay(request, exhaustiveLimit: 8)
        let expected = ["09:00-09:45 local:t0", "09:45-10:30 local:t1", "10:30-11:15 local:t4", "11:15-12:00 local:t2",
                        "13:00-13:45 local:t3", "13:45-14:30 local:t5", "14:30-15:15 local:t6", "15:15-16:00 local:t7"]
        expect(improvement, blocks: expected, excess: 0, inversions: 2, cost: 2)
        expect(exhaustive, blocks: expected, excess: 0, inversions: 2, cost: 2)
        #expect(improvement.searchedEveryOrder == false)
        #expect(exhaustive.searchedEveryOrder)
        // The improvement search can never be better than the exhaustive one (equality is observed here, not guaranteed).
        #expect(exhaustive.cost.total <= improvement.cost.total)
    }

    @Test func noCandidates_giveAnEmptyProposal() {
        let proposal = plan(DayScenario())
        #expect(proposal.placements.isEmpty)
        #expect(proposal.leftOver.isEmpty)
        #expect(proposal.cost.total == 0)
        #expect(proposal.searchedEveryOrder)
    }

    @Test func dayOff_leavesEveryTaskOver() {
        var scenario = DayScenario(tasks: [ScenarioTask("local:a", 30)])
        scenario.hours = nil
        let proposal = plan(scenario)
        #expect(proposal.placements.isEmpty)
        #expect(proposal.leftOver.map(\.taskKey) == ["local:a"])
    }
}
