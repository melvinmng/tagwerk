import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct MonthEventTimeTests {
    private func calendar(_ locale: String = "de_DE") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: locale)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func event(_ start: Date, _ end: Date, allDay: Bool = false) -> CalendarEvent {
        CalendarEvent(id: "event", externalID: nil, calendarID: "work", title: "Meeting",
                      start: start, end: end, isAllDay: allDay, url: nil, isBusy: true, version: "1")
    }

    @Test func sameDayUsesLocalClockAtBothEnds() throws {
        let day = PlanDay(year: 2026, month: 11, day: 18)
        let meeting = event(day.date(wallMinutes: 545, calendar: calendar()),
                            day.date(wallMinutes: 870, calendar: calendar()))
        let german = try #require(MonthEventTime(meeting, calendar: calendar()))
        #expect(!german.spansDays)
        #expect(german.start == "09:05")
        #expect(german.end == "14:30")
        let english = try #require(MonthEventTime(meeting, calendar: calendar("en_US")))
        #expect(english.start.split(whereSeparator: \.isWhitespace) == ["9:05", "AM"])
        #expect(english.end.split(whereSeparator: \.isWhitespace) == ["2:30", "PM"])
    }

    @Test func localMidnightIncludesBothDatesEvenOnTheSameUTCDay() throws {
        let calendar = calendar()
        let midnight = PlanDay(year: 2027, month: 1, day: 1).startDate(in: calendar)
        let time = try #require(MonthEventTime(event(midnight.addingTimeInterval(-1800), midnight), calendar: calendar))
        #expect(time.spansDays)
        #expect(time.start.contains("31") && time.start.contains("2026") && time.start.contains("23:30"))
        #expect(time.end.contains("1.") && time.end.contains("2027") && time.end.contains("00:00"))
    }

    @Test func multiDayEventKeepsActualBoundsAcrossSpringClockChange() throws {
        let calendar = calendar("en_US")
        let first = PlanDay(year: 2026, month: 3, day: 28)
        let last = first.adding(days: 2, calendar: calendar)
        let trip = event(first.date(wallMinutes: 1380, calendar: calendar), last.date(wallMinutes: 75, calendar: calendar))
        let time = try #require(MonthEventTime(trip, calendar: calendar))
        #expect(time.spansDays)
        #expect(time.start.contains("Mar 28") && time.start.contains("11:00") && time.start.contains("PM"))
        #expect(time.end.contains("Mar 30") && time.end.contains("1:15") && time.end.contains("AM"))
    }

    @Test func allDayHasNoClockRange() {
        let calendar = calendar()
        let day = PlanDay(year: 2026, month: 11, day: 18)
        let holiday = event(day.startDate(in: calendar), day.adding(days: 1, calendar: calendar).startDate(in: calendar),
                            allDay: true)
        #expect(MonthEventTime(holiday, calendar: calendar) == nil)
    }
}
