import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct UnplannedDayChoicesTests {
    private let calendar = Calendar(identifier: .gregorian)

    @Test func weekIncludesTodayAndFutureDays() {
        let today = december(30)
        let newYear = PlanDay(year: 2027, month: 1, day: 1)
        let sunday = PlanDay(year: 2027, month: 1, day: 3)
        let choices = UnplannedDayChoices(range: december(28)...sunday, today: today, calendar: calendar)

        #expect(choices.days(for: task(source: .reminders)) ==
                [today, december(31), newYear, PlanDay(year: 2027, month: 1, day: 2), sunday])
    }

    @Test func personalGitHubStartCanIncludeTodayOrRemoveChoices() {
        let today = PlanDay(year: 2026, month: 5, day: 30)
        let yesterday = today.adding(days: -1, calendar: calendar)
        let last = today.adding(days: 1, calendar: calendar)
        let afterPeriod = last.adding(days: 1, calendar: calendar)
        let first = PlanDay(year: 2026, month: 5, day: 25)
        for monthAnchor in [nil, today] {
            let range = (monthAnchor == nil ? first : PlanDay(year: 2026, month: 4, day: 27))...last
            let choices = UnplannedDayChoices(range: range, today: today, calendar: calendar, monthContaining: monthAnchor)

            #expect(choices.days(for: task(source: .github)) == [today, last])
            #expect(choices.days(for: task(source: .github, start: yesterday)) == [today, last])
            #expect(choices.days(for: task(source: .github, start: today)) == [today, last])
            #expect(choices.days(for: task(source: .github, start: last)) == [last])
            #expect(choices.days(for: task(source: .github, start: afterPeriod)).isEmpty)
        }
    }

    @Test func pastPeriodIsEmptyEvenWhenGridContainsToday() {
        let today = PlanDay(year: 2027, month: 1, day: 1)
        let month = UnplannedDayChoices(range: PlanDay(year: 2026, month: 11, day: 30)...PlanDay(year: 2027, month: 1, day: 3),
                                        today: today, calendar: calendar, monthContaining: december(31))
        let week = UnplannedDayChoices(range: december(21)...december(27), today: today, calendar: calendar)

        #expect(month.daysFromToday.isEmpty)
        #expect(week.daysFromToday.isEmpty)
    }

    @Test func futureMonthExcludesLeadingAndTrailingDaysFromOtherMonths() {
        let march29 = PlanDay(year: 2027, month: 3, day: 29)
        let april1 = PlanDay(year: 2027, month: 4, day: 1)
        let april30 = PlanDay(year: 2027, month: 4, day: 30)
        let may2 = PlanDay(year: 2027, month: 5, day: 2)
        let choices = UnplannedDayChoices(range: march29...may2, today: march29, calendar: calendar,
                                          monthContaining: april1)

        #expect(choices.daysFromToday.count == 30)
        #expect(choices.daysFromToday.first == april1)
        #expect(choices.daysFromToday.last == april30)
    }

    private func december(_ day: Int) -> PlanDay {
        PlanDay(year: 2026, month: 12, day: day)
    }

    private func task(source: TaskSource, start: PlanDay? = nil) -> TaskItem {
        var item = TaskItem(id: TaskID(source: source, rawValue: "example"), title: "Example", notes: nil,
                            due: nil, priority: nil, estimateMinutes: nil, isCompleted: false,
                            container: TaskContainer(id: "example", name: "Example", colorHex: nil), url: nil,
                            version: "", editableFields: [])
        item.earliestStartDay = start
        return item
    }
}
