import Foundation
import Testing
@testable import TagwerkCore

struct SignalTableTests {
    private func day(_ number: Int) -> PlanDay {
        PlanDay(year: 2026, month: 1, day: number)
    }

    private func comparison(_ x: [Double], _ y: [Double], threshold: Double = 0) throws -> SignalComparison {
        let observations = Dictionary(uniqueKeysWithValues: x.indices.map {
            (day($0 + 1), [DailySignal.sleepMinutes: x[$0], .focusMinutes: y[$0]])
        })
        return try SignalTable(window: day(1)...day(x.count), observations: observations)
            .compare(.sleepMinutes, with: .focusMinutes, threshold: threshold)
    }

    @Test func weeklyStartCannotCrossIntoThePreviousEra() throws {
        let first = PlanDay(year: 1, month: 1, day: 1)
        let daily = try SignalTable(window: first...first, observations: [:])
        #expect(daily.rows.first?.start == first)
        #expect(throws: SignalTable.InputError.invalidDay(first)) {
            try SignalTable(window: first...first, observations: [:], period: .week)
        }
    }

    @Test func bothSignalsUseMidranksForDifferentTieGroups() throws {
        let pair = try comparison([1, 1, 2, 2, 3, 3, 4, 4], [1, 2, 2, 4, 3, 1, 4, 4])
        let stats = try pair.statistics.get()
        // Centered midranks have cross product 23 and sums of squares 40 and 39.
        #expect(abs(stats.spearman - 23 / (40.0 * 39).squareRoot()) < 1e-12)
    }

    @Test func medianBoundsSurviveUnderflowOfTheFirstBinomialMass() throws {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .gmt
        let first = day(1)
        var input: [PlanDay: [DailySignal: Double]] = [:]
        for index in 0..<2400 {
            let date = first.adding(days: index, calendar: calendar)
            input[date] = [.steps: Double(index), .focusMinutes: Double(index)]
        }
        let last = first.adding(days: 2399, calendar: calendar)
        let table = try SignalTable(window: first...last, observations: input)
        let pair = try table.compare(.steps, with: .focusMinutes, threshold: 1199)
        let contrast = try pair.statistics.get().contrast.get()
        // For Binomial(1200, 0.5), the CDF crosses 0.0125 between 560 and 561.
        #expect(contrast.medianDifference == 1200)
        #expect(contrast.interval95 == 1121...1279)
    }

    @Test func tiedRanksAndInterpolatedQuartiles() throws {
        let result = try comparison([1, 1, 2, 2, 3, 3, 4, 4], [1, 2, 3, 4, 5, 6, 7, 100000], threshold: 2)
        let stats = try result.statistics.get()
        // Centered midranks (-3,-3,-1,-1,1,1,3,3) have sum of squares 40 and cross product 40.
        #expect(abs(stats.spearman - (40.0 / 42.0).squareRoot()) < 1e-12)
        #expect(stats.predictor.median == 2.5)
        #expect(stats.outcome.q1 == 2.75)
        #expect(stats.outcome.median == 4.5)
        #expect(stats.outcome.q3 == 6.25)
        #expect(stats.outcome.iqr == 3.5)
        #expect(result.atOrBelowCount == 4)
        #expect(throws: SignalComparison.Unavailable.insufficientGroupSize) { try stats.contrast.get() }
    }

    @Test func completePairsExcludeUnmatchedExtremesAndKeepZero() throws {
        var input: [PlanDay: [DailySignal: Double]] = [:]
        for i in 2...8 { input[day(i)] = [.steps: Double(i - 2), .waterMilliliters: Double(8 - i)] }
        input[day(9)] = [.steps: 99999]
        input[day(10)] = [.waterMilliliters: 99999]
        let table = try SignalTable(window: day(1)...day(11), observations: input)
        let pair = try table.compare(.steps, with: .waterMilliliters, threshold: 3)
        #expect(pair.n == 7)
        #expect(pair.missingDays == [day(1), day(9), day(10), day(11)])
        #expect(pair.excludedPeriods == pair.missingDays)
        #expect(table.missingDays(for: .steps) == [day(1), day(10), day(11)])
        let stats = try pair.statistics.get()
        #expect(stats.spearman == -1)
        #expect(stats.predictor.median == 3)
        #expect(stats.outcome.median == 3)
    }

    @Test func smallAndConstantSamplesSuppressStatistics() throws {
        let varying = (1...7).map(Double.init)
        let constant = Array(repeating: 3.0, count: 7)
        let six = Array(varying.prefix(6))
        #expect(throws: SignalComparison.Unavailable.insufficientPairs) { try comparison(six, six).statistics.get() }
        #expect(throws: SignalComparison.Unavailable.constantPredictor) {
            try comparison(constant, varying).statistics.get()
        }
        #expect(throws: SignalComparison.Unavailable.constantOutcome) {
            try comparison(varying, constant).statistics.get()
        }
    }

    @Test func differenceAndSimultaneousMedianBounds() throws {
        let values = (1...14).map(Double.init)
        let stats = try comparison(values, values, threshold: 7).statistics.get()
        #expect(stats.spearman == 1)
        let contrast = try stats.contrast.get()
        #expect(contrast.medianDifference == 7)
        #expect(contrast.interval95 == 1...13)
        let uneven = try comparison(values, values, threshold: 6).statistics.get()
        #expect(throws: SignalComparison.Unavailable.insufficientGroupSize) { try uneven.contrast.get() }

        // n=10: (1+10)/1024 <= 0.0125 but (1+10+45)/1024 > 0.0125. Drop one at each end.
        let longer = (1...20).map(Double.init)
        let descending = try comparison(longer, longer.reversed(), threshold: 10).statistics.get().contrast.get()
        #expect(descending.medianDifference == -10)
        #expect(descending.interval95 == -17 ... -3)
    }

    @Test func weeklyCellsRespectBoundaryWeeksAndPerSignalGaps() throws {
        var input: [PlanDay: [DailySignal: Double]] = [:]
        for i in 4...19 { input[day(i)] = [.steps: Double(i), .manualHabitCount: 0] }
        input[day(8)]?[.steps] = 90000
        input[day(13)]?[.manualHabitCount] = nil
        let table = try SignalTable(window: day(4)...day(19), observations: input, period: .week)
        let monday = PlanDay(year: 2025, month: 12, day: 29)
        #expect(table.rows.map(\.start) == [monday, day(5), day(12), day(19)])
        #expect(table.rows[0].days == day(4)...day(4))
        #expect(table.rows[1].values[.steps] == 9)
        #expect(table.rows[2].values[.steps] == 15)
        #expect(table.rows[2].values[.manualHabitCount] == nil)
        let pair = try table.compare(.steps, with: .manualHabitCount, threshold: 10)
        #expect(pair.n == 1)
        #expect(pair.missingDays == [day(13)])
        #expect(pair.excludedPeriods == [monday, day(12), day(19)])
    }

    @Test func weeklyComparisonCountsWeeksAcrossLeapDay() throws {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .gmt
        let monday = PlanDay(year: 2024, month: 2, day: 5)
        let sunday = PlanDay(year: 2024, month: 3, day: 24)
        var input: [PlanDay: [DailySignal: Double]] = [:]
        for offset in 0..<49 {
            let date = monday.adding(days: offset, calendar: calendar)
            input[date] = [.sleepMinutes: 400 + Double(offset), .focusMinutes: 100 - Double(offset)]
        }
        let table = try SignalTable(window: monday...sunday, observations: input, period: .week)
        let result = try table.compare(.sleepMinutes, with: .focusMinutes, threshold: 424)
        #expect(result.n == 7)
        #expect(result.atOrBelowCount == 4)
        #expect(result.missingDays.isEmpty)
        #expect(result.excludedPeriods.isEmpty)
        let stats = try result.statistics.get()
        #expect(stats.spearman == -1)
        #expect(stats.predictor.median == 424)
        #expect(stats.outcome.iqr == 21)
        #expect(String(decoding: table.csv(), as: UTF8.self).contains("week,2024-02-26,2024-02-26,2024-03-03,424.0"))
    }

    @Test func invalidInputsAreRejected() throws {
        for value in [Double.nan, .infinity, -1, 0.5] {
            #expect(throws: SignalTable.InputError.invalidValue(day(1), .steps)) {
                try SignalTable(window: day(1)...day(2), observations: [day(1): [.steps: value]])
            }
        }
        #expect(throws: SignalTable.InputError.invalidDay(day(32))) {
            try SignalTable(window: day(1)...day(32), observations: [:])
        }
        #expect(throws: SignalTable.InputError.outsideWindow(day(3))) {
            try SignalTable(window: day(1)...day(2), observations: [day(3): [:]])
        }
        let empty = try SignalTable(window: day(1)...day(1), observations: [:])
        #expect(throws: SignalTable.ComparisonError.sameSignal) { try empty.compare(.steps, with: .steps, threshold: 0) }
        #expect(throws: SignalTable.ComparisonError.nonFiniteThreshold) {
            try empty.compare(.steps, with: .focusMinutes, threshold: .nan)
        }
    }

    @Test func exportUsesOnlyFixedFieldsAndChronologicalRows() throws {
        let first: [DailySignal: Double] = [.estimationErrorMinutes: -3.5, .highLoadShare: 0.25, .steps: -0.0]
        let last: [DailySignal: Double] = [.eatenKcal: 1250]
        let a = try SignalTable(window: day(1)...day(3), observations: [day(3): last, day(1): first])
        let b = try SignalTable(window: day(1)...day(3), observations: [day(1): first, day(3): last])
        let header = "period,start,firstDay,lastDay,sleepMinutes,steps,eatenKcal,waterMilliliters,focusMinutes,"
            + "estimationErrorMinutes,highLoadShare,manualHabitCount"
        let expected = [header, "day,2026-01-01,2026-01-01,2026-01-01,,0.0,,,,-3.5,0.25,",
                        "day,2026-01-02,2026-01-02,2026-01-02,,,,,,,,",
                        "day,2026-01-03,2026-01-03,2026-01-03,,,1250.0,,,,,", ""].joined(separator: "\r\n")
        #expect(a.csv() == Data(expected.utf8))
        #expect(a.csv() == b.csv())
        let json = try a.json()
        #expect(try json == b.json())
        #expect(String(data: json, encoding: .utf8) != nil)
        let rows = try #require(JSONSerialization.jsonObject(with: json) as? [[String: Any]])
        #expect(rows.count == 3)
        #expect(Set(rows[0].keys) == Set(header.components(separatedBy: ",")))
        #expect(rows[0]["estimationErrorMinutes"] as? Double == -3.5)
        #expect(rows[1]["steps"] is NSNull)
        #expect(rows[2]["start"] as? String == "2026-01-03")
    }
}
