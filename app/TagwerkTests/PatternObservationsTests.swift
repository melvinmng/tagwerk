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

    @Test func overlappingTimersExportOnlyElapsedTimeInBedAndLeaveMissingDaysOpen() throws {
        let day = sunday.adding(days: 1, calendar: calendar)
        let next = day.adding(days: 1, calendar: calendar)
        let midnight = day.startDate(in: calendar)
        func timer(_ start: Double, _ end: Double) -> Night {
            Night(start: midnight.addingTimeInterval(start * 3600), end: midnight.addingTimeInterval(end * 3600), snores: nil)
        }
        let nights = [timer(-2, 6), timer(-1, 7), timer(9, 9), timer(24, 31)]
        let now = next.startDate(in: calendar)
        var data = PatternObservations(window: sunday...next, calendar: calendar, selected: [.inBedMinutes, .steps])
        data.addTimers(nights, now: now)
        data.add(0, for: .steps, on: day)
        let table = try data.table(period: .day)
        #expect(table.rows[1].values == [.inBedMinutes: 540, .steps: 0])
        #expect(table.missingDays(for: .inBedMinutes) == [sunday, next])
        #expect(try table.compare(.inBedMinutes, with: .steps, threshold: 420).n == 1)
        let csv = String(decoding: table.csv(), as: UTF8.self)
        #expect(csv.contains("lastDay,inBedMinutes,steps"))
        #expect(csv.contains(",540.0,0.0,"))
        let json = try #require(JSONSerialization.jsonObject(with: table.json()) as? [[String: Any]])
        #expect(json[0]["inBedMinutes"] is NSNull)
        #expect(json[1]["inBedMinutes"] as? Double == 540)
        #expect(json[1]["sleepMinutes"] == nil)
        #expect(json[2]["inBedMinutes"] is NSNull)
    }

    @Test func reportIncludesNeighboringCalendarDaysAcrossClockChange() throws {
        let start = sunday.startDate(in: calendar)
        let end = sunday.adding(days: 1, calendar: calendar).startDate(in: calendar)
        let interval = DateInterval(start: start, end: end)
        let query = try #require(SleepWeek.queryInterval(for: interval, calendar: calendar))
        #expect(query.duration == 71 * 3600)
        let nights = [
            Night(start: start.addingTimeInterval(-7200), end: start.addingTimeInterval(-300), snores: nil),
            Night(start: start.addingTimeInterval(-1800), end: start.addingTimeInterval(3600), snores: nil),
            Night(start: end.addingTimeInterval(-3600), end: end.addingTimeInterval(-300), snores: nil),
            Night(start: end.addingTimeInterval(-1800), end: end, snores: nil)
        ]
        var data = PatternObservations(window: sunday...sunday, calendar: calendar, selected: [.inBedMinutes, .steps])
        data.addTimers(nights.filter { (query.start..<query.end).contains($0.end) }, now: end)
        let table = try data.table(period: .day)
        #expect(table.rows[0].values == [.inBedMinutes: 180])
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
        var data = PatternObservations(window: sunday...tomorrow, calendar: calendar, selected: [.steps, .inBedMinutes])
        data.add(0, for: .steps, on: sunday)
        data.add(120, for: .inBedMinutes, on: sunday)
        data.add(330, for: .inBedMinutes, on: sunday)
        data.add(98765, for: .waterMilliliters, on: sunday)
        data.add(98765, for: .steps, on: tomorrow.adding(days: 1, calendar: calendar))
        data.addEffort(actual: 98766, estimate: 1, at: sunday.startDate(in: calendar))
        let table = try data.table(period: .day)
        #expect(table.rows[0].values == [.steps: 0, .inBedMinutes: 450])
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
