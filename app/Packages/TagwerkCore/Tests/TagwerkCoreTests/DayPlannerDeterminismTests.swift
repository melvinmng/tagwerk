import Foundation
import Testing
@testable import TagwerkCore

/// AT-11 (determinism), AT-23 (end of daylight saving time) and the runtime of the improvement search.
struct DayPlannerDeterminismTests {
    // MARK: AT-11: the same request always gives the same proposal

    @Test func at11_hundredCalls_giveOneProposal() {
        for (name, scenario) in AcceptanceScenarios.all() {
            let request = scenario.request()
            let first = planDay(request)
            for _ in 0..<100 {
                #expect(planDay(request) == first, "\(name)")
            }
        }
    }

    @Test func at11_inputOrder_changesNothing() {
        var generator = SeededGenerator(seed: 11)
        for (name, scenario) in AcceptanceScenarios.all() {
            let expected = planDay(scenario.request())
            for round in 0..<20 {
                var shuffled = scenario
                shuffled.tasks = generator.shuffled(scenario.tasks)
                shuffled.events = generator.shuffled(scenario.events)
                shuffled.fixed = generator.shuffled(scenario.fixed)
                #expect(planDay(shuffled.request()) == expected, "\(name) round \(round)")
            }
        }
    }

    @Test func at11_titles_changeNothing() {
        // Same titles, swapped titles and titles with umlauts: the key decides, never the collation.
        for (name, scenario) in AcceptanceScenarios.all() {
            let expected = planDay(scenario.request())
            var same = scenario
            for index in same.tasks.indices { same.tasks[index].title = "Aufgabe" }
            #expect(planDay(same.request()) == expected, "\(name) same titles")
            var swapped = scenario
            let titles = scenario.tasks.map(\.title).reversed()
            for (index, title) in titles.enumerated() { swapped.tasks[index].title = title }
            #expect(planDay(swapped.request()) == expected, "\(name) swapped titles")
            var umlauts = scenario
            for index in umlauts.tasks.indices { umlauts.tasks[index].title = ["Ärger", "Zebra", "über", "Öl"][index % 4] }
            #expect(planDay(umlauts.request()) == expected, "\(name) umlaut titles")
        }
    }

    @Test func at11_sources_doNotUseTheClockTheLocaleOrRandomness() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/TagwerkCore")
        let files = ["DayPlanner.swift", "DayPlannerRank.swift", "PlanStrain.swift", "DayPlannerRules.swift",
                     "CognitiveLoad.swift", "DayPlanSolver.swift", "DayPlanAssessment.swift", "PlanValidator.swift"]
        let forbidden = ["Date(", "Calendar.current", "Locale", "UUID(", "localizedStandardCompare", ".random", "Random"]
        for file in files {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            for word in forbidden {
                #expect(!text.contains(word), "\(file) contains \(word)")
            }
        }
    }

    // MARK: AT-23: end of daylight saving time

    @Test func at23_endOfDaylightSavingTime_blockStandsAtTheWallClockTime() {
        // Sunday 25 October 2026 has 25 hours; 09:00 wall-clock is the 600th elapsed minute.
        var scenario = DayScenario(today: PlanDay(year: 2026, month: 10, day: 24),
                                   planningDay: PlanDay(year: 2026, month: 10, day: 25),
                                   hours: WorkHours(startMinutes: 9 * 60, endMinutes: 13 * 60), lunch: nil,
                                   tasks: [AcceptanceScenarios.task("a", 60, .high, .p2)])
        scenario.now = 0
        let request = scenario.request()
        let proposal = planDay(request)
        #expect(proposal.placements.map(\.start) == [600])
        #expect(proposal.placements.map(\.end) == [660])
        let output = proposal.output(for: request.input)
        #expect(output.blocks.map(\.start) == ["09:00"])
        #expect(validate(.day(output), input: request.input).violations.isEmpty)
    }

    // MARK: Runtime

    @Test func runtime_twentyFiveCandidatesAndTenEvents_staysWithinTheBudget() {
        var generator = SeededGenerator(seed: 25)
        let loads: [CognitiveLoad?] = [.high, .medium, .low, nil]
        var scenario = DayScenario(now: 8 * 60, events: (0..<10).map { index in
            let from = 9 * 60 + index * 50
            return from..<(from + 30)
        }, tasks: (0..<25).map { index in
            ScenarioTask("local:r\(index)", 15 + generator.next(8) * 15, loads[generator.next(4)],
                         priority: [Priority.p1, .p2, .p3, .p4][generator.next(4)])
        })
        scenario.hours = WorkHours(startMinutes: 8 * 60, endMinutes: 20 * 60)
        scenario.lunch = nil
        let request = scenario.request()
        let clock = ContinuousClock()
        var proposal: DayPlanProposal?
        let elapsed = clock.measure { proposal = planDay(request) }
        print("runtime planDay, 25 candidates and 10 events: \(elapsed)")
        #expect(proposal?.searchedEveryOrder == false)
        #expect(elapsed < .seconds(2))
    }
}
