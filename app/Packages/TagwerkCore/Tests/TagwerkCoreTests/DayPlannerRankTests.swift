import Foundation
import Testing
@testable import TagwerkCore

struct DayPlannerRankTests {
    private func ranked(_ scenario: DayScenario) -> [DayPlanCandidate] {
        DayPlannerRank.candidates(input: scenario.planInput(), loads: scenario.loadContext().taskLoads)
    }

    private func keys(_ scenario: DayScenario) -> [String] { ranked(scenario).map(\.key) }

    private let today = DayScenario.wednesday
    private func due(_ day: Int, _ hour: Int? = nil, _ minute: Int? = nil) -> DueDate {
        DueDate(year: 2026, month: 11, day: day, hour: hour, minute: minute)
    }

    @Test func deadlineWithTime_comesFirst_beforeBetterPriority() {
        let scenario = DayScenario(tasks: [
            ScenarioTask("local:a", 60, .high, priority: .p1),
            ScenarioTask("local:b", 60, .high, priority: .p3, due: due(18, 12, 0)),
        ])
        let result = ranked(scenario)
        #expect(result.map(\.key) == ["local:b", "local:a"])
        #expect(result[0].rankClass == .timedDeadline)
        #expect(result[0].limit == 12 * 60)
    }

    @Test func earlierDeadline_comesBeforeLaterDeadline() {
        let scenario = DayScenario(tasks: [
            ScenarioTask("local:a", 30, priority: .p1, due: due(18, 16, 0)),
            ScenarioTask("local:b", 30, priority: .p5, due: due(18, 11, 30)),
        ])
        #expect(keys(scenario) == ["local:b", "local:a"])
    }

    @Test func overdue_beforeDueToday_beforeTheRest() {
        let scenario = DayScenario(tasks: [
            ScenarioTask("local:rest", 30, priority: .p1),
            ScenarioTask("local:today", 30, priority: .p3, due: due(18)),
            ScenarioTask("local:late", 30, priority: .p5, due: due(16)),
        ])
        let result = ranked(scenario)
        #expect(result.map(\.key) == ["local:late", "local:today", "local:rest"])
        #expect(result.map(\.rankClass) == [.overdue, .dueToday, .other])
    }

    @Test func passedDeadline_isNotAClassZeroTask() {
        // Due today at 08:00, now is 08:30: the time has passed, the task is simply due today and has no limit.
        let scenario = DayScenario(tasks: [
            ScenarioTask("local:a", 30, priority: .p2, due: due(18, 8, 0)),
            ScenarioTask("local:b", 30, priority: .p2, due: due(18, 17, 0)),
        ])
        let result = ranked(scenario)
        #expect(result.map(\.key) == ["local:b", "local:a"])
        #expect(result[0].rankClass == .timedDeadline)
        #expect(result[1].rankClass == .dueToday)
        #expect(result[1].limit == nil)
    }

    @Test func latestStartReached_countsAsDueToday() {
        let scenario = DayScenario(tasks: [
            ScenarioTask("local:a", 30, priority: .p1),
            ScenarioTask("local:b", 30, priority: .p4, latestStart: today),
        ])
        let result = ranked(scenario)
        #expect(result.map(\.key) == ["local:b", "local:a"])
        #expect(result[0].rankClass == .dueToday)
    }

    @Test func priority_decidesWithinAClass_andNoPriorityComesLast() {
        let scenario = DayScenario(tasks: [
            ScenarioTask("local:none", 30),
            ScenarioTask("local:p4", 30, priority: .p4),
            ScenarioTask("local:p2", 30, priority: .p2),
        ])
        #expect(keys(scenario) == ["local:p2", "local:p4", "local:none"])
    }

    @Test func dueDay_breaksTiesOfPriority_andNoDueDateComesLast() {
        let scenario = DayScenario(tasks: [
            ScenarioTask("local:none", 30, priority: .p2),
            ScenarioTask("local:far", 30, priority: .p2, due: due(25)),
            ScenarioTask("local:near", 30, priority: .p2, due: due(20)),
        ])
        #expect(keys(scenario) == ["local:near", "local:far", "local:none"])
    }

