import Foundation
import TagwerkCore
import Testing

struct DeadlineWorkHistoryTests {
    private let day = PlanDay(year: 2026, month: 11, day: 18)
    private let first = TaskID(source: .local, rawValue: "shared")
    private let second = TaskID(source: .reminders, rawValue: "shared")
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func event(_ key: String, _ interval: Range<Int>) -> CalendarEvent {
        CalendarEvent(id: key, externalID: nil, calendarID: "test", title: "Same",
                      start: day.date(wallMinutes: interval.lowerBound, calendar: calendar),
                      end: day.date(wallMinutes: interval.upperBound, calendar: calendar), isAllDay: false,
                      url: nil, isBusy: true, version: "1")
    }

    @Test func runningBlockIsSplitAtTheSameMinuteAsCalendarCapacity() {
        let start = day.startDate(in: calendar)
        let now = day.date(wallMinutes: 600, calendar: calendar).addingTimeInterval(35)
        let events = [event("one", 540..<660), event("copy", 570..<630)]
        let links = ["one": first, "copy": first]
        let history = DeadlineWorkHistory(from: start, until: now, blocks: events, links: links)
        let input = DeadlineDayInput(day: day, calendar: calendar, schedule: .standard, events: events, links: links)
        let future = input.netCapacity(asOf: now, calendar: calendar)
        #expect(history.workedMinutes(for: first, since: start) == 60)
        #expect(history.workedMinutes(for: first, since: day.date(wallMinutes: 585, calendar: calendar)) == 15)
        #expect(history.workedMinutes(for: first, since: now) == 0)
        #expect(future.creditedMinutes(for: first) == 60)
        #expect(future.freeMinutes == 420)
    }

    @Test func conflictsAndNonWorkAreNotCreditedToEitherTask() {
        var cancelled = event("cancelled", 540..<660)
        cancelled.isCancelled = true
        var allDay = event("day", 0..<1440)
        allDay.isAllDay = true
        let now = day.date(wallMinutes: 720, calendar: calendar)
        let start = day.date(wallMinutes: 540, calendar: calendar)
        let history = DeadlineWorkHistory(from: start, until: now,
                                          blocks: [event("one", 510..<600), event("two", 570..<615),
                                                   event("later", 750..<780), event("unlinked", 660..<690), cancelled, allDay],
                                          links: ["one": first, "two": second, "cancelled": first, "day": second, "later": first])
        #expect(history.workedMinutes(for: first, since: .distantPast) == 30)
        #expect(history.workedMinutes(for: second, since: .distantPast) == 15)
    }

    @Test func earlierWeeklyOccurrencesEndTheirSessionEvenOutsideTheRead() {
        let monday = day.adding(days: -2, calendar: calendar)
        let friday = day.adding(days: 2, calendar: calendar)
        let recurrence = Recurrence(rule: .weekly(interval: 1, weekdays: [2, 4, 6]), start: monday, end: nil, count: nil)
        let sessions = deadlineSessionStarts(for: recurrence, days: [day, friday], calendar: calendar)
        #expect(sessions[day] == monday.adding(days: 1, calendar: calendar))
        #expect(sessions[friday] == day.adding(days: 1, calendar: calendar))
        #expect(deadlineSessionStarts(for: recurrence, days: [friday], calendar: calendar)[friday] == sessions[friday])
    }

    @Test func advancedSeriesKeepsThePreviousBoundaryButANewSeriesAllowsPreparation() throws {
        let monday = day.adding(days: -2, calendar: calendar)
        let rule = Recurrence(rule: .weekly(interval: 1, weekdays: [2, 4]), start: monday, end: nil, count: 2)
        let due = DueDate(year: monday.year, month: monday.month, day: monday.day, hour: 16)
        let advanced = try #require(advancedSeries(due: due, recurrence: rule, calendar: calendar))
        let fresh = deadlineSessionStarts(for: advanced.recurrence, days: [day], calendar: calendar)
        let continued = deadlineSessionStarts(for: advanced.recurrence, days: [day], calendar: calendar, previousOccurrence: monday)
        #expect(fresh[day] == day.adding(days: -6, calendar: calendar))
        #expect(continued[day] == day.adding(days: -1, calendar: calendar))
    }

    @Test func arbitraryIntervalUsesTheForecastCreditsAndChecksCoverageFromItsOwnStart() throws {
        let now = day.startDate(in: calendar)
        let tomorrow = day.adding(days: 1, calendar: calendar)
        let friday = day.adding(days: 2, calendar: calendar)
        let empty = DeadlineDayInput(day: day, calendar: calendar, schedule: .standard)
        var preparation = event("prep", 540..<600)
        preparation.start = tomorrow.date(wallMinutes: 540, calendar: calendar)
        preparation.end = tomorrow.date(wallMinutes: 600, calendar: calendar)
        let before = DeadlineDayInput(day: tomorrow, calendar: calendar, schedule: .standard,
                                      events: [preparation], links: ["prep": first])
        let target = DeadlineDayInput(day: friday, calendar: calendar, schedule: .standard,
                                      recurringMinutes: [first: 90, second: 0])
        let rules: [TaskID: RecurrenceRule] = [first: .weekly(interval: 1, weekdays: [6])]
        let slice = try DeadlineForecast.dailyCapacities([target, before], asOf: now, calendar: calendar, recurrenceRules: rules)
        let forecast = try DeadlineForecast(days: [empty, before, target], asOf: now, calendar: calendar, recurrenceRules: rules)
        #expect(slice.map(\.day) == [tomorrow, friday])
        #expect(slice.map(\.freeMinutes) == Array(forecast.days.dropFirst()).map(\.freeMinutes))
        #expect(slice.last?.recurringByTask == [first: 30, second: 0])
        #expect(throws: DeadlineForecast.CoverageError.missingDay(tomorrow)) {
            try DeadlineForecast.dailyCapacities([empty, target], asOf: now, calendar: calendar, recurrenceRules: rules)
        }
        #expect(throws: DeadlineForecast.CoverageError.duplicateDay(friday)) {
            try DeadlineForecast.dailyCapacities([target, target], asOf: now, calendar: calendar, recurrenceRules: rules)
        }
    }

    @Test func unsupportedAndLongRulesUseOnlyTheirOwnWindows() {
        let unsupported = Recurrence(rule: .unsupported, start: day, end: nil, count: nil)
        #expect(deadlineSessionStarts(for: unsupported, days: [day], calendar: calendar) == [day: day])
        let yearly = Recurrence(rule: .yearly(interval: 1), start: day, end: nil, count: nil)
        #expect(deadlineSessionStarts(for: yearly, days: [day], calendar: calendar)[day] == PlanDay(year: 2025, month: 11, day: 19))
    }
}
