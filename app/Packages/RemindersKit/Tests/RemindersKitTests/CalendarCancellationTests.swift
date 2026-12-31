import Foundation
import RemindersKit
import Testing

struct CalendarCancellationTests {
    private func file(method: String = "METHOD:PUBLISH", properties: [String] = [],
                      dates: [String] = ["DTSTART;TZID=Europe/Berlin:20260701T100000",
                                         "DTEND;TZID=Europe/Berlin:20260701T110000"]) -> Data {
        let header = ["BEGIN:VCALENDAR", "VERSION:2.0", method, "BEGIN:VEVENT", "UID:existing", "SUMMARY:Meeting"]
        let lines = header + dates + properties + ["END:VEVENT", "END:VCALENDAR"]
        return Data(lines.joined(separator: "\r\n").utf8)
    }

    @Test func cancelledCalendarWithCompleteEvent() {
        #expect(throws: CalendarFile.Failure.cancelled) {
            try CalendarFile.decode(file(method: "METHOD:CANCEL", properties: ["STATUS:CONFIRMED"]))
        }
    }

    @Test func cancellationWithoutDates() {
        #expect(throws: CalendarFile.Failure.cancelled) {
            try CalendarFile.decode(file(method: "method:Cancel", dates: []))
        }
    }

    @Test(arguments: ["STATUS:CANCELLED", "status:Can\r\n celled", "STATUS;X-REF=\"urn:test\":cancelled"])
    func cancelledEvent(status: String) {
        #expect(throws: CalendarFile.Failure.cancelled) {
            try CalendarFile.decode(file(properties: [status]))
        }
    }

    @Test func cancellationTakesPrecedenceOverRecurrence() {
        #expect(throws: CalendarFile.Failure.cancelled) {
            try CalendarFile.decode(file(properties: ["RRULE:FREQ=DAILY", "STATUS:CANCELLED"]))
        }
        #expect(throws: CalendarFile.Failure.unsupported) {
            try CalendarFile.decode(file(properties: ["RRULE:FREQ=DAILY"]))
        }
    }

    @Test func confirmedEventUsesItsTimeZone() throws {
        let data = file(properties: ["STATUS:CONFIRMED", "DESCRIPTION:METHOD:CANCEL",
                                     "BEGIN:VALARM", "STATUS:CANCELLED", "END:VALARM"])
        let draft = try CalendarFile.decode(data, zone: .gmt)
        #expect(!draft.isAllDay)
        #expect(draft.start == Date(timeIntervalSince1970: 1_782_892_800))
        #expect(draft.end.timeIntervalSince(draft.start) == 3600)
    }

    @Test func allDayEventAcrossClockChange() throws {
        let zone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let data = file(dates: ["DTSTART;VALUE=DATE:20261025", "DTEND;VALUE=DATE:20261026"])
        let draft = try CalendarFile.decode(data, zone: zone)
        #expect(draft.isAllDay)
        #expect(draft.end.timeIntervalSince(draft.start) == 25 * 3600)
    }
}
