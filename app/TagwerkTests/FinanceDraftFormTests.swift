import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct FinanceDraftFormTests {
    private let calendar = testCalendar()
    private let day = PlanDay(year: 2027, month: 3, day: 28)

    @Test func newAccountProtectsIncompleteBalancesAndRestoredDayClosesDirectly() {
        let initial = FinanceAccountForm(firstBalanceDay: day)
        var form = initial
        for amount in ["-", "0", "12,345", "12.34"] {
            form.firstBalance = amount
            #expect(form != initial)
        }
        form.firstBalance = ""
        form.firstBalanceDay = day.adding(days: -1, calendar: calendar)
        #expect(form != initial)
        form.firstBalanceDay = day
        #expect(form == initial)
    }

    @Test func accountUsesLoadedValuesIncludingCustomLiquidity() {
        let initial = FinanceAccountForm(name: "Fund", kind: .securities, countsAsLiquid: true, note: "Reserve")
        var form = initial
        form.name = ""
        #expect(form != initial)
        form.name = initial.name
        form.kind = .cash
        #expect(form != initial)
        form.kind = initial.kind
        form.countsAsLiquid.toggle()
        #expect(form != initial)
        form.countsAsLiquid.toggle()
        form.note = ""
        #expect(form != initial)
        form.note = initial.note
        #expect(form == initial)
    }

    @Test func goalComparesRawInputAndCalendarDays() {
        var form = FinanceGoalForm(title: "Trip", target: "100", saved: "20", targetDate: day.startDate(in: calendar))
        let initial = FinanceGoalFormValues(form, calendar: calendar)
        form.title = ""
        #expect(FinanceGoalFormValues(form, calendar: calendar) != initial)
        form.title = "Trip"
        form.target = "0"
        #expect(FinanceGoalFormValues(form, calendar: calendar) != initial)
        form.target = "100"
        form.saved = "20,"
        #expect(FinanceGoalFormValues(form, calendar: calendar) != initial)
        form.saved = "20"
        form.targetDate = day.adding(days: 1, calendar: calendar).startDate(in: calendar)
        #expect(FinanceGoalFormValues(form, calendar: calendar) != initial)
        form.targetDate = day.date(wallMinutes: 720, calendar: calendar)
        #expect(FinanceGoalFormValues(form, calendar: calendar) == initial)
    }

    @Test func goalIgnoresInactiveAccountSelectionAfterReturningToManualEntry() {
        var form = FinanceGoalForm()
        let manual = FinanceGoalFormValues(form, calendar: calendar)
        form.usesAccount = true
        #expect(FinanceGoalFormValues(form, calendar: calendar) != manual)
        let accountID = UUID()
        form.accountID = accountID
        let linked = FinanceGoalFormValues(form, calendar: calendar)
        form.accountID = UUID()
        #expect(FinanceGoalFormValues(form, calendar: calendar) != linked)
        form.accountID = accountID
        #expect(FinanceGoalFormValues(form, calendar: calendar) == linked)
        form.usesAccount = false
        #expect(FinanceGoalFormValues(form, calendar: calendar) == manual)
    }
}
