import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct DayOverrideSheetTests {
    @Test(arguments: [
        PlanDay(year: 2026, month: 3, day: 29),
        PlanDay(year: 2026, month: 10, day: 25),
        PlanDay(year: 2026, month: 11, day: 18),
    ])
    func keepsBerlinWorkHoursInPickersAndSaveValue(day: PlanDay) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let expected = WorkHours(startMinutes: 9 * 60, endMinutes: 18 * 60)

        let currentOptions: [WorkHours?] = [expected, nil]
        for current in currentOptions {
            let sheet = DayOverrideSheet(day: day, calendar: calendar, current: current, onSave: { _ in })

            #expect(PlanDay(date: sheet.start, calendar: calendar) == day)
            #expect(PlanDay(date: sheet.end, calendar: calendar) == day)
            #expect(calendar.dateComponents([.hour, .minute], from: sheet.start) == DateComponents(hour: 9, minute: 0))
            #expect(calendar.dateComponents([.hour, .minute], from: sheet.end) == DateComponents(hour: 18, minute: 0))
            #expect(sheet.editedHours == expected)
        }
    }
}
