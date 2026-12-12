import Foundation
import Testing
@testable import TagwerkFinance

/// The fixed case of the plan: today 12.12.2026, liquid 10,840.18, salary, rent (+2 %), gym, streaming, ETF plan.
enum ForecastFixture {
    static let today = day("2026-12-12")

    static func recurringItems() -> [RecurringItem] {
        [recurring(direction: .income, amount: "2450.00", anchor: "2026-12-30"),
         recurring(direction: .expense, amount: "780.00", anchor: "2026-12-01", adjust: 200),
         recurring(direction: .expense, amount: "29.90", anchor: "2026-12-20"),
         recurring(direction: .expense, amount: "10.99", anchor: "2026-12-28"),
         recurring(direction: .saving, amount: "300.00", anchor: "2026-12-15")]
    }

    static func input(planned: [PlannedItem] = [], variable: String = "620.00", buffer: String = "8500.00",
                      recurring: [RecurringItem]? = nil, liquid: String = "10840.18") -> ForecastInput {
        ForecastInput(today: today, liquidStart: money(liquid), recurring: recurring ?? recurringItems(), planned: planned,
                      variablePerMonth: money(variable), marginPercent: 15, buffer: money(buffer), months: 12)
    }

    static func planned(_ direction: FinanceDirection, _ amount: String, on key: String, included: Bool = true) -> PlannedItem {
        PlannedItem(id: UUID(), direction: direction, amount: money(amount), day: day(key), isIncluded: included)
    }
}

struct CashflowForecastTests {
    @Test func firstMonth_isTheRestOfTheMonth() {
        let first = CashflowForecast.forecast(ForecastFixture.input()).months[0]
        #expect(first.month == month(2026, 12))
        #expect(first.income == money("2450.00"))
        #expect(first.expenses == money("40.89"))
        #expect(first.savings == money("300.00"))
        #expect(first.variable == money("380.00"))
        #expect(first.middle == money("12569.29"))
        #expect(first.lower == money("12512.29"))
        #expect(first.upper == money("12626.29"))
    }

    @Test func secondMonth_isAFullMonth() {
        let second = CashflowForecast.forecast(ForecastFixture.input()).months[1]
        #expect(second.month == month(2027, 1))
        #expect(second.expenses == money("820.89"))
        #expect(second.variable == money("620.00"))
        #expect(second.middle == money("13278.40"))
        #expect(second.lower == money("13128.40"))
        #expect(second.upper == money("13428.40"))
    }

    @Test func twelveMonths_inOrder() {
        let months = CashflowForecast.forecast(ForecastFixture.input()).months.map(\.month)
        #expect(months.count == 12)
        #expect(months.first == month(2026, 12))
        #expect(months.last == month(2027, 11))
        #expect(months == months.sorted())
    }

    @Test func rentAdjustment_appliesFromTheSecondYear() {
        // Rent is 780.00 until November 2027 and 795.60 from December 2027.
        var input = ForecastFixture.input()
        input.months = 14
        let months = CashflowForecast.forecast(input).months
        #expect(months[11].month == month(2027, 11))
        #expect(months[11].expenses == money("820.89"))
        #expect(months[12].month == month(2027, 12))
        #expect(months[12].expenses == money("836.49"))
    }

