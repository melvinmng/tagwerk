import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct RecurrencePreviewTests {
    private let monday = PlanDay(year: 2026, month: 11, day: 16)
    private let thursday = PlanDay(year: 2026, month: 11, day: 19)
    private let friday = PlanDay(year: 2026, month: 11, day: 20)

    private func editor(_ original: Recurrence? = nil) -> RecurrenceEditorModel {
        RecurrenceEditorModel(original: original, start: monday, calendar: testCalendar())
    }

    @Test func fridayOnlyOffersExtensionWithoutMovingDueDate() {
        let model = editor()
        model.apply(preset: .weekly)
        model.toggleWeekday(6)
        model.toggleWeekday(2)
        model.setEndKind(.date)
        model.setEndDate(thursday)

        #expect(model.preview == .empty(suggestedEnd: friday))
        #expect(model.suggestedDue == nil)
        #expect(model.recurrence?.end == thursday)

        model.setEndDate(friday)
        #expect(model.preview == .dates([friday]))
        #expect(model.suggestedDue == friday)
        #expect(model.start == monday)
        #expect(model.recurrence == Recurrence(rule: .weekly(interval: 1, weekdays: [6]),
                                               start: monday, end: friday, count: nil))
    }

    @Test func openingShortSeriesPreservesOriginalAndChangingWeekdaysClearsWarning() {
        let original = Recurrence(rule: .weekly(interval: 1, weekdays: [6]), start: monday, end: thursday, count: nil)
        let model = editor(original)
        #expect(model.preview == .empty(suggestedEnd: friday))
        #expect(!model.isChanged)
        #expect(model.recurrence == original)

        model.toggleWeekday(2)
        #expect(model.preview == .dates([monday]))
        #expect(model.endDate == thursday)
    }

    @Test func endIsInclusiveAndCountDoesNotLimitTheDateRange() {
        let rule = RecurrenceRule.weekly(interval: 1, weekdays: [6])
        let original = Recurrence(rule: rule, start: monday, end: friday, count: nil)
        let model = editor(original)
        #expect(model.preview == .dates([friday]))
        #expect(!model.isChanged)
        #expect(model.recurrence == original)

        model.setEndKind(.count)
        model.setCount(2)
        #expect(model.preview == .dates([friday, PlanDay(year: 2026, month: 11, day: 27)]))
    }

    @Test func monthlyRuleSkipsNovemberAndSuggestsDecember31() {
        let original = Recurrence(rule: .monthly(interval: 1, day: 31), start: monday, end: thursday, count: nil)
        let model = editor(original)
        #expect(model.preview == .empty(suggestedEnd: PlanDay(year: 2026, month: 12, day: 31)))
        #expect(model.recurrence == original)
    }

    @Test func noExtensionWhenEveryEligibleMonthLacksTheDay() {
        let original = Recurrence(rule: .monthly(interval: 12, day: 31), start: monday, end: thursday, count: nil)
        let model = editor(original)
        #expect(model.preview == .empty(suggestedEnd: nil))
        #expect(!model.isChanged)
        #expect(model.recurrence == original)
    }

    @Test func noExtensionThatWouldReanchorAnExistingSeries() {
        let original = Recurrence(rule: .weekly(interval: 2, weekdays: [6]),
                                  start: PlanDay(year: 2026, month: 11, day: 9), end: thursday, count: nil)
        let model = editor(original)
        #expect(model.preview == .empty(suggestedEnd: nil))
        #expect(model.recurrence == original)
    }

    @Test func unsupportedAndAbsentRulesHaveNoPreview() {
        let original = Recurrence(rule: .unsupported, start: monday, end: thursday, count: nil)
        let model = editor(original)
        #expect(model.preview == .hidden)
        #expect(model.recurrence == original)
        #expect(!model.isChanged)
        #expect(editor().preview == .hidden)
    }
}
