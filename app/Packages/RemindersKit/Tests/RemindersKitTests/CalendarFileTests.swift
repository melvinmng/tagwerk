import Foundation
import Testing
import RemindersKit

struct CalendarFileTests {
    @Test func snapshot() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let draft = EventDraft(title: String(repeating: "Ä,;🌞", count: 24) + "\r\nEND:VEVENT", start: start,
                               end: start.addingTimeInterval(3600), isAllDay: false, calendarID: "private",
                               notes: "secret", location: "Bonn\\West", url: nil)
        let data = CalendarFile.encode(draft)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("secret"))
        #expect(text.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 })
        let copy = try CalendarFile.decode(data)
        #expect(copy.title == draft.title.replacingOccurrences(of: "\r\n", with: "\n"))
        #expect(copy.start == start && copy.end == draft.end)
        #expect(copy.location == draft.location)
        #expect(throws: CalendarFile.Failure.self) { try CalendarFile.decode(data + data) }
    }

    @Test func daylightSaving() throws {
        let zone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let source = "BEGIN:VCALENDAR\nBEGIN:VEVENT\nSUMMARY:Tag\nDTSTART;VALUE=DATE:20260329\nDTEND;VALUE=DATE:20260330\nEND:VEVENT\nEND:VCALENDAR"
        let draft = try CalendarFile.decode(Data(source.utf8), zone: zone)
        #expect(draft.isAllDay)
        #expect(draft.end.timeIntervalSince(draft.start) == 23 * 3600)
        let copy = try CalendarFile.decode(CalendarFile.encode(draft, zone: zone), zone: zone)
        #expect(copy == draft)
    }
}
