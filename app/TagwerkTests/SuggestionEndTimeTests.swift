import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct SuggestionEndTimeTests {
    private let calendar = testCalendar()
    private let german = Locale(identifier: "de_DE")
    private let spring = PlanDay(year: 2026, month: 3, day: 29)
    private let autumn = PlanDay(year: 2026, month: 10, day: 25)

    private func block(on day: PlanDay, start: Int, minutes: Int) -> PlanSuggestion {
        PlanSuggestion(id: UUID(), kind: .block, taskKey: "local:Review", title: "Review", day: day,
                       startMinutes: start, minutes: minutes, reason: "", endMinutes: nil, fromDay: nil, dependsOn: nil)
    }

    private func checkSlot(_ suggestion: PlanSuggestion, from: Int, to: Int, expected: String) {
        let compact = SuggestionText.placement(suggestion, includeDay: false, calendar: calendar, locale: german)
        #expect(compact == expected)
        let mixed = SuggestionText.placement(suggestion, includeDay: true, calendar: calendar, locale: german)
        #expect(mixed?.hasSuffix(" · " + expected) == true)
        let detail = SuggestionText.sheetWhen(suggestion, calendar: calendar)
        #expect(detail.contains(DateText.time(minutes: from, calendar: calendar)))
        #expect(detail.hasSuffix(DateText.time(minutes: to, calendar: calendar)))
    }

    @Test func springSkipsTheMissingHour() {
        checkSlot(block(on: spring, start: 90, minutes: 60), from: 90, to: 210, expected: "01:30–03:30")
        checkSlot(block(on: spring, start: 210, minutes: 60), from: 210, to: 270, expected: "03:30–04:30")
    }

    @Test func autumnIncludesTheRepeatedHour() {
        checkSlot(block(on: autumn, start: 90, minutes: 120), from: 90, to: 150, expected: "01:30–02:30")
        checkSlot(block(on: autumn, start: 150, minutes: 60), from: 150, to: 150, expected: "02:30–02:30")
    }

    @Test func midnightAndTheNextDayAreNotClamped() {
        checkSlot(block(on: spring, start: 23 * 60, minutes: 60), from: 1380, to: 0, expected: "23:00–00:00")
        checkSlot(block(on: autumn, start: 23 * 60 + 45, minutes: 30), from: 1425, to: 15, expected: "23:45–00:15")
    }

    @Test func englishUsesLocalClockFormatting() {
        let locale = Locale(identifier: "en_US")
        let suggestion = block(on: spring, start: 90, minutes: 60)
        let slot = SuggestionText.placement(suggestion, includeDay: false, calendar: calendar, locale: locale)
        let from = DateText.time(minutes: 90, calendar: calendar, locale: locale)
        let to = DateText.time(minutes: 210, calendar: calendar, locale: locale)
        #expect(slot == "\(from)–\(to)")
    }

    @Test func dayChangeKeepsItsExplicitEndEvenWhenADurationIsPresent() {
        var change = block(on: spring, start: 90, minutes: 60)
        change.kind = .dayChange
        change.endMinutes = 4 * 60
        #expect(SuggestionText.sheetWhen(change, calendar: calendar).hasSuffix(DateText.time(minutes: 240, calendar: calendar)))
        change.endMinutes = 24 * 60
        #expect(SuggestionText.sheetWhen(change, calendar: calendar).hasSuffix(DateText.time(minutes: 0, calendar: calendar)))
        #expect(SuggestionText.placement(change, includeDay: false, calendar: calendar) == nil)
    }
}
