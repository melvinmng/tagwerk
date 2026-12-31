import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct PatternObservationsTests {
    private let sunday = PlanDay(year: 2026, month: 3, day: 29)
    private var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return result
    }

    @Test func focusClipsToLocalMidnightAndShortDay() throws {
        let monday = sunday.adding(days: 1, calendar: calendar)
        var data = PatternObservations(window: sunday...monday, calendar: calendar, selected: [.focusMinutes])
        data.addWork(DateInterval(start: sunday.startDate(in: calendar).addingTimeInterval(-600),
                                  end: monday.startDate(in: calendar).addingTimeInterval(90)))
        let rows = try data.table(period: .day).rows
        #expect(rows[0].values[.focusMinutes] == 1380)
        #expect(rows[1].values[.focusMinutes] == 1.5)
    }

    @Test func errorsUseMedianAndOnlyVerifiableRatingsCount() throws {
        let now = sunday.startDate(in: calendar)
        var data = PatternObservations(window: sunday...sunday, calendar: calendar,
                                       selected: [.estimationErrorMinutes, .highLoadShare])
        data.addEffort(actual: 5, estimate: 20, at: now)
        data.addEffort(actual: 18, estimate: 10, at: now)
        data.addEffort(actual: 50, estimate: nil, at: now)
        data.addEffort(actual: 50, estimate: 0, at: now)
        data.addRating(.high, recorded: now, completed: now)
        data.addRating(.medium, recorded: now.addingTimeInterval(-1), completed: now)
        data.addRating(.high, recorded: now.addingTimeInterval(1), completed: now)
        let values = try data.table(period: .day).rows[0].values
        #expect(values[.estimationErrorMinutes] == -3.5)
        #expect(values[.highLoadShare] == 0.5)
    }

    @Test func unselectedValuesCannotReachEitherExportAndZeroIsObserved() throws {
        let tomorrow = sunday.adding(days: 1, calendar: calendar)
        var data = PatternObservations(window: sunday...tomorrow, calendar: calendar, selected: [.steps, .sleepMinutes])
        data.add(0, for: .steps, on: sunday)
        data.add(120, for: .sleepMinutes, on: sunday)
        data.add(330, for: .sleepMinutes, on: sunday)
        data.add(98765, for: .waterMilliliters, on: sunday)
        data.add(98765, for: .steps, on: tomorrow.adding(days: 1, calendar: calendar))
        data.addEffort(actual: 98766, estimate: 1, at: sunday.startDate(in: calendar))
        let table = try data.table(period: .day)
        #expect(table.rows[0].values == [.steps: 0, .sleepMinutes: 450])
        #expect(table.rows[1].values.isEmpty)
        #expect(!String(decoding: table.csv(), as: UTF8.self).contains("98765"))
        let json = try #require(JSONSerialization.jsonObject(with: table.json()) as? [[String: Any]])
        #expect(json[0]["waterMilliliters"] is NSNull)
        #expect(json[1]["steps"] is NSNull)
    }

    @Test func missingDayExcludesWholeWeekFromContrast() throws {
        let first = sunday.adding(days: -111, calendar: calendar)
        var data = PatternObservations(window: first...sunday, calendar: calendar, selected: [.waterMilliliters, .eatenKcal])
        for offset in 0..<112 {
            let day = first.adding(days: offset, calendar: calendar)
            data.add(Double(offset), for: .waterMilliliters, on: day)
            if day != sunday { data.add(Double(offset * 2), for: .eatenKcal, on: day) }
        }
        let comparison = try data.table(period: .week).compare(.waterMilliliters, with: .eatenKcal, threshold: 55)
        #expect(comparison.n == 15)
        #expect(comparison.missingDays == [sunday])
        let stats = try comparison.statistics.get()
        #expect(stats.spearman == 1)
        #expect(try stats.contrast.get().interval95.contains(105))
    }
}
