import Foundation
import Testing
@testable import TagwerkCore

/// Reasons, warnings and overflow reasons (design §5.9, §5.10) against the tables of the acceptance tests.
struct DayPlannerReasonTests {
    private func plan(_ scenario: DayScenario) -> DayPlanProposal { planDay(scenario.request()) }

    private func reasons(_ proposal: DayPlanProposal) -> [String: PlacementReason] {
        Dictionary(uniqueKeysWithValues: proposal.placements.map { ($0.taskKey, $0.reason) })
    }

    private func codes(_ proposal: DayPlanProposal) -> [String] { proposal.warnings.map(\.code) }

    @Test func at01_reasons() {
        let result = reasons(plan(AcceptanceScenarios.at01()))
        #expect(result == ["local:a": .firstFit, "local:c": .alternation, "local:b": .alternation, "local:e": .firstFit,
                           "local:d": .firstFit])
        #expect(plan(AcceptanceScenarios.at01()).warnings.isEmpty)
    }

    @Test func at01b_varietyOff_saysNothingAboutTheStretch() {
        // 120 minutes of demanding work in a row, and still no warning.
        let proposal = plan(AcceptanceScenarios.at01(variety: .off))
        #expect(proposal.cost.excessQuarterHours == 2)
        #expect(proposal.warnings.isEmpty)
    }

    @Test func at02_deadlineReason_andTheShorterGapsBefore() {
        let proposal = plan(AcceptanceScenarios.at02())
        let byKey = Dictionary(uniqueKeysWithValues: proposal.placements.map { ($0.taskKey, $0) })
        #expect(byKey["local:a"]?.reason == .deadline)
        #expect(byKey["local:c"]?.reason == .firstFit)
        #expect(byKey["local:b"]?.reason == .firstFit)
        #expect(byKey["local:b"]?.earlierGapsShorterThan == 60)
        #expect(proposal.warnings.isEmpty)
    }

    @Test func at02b_deadlineUnreachable_namesTheLongestStretchBeforeIt() {
        let proposal = plan(AcceptanceScenarios.at02(eventEnd: 660))
        #expect(proposal.leftOver == [DayLeftOver(taskKey: "local:a", minutes: 60,
                                                  reason: .deadlineUnreachable(longestMinutesBeforeDeadline: 50))])
    }

    @Test func at03_madeRoom_andTheShorterGapsBefore() {
        let proposal = plan(AcceptanceScenarios.at03())
        let byKey = Dictionary(uniqueKeysWithValues: proposal.placements.map { ($0.taskKey, $0) })
        #expect(byKey["local:c"]?.reason == .firstFit)
        #expect(byKey["local:b"]?.reason == .firstFit)
        #expect(byKey["local:b"]?.earlierGapsShorterThan == 90)
        #expect(byKey["local:a"]?.reason == .madeRoom)
        #expect(proposal.warnings.isEmpty)
    }

    @Test func at04_overflowReasons() {
        let proposal = plan(AcceptanceScenarios.at04())
        #expect(proposal.leftOver.map { $0.reason.code } == ["takenByHigherRank", "noGapLargeEnough"])
        #expect(proposal.leftOver[1].reason == .noGapLargeEnough(neededMinutes: 60, longestGapMinutes: 50))
        #expect(Set(reasons(proposal).values) == [.firstFit])
    }

    @Test func at05_unrated_warnsOnceWhateverTheVariety() {
        for variety in Variety.allCases {
            let proposal = plan(AcceptanceScenarios.at05(variety: variety))
            #expect(proposal.warnings == [.unratedShare(unrated: 3, total: 3)])
            #expect(Set(reasons(proposal).values) == [.firstFit])
        }
    }

    @Test func at05b_unrated_isNotRelief_andNoUnratedWarningBelowHalf() {
        let proposal = plan(AcceptanceScenarios.at05b())
        let result = reasons(proposal)
        #expect(result["local:d"] == .alternation)
        #expect(result["local:c"] == .alternation)
        #expect(result["local:a"] == .firstFit)
        #expect(result["local:b"] == .firstFit)
        #expect(proposal.warnings.isEmpty)
    }

    @Test func at07_recoveryStart_hasItsOwnReason() {
        let proposal = plan(AcceptanceScenarios.at07())
        #expect(reasons(proposal) == ["local:a": .firstFit, "local:b": .pauseBefore])
        #expect(proposal.warnings.isEmpty)
    }

    @Test func at07a_withinTheFocusLength_hasNoWarning() {
        #expect(plan(AcceptanceScenarios.at07(minutes: 45)).warnings.isEmpty)
    }

    @Test func at07b_noOtherGap_isReportedWithTheCause() {
        let proposal = plan(AcceptanceScenarios.at07(squeezed: true))
        #expect(proposal.warnings == [.strainStretch(taskKeys: ["local:a", "local:b"], startMinute: 540, endMinute: 660,
                                                     loadMinutes: 120, focusMinutes: 90, cause: .noAlternative)])
        #expect(proposal.leftOver.isEmpty)
    }

    @Test func at08_existingBlock_reasons() {
        let proposal = plan(AcceptanceScenarios.at08())
        #expect(reasons(proposal) == ["local:b": .alternation, "local:a": .alternation])
        #expect(proposal.warnings.isEmpty)
    }

    @Test func at09_light_keepsTheRankOrder_andSaysWhy() {
        let proposal = plan(AcceptanceScenarios.at09(variety: .light))
        // The unrated tasks C and D neither end the stretch nor add load: it runs from A to D and carries 105 minutes.
        #expect(proposal.warnings == [.strainStretch(taskKeys: ["local:a", "local:b", "local:c", "local:d"], startMinute: 540,
                                                     endMinute: 705, loadMinutes: 105, focusMinutes: 90, cause: .rankKept)])
    }

    @Test func at09_strong_hasNoWarning() {
        #expect(plan(AcceptanceScenarios.at09(variety: .strong)).warnings.isEmpty)
    }

    @Test func at16_planOfTheMockupDay() {
        // The pure part of AT-16: locked and own event, a deadline, and a task that no longer fits.
        let scenario = DayScenario(events: [600..<630, 960..<1020], tasks: [
            AcceptanceScenarios.task("1", 60, .high, .p1, due: AcceptanceScenarios.today(12)),
            AcceptanceScenarios.task("2", 90, .high, .p2), AcceptanceScenarios.task("3", 60, .high, .p2),
            AcceptanceScenarios.task("4", 30, .low, .p3), AcceptanceScenarios.task("5", 120, .high, .p3),
            AcceptanceScenarios.task("6", 30, nil, .p3),
        ])
        let proposal = plan(scenario)
        #expect(describe(proposal) == ["09:00-09:30 local:4", "10:40-11:40 local:1", "13:00-14:30 local:2",
                                       "14:30-15:30 local:3", "17:10-17:40 local:6"])
        #expect(reasons(proposal)["local:1"] == .deadline)
        #expect(proposal.leftOver == [DayLeftOver(taskKey: "local:5", minutes: 120,
                                                  reason: .takenByHigherRank(neededMinutes: 120, longestRemainingGapMinutes: 20))])
        #expect(proposal.warnings == [.strainStretch(taskKeys: ["local:2", "local:3"], startMinute: 780, endMinute: 930,
                                                     loadMinutes: 150, focusMinutes: 90, cause: .noAlternative)])
        #expect(proposal.cost.excessQuarterHours == 4)
        #expect(proposal.cost.inversions == 3)
        #expect(proposal.cost.total == 11)
    }

    @Test func eightCandidates_giveTheCauseNotExhaustive() {
        // Eight demanding tasks of an hour fill the day; stretches over 90 minutes cannot be avoided, and the improvement
        // search cannot prove that.
        let tasks = (0..<8).map { AcceptanceScenarios.task("t\($0)", 60, .high, .p2) }
        let proposal = plan(DayScenario(tasks: tasks))
        let stretches = proposal.warnings.compactMap { warning -> StrainCause? in
            if case .strainStretch(_, _, _, _, _, let cause) = warning { return cause }
            return nil
        }
        #expect(!stretches.isEmpty)
        #expect(stretches.allSatisfy { $0 == .notExhaustive })
    }

    @Test func unratedShare_startsAtHalf() {
        let two = DayScenario(tasks: [ScenarioTask("local:a", 30), ScenarioTask("local:b", 30),
                                      ScenarioTask("local:c", 30, .low), ScenarioTask("local:d", 30, .low)])
        #expect(plan(two).warnings == [.unratedShare(unrated: 2, total: 4)])
        let one = DayScenario(tasks: [ScenarioTask("local:a", 30), ScenarioTask("local:b", 30, .low), ScenarioTask("local:c", 30, .low)])
        #expect(plan(one).warnings.isEmpty)
    }

    @Test func singleLongBlock_isALongBlockWarning() {
        let proposal = plan(DayScenario(tasks: [ScenarioTask("local:a", 120, .high)]))
        #expect(proposal.warnings == [.longBlock(taskKey: "local:a", loadMinutes: 120, focusMinutes: 90)])
        // A medium block counts half: 120 minutes are 60 of load.
        #expect(plan(DayScenario(tasks: [ScenarioTask("local:a", 120, .medium)])).warnings.isEmpty)
    }

    @Test func stretchOfTheExistingBlocksAlone_isNotWarnedAbout() {
        let scenario = DayScenario(fixed: [FixedBlock(range: 540..<660, load: .high)],
                                   tasks: [ScenarioTask("local:a", 30, .low)])
        #expect(plan(scenario).warnings.isEmpty)
    }
}
