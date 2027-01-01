import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct PlanLocalDayTests {
    private func calendar(offset: Int, locale: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: locale)
        calendar.timeZone = TimeZone(secondsFromGMT: offset * 3600)!
        return calendar
    }

    @Test(arguments: ["de_DE", "en_US"], [false, true])
    func followsInBothDirectionsWithAndWithoutDateChange(locale: String, returning: Bool) {
        let west = calendar(offset: -5, locale: locale)
        let east = calendar(offset: 3, locale: locale)
        let utc = calendar(offset: 0, locale: locale)
        for hour in [1, 12] {
            let time = utc.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: hour))!
            for (origin, destination) in [(west, east), (east, west)] {
                var state = PlanLocalDay(at: time, calendar: origin)
                let old = state.day
                if returning { state.hide(at: time, calendar: origin) }
                let target = state.update(at: time, calendar: destination, anchor: old,
                                          isDay: true, becameVisible: returning)
                let expected = PlanDay(date: time, calendar: destination)
                #expect((old != expected) == (hour == 1))
                #expect(target == expected)
                #expect(state.zoneID == destination.timeZone.identifier)
                #expect(state.hiddenSince == nil)
                let duplicate = state.update(at: time, calendar: destination, anchor: expected,
                                             isDay: true, becameVisible: false)
                #expect(duplicate == nil)
            }
        }
    }

    @Test(arguments: ["de_DE", "en_US"])
    func restartUsesTheCurrentZoneAndDropsThePreviousSelection(locale: String) {
        let instant = Date(timeIntervalSince1970: 3600)
        let west = PlanLocalDay(at: instant, calendar: calendar(offset: -5, locale: locale))
        let east = PlanLocalDay(at: instant, calendar: calendar(offset: 3, locale: locale))
        #expect(west.day == PlanDay(year: 1969, month: 12, day: 31))
        #expect(east.day == PlanDay(year: 1970, month: 1, day: 1))
        #expect(!west.pinned && !east.pinned)
    }

    @Test func aLateHideAfterTheSystemChangedZoneKeepsTheOriginalDay() {
        let instant = Date(timeIntervalSince1970: 3600)
        let west = calendar(offset: -5, locale: "de_DE")
        let east = calendar(offset: 3, locale: "de_DE")
        var state = PlanLocalDay(at: instant, calendar: west)
        let original = state.day
        state.hide(at: instant, calendar: east)
        let target = state.update(at: instant, calendar: east, anchor: original, isDay: true, becameVisible: true)
        #expect(target == PlanDay(year: 1970, month: 1, day: 1))
    }

    @Test func aSelectedDateStaysFixedEvenWhenItTemporarilyBecomesToday() {
        let west = calendar(offset: -5, locale: "en_US")
        let east = calendar(offset: 3, locale: "en_US")
        let time = Date(timeIntervalSince1970: 3600)
        var state = PlanLocalDay(at: time, calendar: west)
        let selected = PlanDay(date: time, calendar: east)
        state.pinned = true
        for destination in [east, west] {
            let target = state.update(at: time, calendar: destination, anchor: selected,
                                      isDay: true, becameVisible: false)
            #expect(target == nil)
        }
        state.follow(state.day)
        let target = state.update(at: time, calendar: east, anchor: state.day, isDay: true, becameVisible: false)
        #expect(target == selected)
    }

    @Test func preservesOtherAnchorsAndNonDayScopes() {
        let origin = calendar(offset: 3, locale: "de_DE")
        let destination = calendar(offset: -5, locale: "de_DE")
        let time = Date(timeIntervalSince1970: 3600)
        for isDay in [true, false] {
            var state = PlanLocalDay(at: time, calendar: origin)
            let anchor = isDay ? state.day.adding(days: 3, calendar: origin) : state.day
            state.hide(at: time, calendar: origin)
            let target = state.update(at: time, calendar: destination, anchor: anchor,
                                      isDay: isDay, becameVisible: true)
            #expect(target == nil)
        }
    }
}
