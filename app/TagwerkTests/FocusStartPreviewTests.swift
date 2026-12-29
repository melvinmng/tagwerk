import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct FocusStartPreviewTests {
    private let locale = Locale(identifier: "de_DE")

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func at(_ hour: Int, _ minute: Int, second: Int = 0, day: Int = 7) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    private func preview(_ choice: FocusStartChoice, now: Date, block: CalendarEvent? = nil,
                         settings: FocusTimerSettings = FocusTimerSettings()) -> FocusStartPreview {
        FocusStartPreview(base: settings, choice: choice, block: block, now: now, calendar: calendar, locale: locale)
    }

    private func block(from start: Date, to end: Date) -> CalendarEvent {
        CalendarEvent(id: "block", externalID: nil, calendarID: "calendar", title: "Work", start: start, end: end,
                      isAllDay: false, url: nil, isBusy: true, version: "1")
    }

    @Test func presetAndCustomDurationsUseTheCurrentStartTime() {
        #expect(preview(.minutes(45), now: at(10, 0)).endTime == "10:45")
        #expect(preview(.minutes(37), now: at(10, 1)).endTime == "10:38")
        #expect(preview(.minutes(37), now: at(10, 2)).endTime == "10:39")
    }

    @Test func pomodoroIncludesTheShortBreaksAndOneFinalLongBreak() {
        var settings = FocusTimerSettings(workMinutes: 20, shortBreakMinutes: 3, longBreakMinutes: 10, rounds: 3, isPomodoro: false)
        #expect(preview(.pomodoro, now: at(10, 0), settings: settings).endTime == "11:16")
        settings.rounds = 1
        #expect(preview(.pomodoro, now: at(10, 0), settings: settings).endTime == "10:30")
    }

    @Test func overrunTracksDurationAndClockMinutes() {
        let event = block(from: at(9, 45), to: at(10, 15))
        #expect(preview(.minutes(25), now: at(10, 0), block: event).overrunMinutes == 10)
        #expect(preview(.minutes(37), now: at(10, 0), block: event).overrunMinutes == 22)
        #expect(preview(.minutes(15), now: at(10, 0, second: 59), block: event).overrunMinutes == nil)
        #expect(preview(.minutes(15), now: at(10, 1), block: event).overrunMinutes == 1)
        #expect(preview(.untilBlockEnd, now: at(10, 1), block: event).overrunMinutes == nil)
    }

    @Test func noOverrunWithoutABlockOrWhenTheSessionFits() {
        let event = block(from: at(10, 15), to: at(10, 30))
        #expect(preview(.minutes(25), now: at(10, 0)).overrunMinutes == nil)
        #expect(preview(.minutes(25), now: at(10, 0), block: event).overrunMinutes == nil)
        #expect(preview(.minutes(25), now: at(10, 5), block: event).overrunMinutes == nil)
    }

    @Test func pomodoroOverrunIncludesShortAndFinalBreaksAcrossMidnight() {
        let settings = FocusTimerSettings(workMinutes: 20, shortBreakMinutes: 3, longBreakMinutes: 10, rounds: 3)
        let event = block(from: at(23, 0), to: at(0, 6, day: 8))
        #expect(preview(.pomodoro, now: at(23, 0), block: event, settings: settings).overrunMinutes == 10)
    }

    private func blockLabel(_ preview: FocusStartPreview) -> String? {
        guard var title = preview.blockPreview?.title else { return nil }
        title.locale = locale
        return String(localized: title)
    }

    @Test func refreshesAtClockMinutesAndBlockBoundaries() {
        let event = block(from: at(10, 0, second: 15), to: at(10, 6, second: 30))
        let dates = FocusStartPreview.updates(for: event, from: at(9, 59, second: 50))
        #expect(Array(dates.prefix(5)) == [at(9, 59, second: 50), at(10, 0), at(10, 0, second: 15),
                                           at(10, 0, second: 30), at(10, 1)])
    }

    @Test func blockEndReflectsTheRoundedAndBoundedTimerDuration() {
        let event = block(from: at(9, 0), to: at(12, 0, second: 30))
        let future = preview(.untilBlockEnd, now: at(8, 0), block: event)
        #expect(blockLabel(future) == "Fokusdauer · 120 min" && future.endTime == "10:00")
        let beforeBoundary = preview(.untilBlockEnd, now: at(11, 0, second: 29), block: event)
        #expect(blockLabel(beforeBoundary) == "Zeitblock · 61 min" && beforeBoundary.endTime == "12:01")
        #expect(beforeBoundary.overrunMinutes == 1)
        let atBoundary = preview(.untilBlockEnd, now: at(11, 0, second: 30), block: event)
        #expect(blockLabel(atBoundary) == "Bis Blockende · 60 min" && atBoundary.endTime == "12:00")
        #expect(atBoundary.overrunMinutes == nil)
        let minimum = preview(.untilBlockEnd, now: at(11, 58), block: event)
        #expect(minimum.overrunMinutes == 3)
        let expired = preview(.untilBlockEnd, now: at(12, 1), block: event)
        #expect(blockLabel(expired) == "Fokusdauer · 5 min" && expired.endTime == "12:06")
        #expect(preview(.minutes(15), now: at(11, 0), block: event).endTime == "11:15")
    }

    @Test func midnightShowsTheDateInTheLocalTimeZone() {
        let result = preview(.minutes(15), now: at(23, 45))
        let midnight = at(0, 0, day: 8)
        let expected = midnight.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale,
                                                           calendar: calendar, timeZone: calendar.timeZone))
        #expect(result.endTime == expected)
    }
}