    @Test func key_decidesLast_byteByByte() {
        let scenario = DayScenario(tasks: [
            ScenarioTask("local:a", 30, priority: .p2),
            ScenarioTask("local:2", 30, priority: .p2),
            ScenarioTask("local:10", 30, priority: .p2),
            ScenarioTask("local:Z", 30, priority: .p2),
        ])
        // "1" < "2" < "Z" < "a" as bytes, so local:10 comes before local:2.
        #expect(keys(scenario) == ["local:10", "local:2", "local:Z", "local:a"])
    }

    @Test func title_hasNoInfluence() {
        let plain = DayScenario(tasks: [
            ScenarioTask("local:1", 30, priority: .p2, title: "Äpfel"),
            ScenarioTask("local:2", 30, priority: .p2, title: "apfel"),
            ScenarioTask("local:3", 30, priority: .p2, title: "Zebra"),
        ])
        var swapped = plain
        swapped.tasks[0].title = "Zebra"
        swapped.tasks[2].title = "Äpfel"
        #expect(keys(plain) == ["local:1", "local:2", "local:3"])
        #expect(keys(swapped) == ["local:1", "local:2", "local:3"])
    }

    @Test func inputOrder_hasNoInfluence() {
        let tasks = [
            ScenarioTask("local:c", 30, priority: .p3),
            ScenarioTask("local:a", 30, priority: .p1, due: due(18, 15, 0)),
            ScenarioTask("local:b", 30, priority: .p2, due: due(17)),
            ScenarioTask("local:d", 30),
        ]
        let expected = keys(DayScenario(tasks: tasks))
        #expect(keys(DayScenario(tasks: Array(tasks.reversed()))) == expected)
        #expect(keys(DayScenario(tasks: [tasks[2], tasks[0], tasks[3], tasks[1]])) == expected)
    }

    @Test func deadlineOnALaterDay_isNoLimitToday() {
        let scenario = DayScenario(tasks: [ScenarioTask("local:a", 30, priority: .p2, due: due(19, 10, 0))])
        let result = ranked(scenario)
        #expect(result[0].rankClass == .other)
        #expect(result[0].limit == nil)
        #expect(result[0].limitIsUnreachable == false)
    }

    @Test func anchorDeadline_actsLikeADueTime() {
        let scenario = DayScenario(tasks: [
            ScenarioTask("local:a", 30, priority: .p1),
            ScenarioTask("local:b", 30, priority: .p4, anchor: due(18, 15, 0)),
        ])
        let result = ranked(scenario)
        #expect(result.map(\.key) == ["local:b", "local:a"])
        #expect(result[0].limit == 15 * 60)
    }

    @Test func limitBeforeThePlanningDay_isUnreachable() {
        // Planning tomorrow: a task due today at 12:00 (it is 08:30) cannot be met on tomorrow's blocks.
        var scenario = DayScenario(tasks: [ScenarioTask("local:a", 30, priority: .p2, due: due(18, 12, 0))])
        scenario.planningDay = PlanDay(year: 2026, month: 11, day: 19)
        let result = ranked(scenario)
        #expect(result[0].limitIsUnreachable)
        #expect(result[0].limit == nil)
    }

    @Test func blockMinutes_followTheDailyShareAndTheRest() {
        let scenario = DayScenario(tasks: [
            ScenarioTask("local:short", 5),
            ScenarioTask("local:long", 240, sessionMinutes: 90),
            ScenarioTask("local:plain", 45),
        ])
        let byKey = Dictionary(uniqueKeysWithValues: ranked(scenario).map { ($0.key, $0.minutes) })
        #expect(byKey["local:short"] == 15)
        #expect(byKey["local:long"] == 90)
        #expect(byKey["local:plain"] == 45)
    }

    @Test func load_comesFromTheLoadMap() {
        let scenario = DayScenario(tasks: [
            ScenarioTask("local:a", 30, .high),
            ScenarioTask("local:b", 30),
        ])
        let result = ranked(scenario)
        #expect(result.first { $0.key == "local:a" }?.load == .high)
        #expect(result.first { $0.key == "local:b" }?.load == nil)
    }

    @Test func noDay_orWrongScope_givesNoCandidates() {
        var input = DayScenario(tasks: [ScenarioTask("local:a", 30)]).planInput()
        input.scope = .week
        #expect(DayPlannerRank.candidates(input: input, loads: [:]).isEmpty)
        input.scope = .day
        input.days = []
        #expect(DayPlannerRank.candidates(input: input, loads: [:]).isEmpty)
    }
}
