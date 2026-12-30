import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct FinancePlannedFormValuesTests {
    private let calendar = testCalendar()
    private let day = PlanDay(year: 2027, month: 3, day: 28)

    @Test func newItemProtectsAmountInputEvenBeforeItCanBeSaved() {
        let empty = FinancePlannedItemDraft()
        let initial = values(empty, amount: "")
        for amount in ["0", "12,345", "12,34", "12.34"] {
            #expect(values(empty, amount: amount) != initial)
        }
        #expect(values(empty, amount: "") == initial)
    }

    @Test func eachEditIsComparedWithThePrefilledValues() {
        let original = FinancePlannedItemDraft(title: "Refund", direction: .income, amountCents: 2_475,
                                               dayKey: "2027-03-28", isIncluded: false, note: "Keep receipt")
        let initial = values(original)
        var draft = original
        draft.title = ""
        #expect(values(draft) != initial)
        draft.title = original.title
        draft.direction = .expense
        #expect(values(draft) != initial)
        draft.direction = original.direction
        draft.isIncluded.toggle()
        #expect(values(draft) != initial)
        draft.isIncluded.toggle()
        draft.note = ""
        #expect(values(draft) != initial)
        draft.note = original.note
        #expect(values(draft, amount: "") != initial)
        #expect(values(draft, amount: "24,76") != initial)
        #expect(values(draft) == initial)
    }

    @Test func prefilledItemUsesTheSelectedCalendarDayEvenWithoutAStoredDate() {
        let draft = FinancePlannedItemDraft(title: "Refund", direction: .income, amountCents: 2_475)
        let initial = values(draft)
        let later = day.date(wallMinutes: 23 * 60, calendar: calendar)
        let tomorrow = day.adding(days: 1, calendar: calendar).startDate(in: calendar)
        #expect(values(draft, date: later) == initial)
        #expect(values(draft, date: tomorrow) != initial)
    }

    private func values(_ draft: FinancePlannedItemDraft, amount: String = "24,75", date: Date? = nil) -> FinancePlannedFormValues {
        FinancePlannedFormValues(draft: draft, amount: amount, date: date ?? day.startDate(in: calendar), calendar: calendar)
    }
}
