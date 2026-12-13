import Foundation
import Testing
@testable import TagwerkFinance

struct FinanceDayTests {
    @Test func day_keyRoundTrip_andInvalid() {
        let value = FinanceDay(key: "2026-12-12")
        #expect(value?.year == 2026 && value?.month == 12 && value?.day == 12)
        #expect(value?.key == "2026-12-12")
        #expect(FinanceDay(key: "2027-02-30") == nil)
        #expect(FinanceDay(key: "x") == nil)
        #expect(FinanceDay(key: "2026-13-01") == nil)
        #expect(FinanceDay(key: "2026-12-1") == nil)
        #expect(FinanceDay(key: "2028-02-29") != nil)
        #expect(FinanceDay(key: "2027-02-29") == nil)
    }

    @Test func day_order() {
        #expect(day("2026-12-12") < day("2026-12-13"))
        #expect(day("2026-12-31") < day("2027-01-01"))
        #expect(day("2027-01-01") > day("2026-12-31"))
    }

    @Test func month_arithmetic() {
        #expect(month(2026, 12).adding(months: 1) == month(2027, 1))
        #expect(month(2027, 1).adding(months: -2) == month(2026, 11))
        #expect(month(2026, 11).months(to: month(2027, 2)) == 3)
        #expect(month(2027, 2).months(to: month(2026, 11)) == -3)
        #expect(month(2027, 2).numberOfDays == 28)
        #expect(month(2028, 2).numberOfDays == 29)
        #expect(month(2100, 2).numberOfDays == 28)
        #expect(month(2000, 2).numberOfDays == 29)
        #expect(month(2026, 4).numberOfDays == 30)
        #expect(month(2026, 12).numberOfDays == 31)
        #expect(month(2026, 12) < month(2027, 1))
    }

    @Test func days_between() {
        #expect(day("2026-12-12").days(to: day("2026-12-12")) == 0)
        #expect(day("2026-12-12").days(to: day("2026-12-31")) == 19)
        #expect(day("2026-11-12").days(to: day("2026-12-12")) == 30)
        #expect(day("2026-12-12").days(to: day("2026-11-12")) == -30)
        #expect(day("2027-02-28").days(to: day("2028-02-29")) == 366)
    }

    @Test func fullMonths_andYears() {
        #expect(day("2026-12-12").fullMonths(to: day("2027-07-31")) == 7)
        #expect(day("2026-12-12").fullMonths(to: day("2027-07-01")) == 6)
        #expect(day("2026-12-01").fullYears(to: day("2027-12-01")) == 1)
        #expect(day("2026-12-01").fullYears(to: day("2027-11-30")) == 0)
        #expect(day("2026-12-01").fullMonths(to: day("2027-12-01")) == 12)
        #expect(day("2026-12-01").fullMonths(to: day("2027-11-30")) == 11)
    }

    @Test func fullMonths_endOfMonthCountsAsComplete() {
        // 31 January to 28 February: the target is the last day of its month, so the month is complete.
        #expect(day("2027-01-31").fullMonths(to: day("2027-02-28")) == 1)
        #expect(day("2027-01-30").fullMonths(to: day("2027-02-28")) == 1)
        #expect(day("2027-01-31").fullMonths(to: day("2027-02-27")) == 0)
    }

    @Test func fullMonths_backwardsIsTheNegativeOfForwards() {
        #expect(day("2026-12-01").fullYears(to: day("2026-11-01")) == 0)
        #expect(day("2026-12-01").fullMonths(to: day("2026-11-01")) == -1)
        #expect(day("2027-12-01").fullYears(to: day("2026-12-01")) == -1)
    }

    @Test func monthValue_andLastDay() {
        #expect(day("2026-12-12").monthValue == month(2026, 12))
        #expect(month(2027, 2).lastDay == day("2027-02-28"))
        #expect(month(2028, 2).lastDay == day("2028-02-29"))
    }
}
