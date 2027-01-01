import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct StudyDeadlineTests {
    @Test func selectsOnlyActiveUnambiguousOccurrencesInTheRequestedMonthAndCalendar() {
        let start = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let month = DateInterval(start: start, duration: 30 * 86_400)
        func event(_ id: String, _ date: Date, calendar: String = "allowed") -> CalendarEvent {
            CalendarEvent(id: id, externalID: "series", calendarID: calendar, title: id, start: date,
                          end: date.addingTimeInterval(3600), isAllDay: false, url: nil, isBusy: true, version: "v1")
        }
        var cancelled = event("cancelled", start)
        cancelled.isCancelled = true
        let events = [event("later", start.addingTimeInterval(60)), event("first", start), cancelled,
                      event("outside", month.end), event("earlier", start.addingTimeInterval(-1)),
                      event("hidden", start, calendar: "other"), event("ordinary", start),
                      event("ambiguous", start), event("ambiguous", start.addingTimeInterval(10)), event("password", start)]
        let result = StudyDeadlines.candidates(events, month: month, calendars: ["allowed"]) { $0.id != "ordinary" }
        #expect(result.map(\.id) == ["first", "later"])
    }
}
