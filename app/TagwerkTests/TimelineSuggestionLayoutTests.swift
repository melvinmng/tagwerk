import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct TimelineSuggestionLayoutTests {
    private let calendar = testCalendar()

    @Test(arguments: [
        (PlanDay(year: 2026, month: 3, day: 29), 1380),
        (PlanDay(year: 2026, month: 3, day: 30), 1440),
        (PlanDay(year: 2026, month: 10, day: 25), 1500),
    ])
    func positionsAndWorkWindowsFollowLocalTime(day: PlanDay, length: Int) throws {
        #expect(day.dayLengthMinutes(in: calendar) == length)
        let layout = TimelineSuggestionLayout(day: day, calendar: calendar)
        let offset = length - 1440
        let suggestion = PlanSuggestion(id: UUID(), kind: .block, taskKey: "local:Review", title: "Review",
                                        day: day, startMinutes: 720, minutes: 45, reason: "",
                                        previousPosition: SuggestionPosition(kind: .block, day: day,
                                                                             startMinutes: 540, minutes: 30))
        let current = layout.block(suggestion.position)
        let previous = layout.block(try #require(suggestion.previousPosition))
        #expect(current == (720 + offset)..<(765 + offset))
        #expect(previous == (540 + offset)..<(570 + offset))
        for locale in [Locale(identifier: "de_DE"), Locale(identifier: "en_US")] {
            let from = DateText.time(elapsedMinutes: current.lowerBound, on: day, calendar: calendar, locale: locale)
            let to = DateText.time(elapsedMinutes: current.upperBound, on: day, calendar: calendar, locale: locale)
            #expect(from == DateText.time(minutes: 720, calendar: calendar, locale: locale))
            #expect(SuggestionText.placement(suggestion, includeDay: false, calendar: calendar, locale: locale)
                    == "\(from)–\(to)")
        }

        let proposed = WorkHours(startMinutes: 90, endMinutes: 1440)
        let regular = WorkHours(startMinutes: 210, endMinutes: 1080)
        #expect(layout.extensions(proposed: proposed, regular: regular) == [90..<(210 + offset), (1080 + offset)..<length])
        #expect(layout.extensions(proposed: proposed, regular: nil) == [90..<length])
        #expect(layout.extensions(proposed: regular, regular: regular).isEmpty)
        let early = SuggestionPosition(kind: .block, day: day, startMinutes: 90, minutes: 120)
        #expect(layout.block(early) == 90..<210)
    }

    @Test func springGapCannotProduceAnInvertedHighlight() {
        let layout = TimelineSuggestionLayout(day: PlanDay(year: 2026, month: 3, day: 29), calendar: calendar)
        let proposed = WorkHours(startMinutes: 150, endMinutes: 195)
        #expect(layout.extensions(proposed: proposed, regular: nil).isEmpty)
    }
}