    @Test func band_growsWithDeductedSpending() {
        let months = CashflowForecast.forecast(ForecastFixture.input()).months
        let widths = months.map { ($0.upper - $0.lower).cents }
        for index in 1..<widths.count { #expect(widths[index] > widths[index - 1]) }
        let flat = CashflowForecast.forecast(ForecastFixture.input(variable: "0.00")).months
        #expect(flat.allSatisfy { $0.lower == $0.middle && $0.middle == $0.upper })
    }

    @Test func warningMonth_none() {
        let forecast = CashflowForecast.forecast(ForecastFixture.input(buffer: "8500.00"))
        #expect(forecast.warningMonth == nil)
        #expect(forecast.months.allSatisfy { !$0.isBelowBuffer })
    }

    @Test func warningMonth_first() {
        let forecast = CashflowForecast.forecast(ForecastFixture.input(buffer: "13000.00"))
        #expect(forecast.warningMonth == month(2026, 12))
        #expect(forecast.months[0].isBelowBuffer)
    }

    @Test func warningMonth_usesTheLowerBoundNotTheMiddle() {
        // December: middle 12,569.29 is above 12,550.00, the lower bound 12,512.29 is below it.
        let forecast = CashflowForecast.forecast(ForecastFixture.input(buffer: "12550.00"))
        #expect(forecast.warningMonth == month(2026, 12))
    }

    @Test func plannedItem_countsInItsMonth_andCanBeSwitchedOff() {
        let base = CashflowForecast.forecast(ForecastFixture.input()).months
        let on = ForecastFixture.planned(.expense, "1400.00", on: "2027-03-10")
        let withItem = CashflowForecast.forecast(ForecastFixture.input(planned: [on])).months
        #expect(withItem[3].month == month(2027, 3))
        #expect(base[3].middle - withItem[3].middle == money("1400.00"))
        #expect(withItem[3].plannedNet == money("-1400.00"))
        #expect(withItem[3].plannedItemIDs == [on.id])
        #expect(base[2].middle == withItem[2].middle)
        // The step carries on into the following months.
        #expect(base[4].middle - withItem[4].middle == money("1400.00"))

        let off = ForecastFixture.planned(.expense, "1400.00", on: "2027-03-10", included: false)
        let withSwitchedOff = CashflowForecast.forecast(ForecastFixture.input(planned: [off])).months
        #expect(withSwitchedOff.map(\.middle) == base.map(\.middle))
        #expect(withSwitchedOff[3].plannedItemIDs.isEmpty)
    }

    @Test func plannedItem_incomeIsPositive_andPastItemsDoNotCount() {
        let income = ForecastFixture.planned(.income, "500.00", on: "2027-02-01")
        let past = ForecastFixture.planned(.expense, "900.00", on: "2026-12-10")
        let base = CashflowForecast.forecast(ForecastFixture.input()).months
        let result = CashflowForecast.forecast(ForecastFixture.input(planned: [income, past])).months
        #expect(result[0].middle == base[0].middle)
        #expect(result[2].middle - base[2].middle == money("500.00"))
    }

    @Test func empty_isAFlatLine() {
        let input = ForecastFixture.input(variable: "0.00", recurring: [])
        let months = CashflowForecast.forecast(input).months
        #expect(months.count == 12)
        #expect(months.allSatisfy { $0.middle == money("10840.18") && $0.lower == $0.middle && $0.upper == $0.middle })
    }

    @Test func onlyPlannedItems() {
        let item = ForecastFixture.planned(.expense, "1000.00", on: "2027-02-14")
        let months = CashflowForecast.forecast(ForecastFixture.input(planned: [item], variable: "0.00", recurring: [])).months
        #expect(months[0].middle == money("10840.18"))
        #expect(months[1].middle == money("10840.18"))
        #expect(months[2].middle == money("9840.18"))
        #expect(months[11].middle == money("9840.18"))
    }

    @Test func monthsCount_followsTheInput() {
        var input = ForecastFixture.input()
        input.months = 3
        #expect(CashflowForecast.forecast(input).months.count == 3)
    }

    @Test func lastDayOfTheMonth_todayHasNoRestOfMonth() {
        // On the last day of the month nothing is left of the month: no variable spending, no due items.
        var input = ForecastFixture.input()
        input.today = day("2026-12-31")
        let first = CashflowForecast.forecast(input).months[0]
        #expect(first.variable == Money.zero)
        #expect(first.income == Money.zero && first.expenses == Money.zero && first.savings == Money.zero)
        #expect(first.middle == money("10840.18"))
    }

    @Test func free_matchesTheMockup() {
        let free = CashflowForecast.freeUntilMonthEnd(ForecastFixture.input())
        #expect(free.free == money("1999.29"))
        #expect(free.due == money("340.89"))
        #expect(free.buffer == money("8500.00"))
        #expect(free.expectedIncome.count == 1)
        #expect(free.expectedIncome.first?.day == day("2026-12-30"))
        #expect(free.expectedIncome.first?.amount == money("2450.00"))
    }

    @Test func free_ignoresIncome_andCountsIncludedPlannedExpenses() {
        let expense = ForecastFixture.planned(.expense, "200.00", on: "2026-12-20")
        #expect(CashflowForecast.freeUntilMonthEnd(ForecastFixture.input(planned: [expense])).free == money("1799.29"))
        let off = ForecastFixture.planned(.expense, "200.00", on: "2026-12-20", included: false)
        #expect(CashflowForecast.freeUntilMonthEnd(ForecastFixture.input(planned: [off])).free == money("1999.29"))
        let income = ForecastFixture.planned(.income, "700.00", on: "2026-12-22")
        #expect(CashflowForecast.freeUntilMonthEnd(ForecastFixture.input(planned: [income])).free == money("1999.29"))
    }

    @Test func free_plannedItemsOutsideTheRestOfTheMonthDoNotCount() {
        let nextMonth = ForecastFixture.planned(.expense, "200.00", on: "2027-01-02")
        let past = ForecastFixture.planned(.expense, "200.00", on: "2026-12-12")
        #expect(CashflowForecast.freeUntilMonthEnd(ForecastFixture.input(planned: [nextMonth, past])).free == money("1999.29"))
    }

    @Test func free_itemDueTodayIsBooked() {
        let today = recurring(amount: "50.00", anchor: "2026-12-12")
        let items = ForecastFixture.recurringItems() + [today]
        #expect(CashflowForecast.freeUntilMonthEnd(ForecastFixture.input(recurring: items)).free == money("1999.29"))
    }

    @Test func free_pausedItemsDoNotCount() {
        let paused = recurring(amount: "50.00", anchor: "2026-12-20", paused: true)
        let items = ForecastFixture.recurringItems() + [paused]
        #expect(CashflowForecast.freeUntilMonthEnd(ForecastFixture.input(recurring: items)).free == money("1999.29"))
    }

    @Test func free_canBeNegative() {
        #expect(CashflowForecast.freeUntilMonthEnd(ForecastFixture.input(buffer: "12000.00")).free == money("-1500.71"))
    }

    @Test func estimate_fromTwoBalanceDays() {
        let result = VariableSpendingEstimate.perMonth(
            liquidAt: money("10000.00"), on: day("2026-11-12"), liquidAt: money("10700.00"), on: day("2026-12-12"),
            recurring: ForecastFixture.recurringItems(), planned: [])
        #expect(result == money("629.00"))
    }

    @Test func estimate_countsIncludedPlannedItemsOnly() {
        let planned = [ForecastFixture.planned(.expense, "100.00", on: "2026-11-20"),
                       ForecastFixture.planned(.expense, "50.00", on: "2026-11-21", included: false)]
        let result = VariableSpendingEstimate.perMonth(
            liquidAt: money("10000.00"), on: day("2026-11-12"), liquidAt: money("10700.00"), on: day("2026-12-12"),
            recurring: ForecastFixture.recurringItems(), planned: planned)
        // 629.11 - 100.00 = 529.11 per 30 days.
        #expect(result == money("529.00"))
    }

    @Test func estimate_needsThreeWeeks_andIsNeverNegative() {
        let tooShort = VariableSpendingEstimate.perMonth(
            liquidAt: money("10000.00"), on: day("2026-11-22"), liquidAt: money("10700.00"), on: day("2026-12-12"),
            recurring: ForecastFixture.recurringItems(), planned: [])
        #expect(tooShort == nil)
        let rising = VariableSpendingEstimate.perMonth(
            liquidAt: money("10000.00"), on: day("2026-11-12"), liquidAt: money("20000.00"), on: day("2026-12-12"),
            recurring: ForecastFixture.recurringItems(), planned: [])
        #expect(rising == money("0.00"))
    }

    @Test func estimate_exactlyTwentyOneDaysIsEnough() {
        let result = VariableSpendingEstimate.perMonth(
            liquidAt: money("1000.00"), on: day("2026-11-21"), liquidAt: money("700.00"), on: day("2026-12-12"),
            recurring: [], planned: [])
        // 300.00 over 21 days, scaled to 30 days: 428.57 -> 429.
        #expect(result == money("429.00"))
    }
}
