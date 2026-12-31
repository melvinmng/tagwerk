import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct TrendDayCountsTests {
    private let today = PlanDay(year: 2026, month: 12, day: 3)
    private let calendar = Calendar(identifier: .gregorian)

    @Test(arguments: TrendPeriod.allCases)
    func emptyPeriodAndWaterOnlyDay(_ period: TrendPeriod) {
        let empty = TrendDayCounts(buckets: TrendRules.buckets(period, days: [:], today: today, calendar: calendar))
        #expect(empty.energy == 0 && empty.protein == 0 && empty.fiber == 0 && empty.water == 0)

        let days = [today: DayFigure(day: today, waterMilliliters: 330)]
        let counts = TrendDayCounts(buckets: TrendRules.buckets(period, days: days, today: today, calendar: calendar))
        #expect(counts.energy == 0 && counts.protein == 0 && counts.fiber == 0)
        #expect(counts.water == 1)
    }

    @Test(arguments: TrendPeriod.allCases)
    func independentCountsAcrossMonthBoundary(_ period: TrendPeriod) {
        let november = PlanDay(year: 2026, month: 11, day: 30)
        let first = PlanDay(year: 2026, month: 12, day: 1)
        let second = PlanDay(year: 2026, month: 12, day: 2)
        let days = [
            november: DayFigure(day: november, eatenKcal: 1800, proteinGrams: 80, waterMilliliters: 1000),
            first: DayFigure(day: first, eatenKcal: 1900, proteinGrams: 100, fiberGrams: 0, waterMilliliters: 1500),
            second: DayFigure(day: second, eatenKcal: 2000, waterMilliliters: 2000),
            today: DayFigure(day: today, waterMilliliters: 500)
        ]
        let buckets = TrendRules.buckets(period, days: days, today: today, calendar: calendar)
        let counts = TrendDayCounts(buckets: buckets)
        #expect(counts.energy == 3)
        #expect(counts.protein == 2)
        #expect(counts.fiber == 1)
        #expect(counts.water == 4)
        let means = TrendRules.means(of: buckets)
        #expect(means.protein == 90 && means.fiber == 0 && means.water == 1250)
    }
}
