import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The preselected follow-up distance in the settings: only the values of the sheet, "Ohne" included.
@MainActor
struct WaitingDefaultFollowUpTests {
    let container: ModelContainer

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
    }

    private func makeSettings() throws -> AppSettings {
        try AppSettings.current(in: container.mainContext)
    }

    @Test func defaultFollowUpPicker_offersOnlySheetValues() {
        #expect(WaitingDefaultFollowUp.options == [0, 1, 3, 7, 14])
        #expect(WaitingDefaultFollowUp.options.dropFirst() == WaitingRule.quickFollowUpDays[...])
    }

    @Test func offsetsCrossDaylightSavingChangesAsLocalCalendarDays() throws {
        for (zone, month, day) in [("Europe/Berlin", 3, 30), ("Europe/Berlin", 10, 26),
                                   ("America/New_York", 3, 9), ("America/New_York", 11, 2)] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: zone))
            let due = DueDate(year: 2026, month: month, day: day, hour: 0, minute: 15)
            let result = WaitingDefaultFollowUp.date(days: 1, due: due, since: PlanDay(due), calendar: calendar)
            #expect(result == PlanDay(year: 2026, month: month, day: day - 1))
        }
    }

    @Test func defaultFollowUpPicker_writesSetting() throws {
        let settings = try makeSettings()
        #expect(settings.waitingDefaultChoice == 3)
        settings.waitingDefaultChoice = 7
        #expect(settings.waitingDefaultFollowUpDays == 7)
        settings.waitingDefaultChoice = 0
        #expect(settings.waitingDefaultFollowUpDays == 0)
    }

    @Test func storedValueOutsideTheMenu_showsAsTheNextSmallerValue() throws {
        let settings = try makeSettings()
        for (stored, shown) in [(2, 1), (5, 3), (10, 7), (20, 14), (30, 14), (-4, 0)] {
            settings.waitingDefaultFollowUpDays = stored
            #expect(settings.waitingDefaultChoice == shown, "stored \(stored)")
        }
    }

    @Test func storedValueOutsideTheMenu_isOverwrittenByTheNextChange() throws {
        let settings = try makeSettings()
        settings.waitingDefaultFollowUpDays = 5
        settings.waitingDefaultChoice = settings.waitingDefaultChoice
        #expect(settings.waitingDefaultFollowUpDays == 3)
    }

    @Test func titles_nameEveryOption() {
        let titles = WaitingDefaultFollowUp.options.map { WaitingDefaultFollowUp.title(days: $0) }
        #expect(Set(titles).count == titles.count)
        #expect(titles.allSatisfy { !$0.isEmpty })
    }
}
