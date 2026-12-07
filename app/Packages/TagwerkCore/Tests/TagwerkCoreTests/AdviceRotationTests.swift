import Foundation
import Testing
@testable import TagwerkCore

/// Which advice card belongs to which calendar day (#364, WR3a): fixed order, fixed anchor, no stored progress.
struct AdviceRotationTests {
    private static let berlin: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func card(_ year: Int, _ month: Int, _ day: Int, count: Int = 30) -> Int {
        AdviceRotation.cardNumber(on: PlanDay(year: year, month: month, day: day), count: count)
    }

    // MARK: Card of the day

    @Test func anchorIsMonday7December2026() {
        #expect(AdviceRotation.anchor == PlanDay(year: 2026, month: 12, day: 7))
        #expect(card(2026, 12, 7) == 1)
    }

    @Test func cardsAdvanceByOnePerDay() {
        #expect(card(2026, 12, 8) == 2)
        #expect(card(2026, 12, 13) == 7)
    }

    @Test func deckWrapsToTheFirstCardAfterTheLast() {
        #expect(card(2027, 1, 5) == 30)
        #expect(card(2027, 1, 6) == 1)
    }

    @Test func daysBeforeTheAnchorCountBackwards() {
        #expect(card(2026, 12, 6) == 30)
        #expect(card(2026, 11, 7) == 1)
        #expect(card(2026, 11, 8) == 2)
    }

    @Test func daylightSavingChangeCountsOneStepPerCalendarDay() {
        // Clocks change on Sunday 28 March 2027; the three days around it are still consecutive cards.
        let cards: [Int] = [card(2027, 3, 27), card(2027, 3, 28), card(2027, 3, 29)]
        #expect(cards == [21, 22, 23])
    }

    @Test func leapDayIsADayOfItsOwn() {
        #expect(card(2028, 2, 28) == 29)
        #expect(card(2028, 2, 29) == 30)
        #expect(card(2028, 3, 1) == 1)
    }

    @Test func otherDeckSizesUseTheSameRule() {
        #expect(card(2026, 12, 10, count: 3) == 1)
        #expect(card(2026, 12, 6, count: 3) == 3)
    }

    @Test func deckWithoutCardsFallsBackToTheFirstNumber() {
        #expect(card(2026, 12, 20, count: 0) == 1)
        #expect(card(2026, 12, 20, count: -4) == 1)
    }

    // MARK: Timeline

    @Test func timelineHasSevenAscendingDatesStartingNow() {
        let calendar = Self.berlin
        let now = PlanDay(year: 2026, month: 12, day: 7).date(wallMinutes: 10 * 60, calendar: calendar)
        let dates = AdviceRotation.timelineDates(from: now, calendar: calendar)
        #expect(dates.count == 7)
        #expect(dates.first == now)
        #expect(dates == dates.sorted())
        #expect(Set(dates).count == 7)
        #expect(dates[1] == PlanDay(year: 2026, month: 12, day: 8).startDate(in: calendar))
        #expect(dates[6] == PlanDay(year: 2026, month: 12, day: 13).startDate(in: calendar))
    }

    @Test func timelineSecondEntryIsTheNextMidnightOnDaylightSavingDay() {
        let calendar = Self.berlin
        let now = PlanDay(year: 2027, month: 3, day: 28).date(wallMinutes: 10 * 60, calendar: calendar)
        let dates = AdviceRotation.timelineDates(from: now, calendar: calendar)
        #expect(dates[1] == PlanDay(year: 2027, month: 3, day: 29).startDate(in: calendar))
        #expect(dates[2] == PlanDay(year: 2027, month: 3, day: 30).startDate(in: calendar))
    }

    @Test func timelineDatesGiveSevenConsecutiveCardNumbers() {
        let calendar = Self.berlin
        // 3 January 2027 is card 28: the week runs 28, 29, 30 and wraps to 1, 2, 3, 4.
        let now = PlanDay(year: 2027, month: 1, day: 3).date(wallMinutes: 23 * 60 + 30, calendar: calendar)
        let dates = AdviceRotation.timelineDates(from: now, calendar: calendar)
        let numbers = dates.map { AdviceRotation.cardNumber(at: $0, calendar: calendar, count: 30) }
        #expect(numbers == [28, 29, 30, 1, 2, 3, 4])
    }

    @Test func cardNumberAtADateUsesTheCalendarDayOfTheCalendar() {
        let calendar = Self.berlin
        let lateEvening = PlanDay(year: 2026, month: 12, day: 7).date(wallMinutes: 23 * 60 + 59, calendar: calendar)
        let afterMidnight = PlanDay(year: 2026, month: 12, day: 8).date(wallMinutes: 1, calendar: calendar)
        #expect(AdviceRotation.cardNumber(at: lateEvening, calendar: calendar, count: 30) == 1)
        #expect(AdviceRotation.cardNumber(at: afterMidnight, calendar: calendar, count: 30) == 2)
    }

    @Test func timelineHonoursTheRequestedNumberOfDays() {
        let calendar = Self.berlin
        let now = PlanDay(year: 2026, month: 12, day: 7).startDate(in: calendar)
        #expect(AdviceRotation.timelineDates(from: now, calendar: calendar, days: 3).count == 3)
        #expect(AdviceRotation.timelineDates(from: now, calendar: calendar, days: 1) == [now])
    }
}
