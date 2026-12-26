import Foundation
import Testing
@testable import TagwerkCore

struct NowMarkerTests {
    let calendar = makeCalendar()
    let today = PlanDay(year: 2026, month: 11, day: 19)

    private func appointment(_ start: Int, _ end: Int, allDay: Bool = false) -> CalendarEvent {
        let midnight = today.startDate(in: calendar)
        return CalendarEvent(id: "\(start)", externalID: nil, calendarID: "work", title: "Appointment",
                             start: midnight.addingTimeInterval(TimeInterval(start * 60)),
                             end: midnight.addingTimeInterval(TimeInterval(end * 60)),
                             isAllDay: allDay, url: nil, isBusy: true, version: "1")
    }

    @Test func gridOpensAtCurrentMinuteUnlessATimedEntryIsRunning() {
        let start = today.startDate(in: calendar)
        let now = start.addingTimeInterval(630 * 60)
        var cancelled = appointment(480, 720)
        cancelled.isCancelled = true
        let inactive = [appointment(0, 1440, allDay: true), cancelled, appointment(540, 630), appointment(631, 720)]
        #expect(NowMarker.gridOpeningMinutes(now: now, events: inactive, dayStart: start) == 630)
        let overlapping = inactive + [appointment(630, 690), appointment(615, 660), appointment(600, 645)]
        #expect(NowMarker.gridOpeningMinutes(now: now, events: overlapping, dayStart: start) == 600)
        #expect(NowMarker.gridOpeningMinutes(now: start, events: [appointment(-60, 30)], dayStart: start) == 0)
        let lastSecond = start.addingTimeInterval(24 * 3600 - 1)
        #expect(NowMarker.gridOpeningMinutes(now: lastSecond, events: [], dayStart: start) == 1439)
        #expect(NowMarker.gridOpeningMinutes(now: lastSecond, events: [appointment(1380, 1440)], dayStart: start) == 1380)
    }

    @Test func gridDistinguishesRepeatedHour() {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let start = PlanDay(year: 2026, month: 10, day: 25).startDate(in: berlin)
        let secondOccurrence = start.addingTimeInterval(210 * 60)
        #expect(berlin.component(.hour, from: secondOccurrence) == 2)
        #expect(NowMarker.gridOpeningMinutes(now: secondOccurrence, events: [], dayStart: start) == 210)
    }

    @Test func gridIncludesTheLastMinuteOfShortAndLongLocalDays() {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        for (month, day, hours) in [(3, 29, 23), (10, 25, 25)] {
            let date = PlanDay(year: 2026, month: month, day: day)
            let now = date.date(wallMinutes: 23 * 60 + 59, calendar: berlin)
            let minutes = NowMarker.gridOpeningMinutes(now: now, events: [], dayStart: date.startDate(in: berlin))
            #expect(minutes == hours * 60 - 1)
            #expect(minutes == date.dayLengthMinutes(in: berlin) - 1)
        }
    }

    @Test func alignsOnOpening_firstOpenOnToday_aligns() {
        #expect(NowMarker.alignsOnOpening(openedDay: nil, shownDay: today, today: today))
        #expect(NowMarker.alignsOnOpening(openedDay: today, shownDay: today, today: today))
    }

    @Test func alignsOnOpening_firstOpenOnAnotherDay_doesNot() {
        let tomorrow = today.adding(days: 1, calendar: calendar)
        #expect(!NowMarker.alignsOnOpening(openedDay: nil, shownDay: tomorrow, today: today))
    }

    @Test func alignsOnOpening_afterPagingToTodayFromAnotherDay_doesNot() {
        let yesterday = today.adding(days: -1, calendar: calendar)
        #expect(!NowMarker.alignsOnOpening(openedDay: yesterday, shownDay: today, today: today))
    }

    @Test func alignsOnOpening_afterPagingAwayFromToday_doesNot() {
        let tomorrow = today.adding(days: 1, calendar: calendar)
        #expect(!NowMarker.alignsOnOpening(openedDay: today, shownDay: tomorrow, today: today))
    }

    @Test func minutes_today_returnsMinutesSinceMidnight() {
        let now = instant(2026, 11, 19, 14, 32)
        #expect(NowMarker.minutes(now: now, day: today, calendar: calendar) == 14 * 60 + 32)
    }

    @Test func minutes_otherDay_isNil() {
        let now = instant(2026, 11, 19, 14, 32)
        #expect(NowMarker.minutes(now: now, day: today.adding(days: 1, calendar: calendar), calendar: calendar) == nil)
        #expect(NowMarker.minutes(now: now, day: today.adding(days: -1, calendar: calendar), calendar: calendar) == nil)
    }

    @Test func minutes_justAfterMidnight_belongsToTheNewDay() {
        // 23:59 is still the old day, 00:00 already the next: the line leaves the old day at midnight.
        let before = instant(2026, 11, 19, 23, 59)
        let after = instant(2026, 11, 20, 0, 0)
        #expect(NowMarker.minutes(now: before, day: today, calendar: calendar) == 1439)
        #expect(NowMarker.minutes(now: after, day: today, calendar: calendar) == nil)
        #expect(NowMarker.minutes(now: after, day: PlanDay(year: 2026, month: 11, day: 20), calendar: calendar) == 0)
    }

    @Test func minutes_onDaylightSavingDay_usesWallClock() {
        // 2026-03-29: clocks jump from 02:00 to 03:00 in Berlin; 10:30 wall clock is 9.5 elapsed hours after midnight.
        let day = PlanDay(year: 2026, month: 3, day: 29)
        let now = instant(2026, 3, 29, 10, 30)
        #expect(NowMarker.minutes(now: now, day: day, calendar: calendar) == 10 * 60 + 30)
    }

    @Test func position_outsideShownRange_isNil() {
        let shown = 480..<1140
        #expect(NowMarker.position(nowMinutes: 479, shown: shown) == nil)
        #expect(NowMarker.position(nowMinutes: 1140, shown: shown) == nil)
        #expect(NowMarker.position(nowMinutes: 0, shown: shown) == nil)
    }

    @Test func position_insideRange_returnsMinutes() {
        #expect(NowMarker.position(nowMinutes: 480, shown: 480..<1140) == 480)
        #expect(NowMarker.position(nowMinutes: 872, shown: 480..<1140) == 872)
    }

    @Test func insertionIndex_beforeFirstFutureRow() {
        // 09:00, 11:00, 15:00 and it is 12:00: the line goes before the 15:00 row.
        #expect(NowMarker.insertionIndex(rowStarts: [540, 660, 900], nowMinutes: 720) == 2)
    }

    @Test func insertionIndex_afterRunningRow() {
        // The 11:00 row is running at 11:30; the line stays after it, before the 15:00 row.
        #expect(NowMarker.insertionIndex(rowStarts: [540, 660, 900], nowMinutes: 690) == 2)
        // A row that starts exactly now counts as running.
        #expect(NowMarker.insertionIndex(rowStarts: [540, 660, 900], nowMinutes: 660) == 2)
    }

    @Test func insertionIndex_afterAllRows_isCount() {
        #expect(NowMarker.insertionIndex(rowStarts: [540, 660, 900], nowMinutes: 1200) == 3)
    }

    @Test func insertionIndex_beforeAllRows_isZero() {
        #expect(NowMarker.insertionIndex(rowStarts: [540, 660], nowMinutes: 300) == 0)
    }

    @Test func insertionIndex_emptyList_isZero() {
        #expect(NowMarker.insertionIndex(rowStarts: [], nowMinutes: 720) == 0)
    }

    @Test func scrollTarget_putsNowAtAThirdOfTheViewport() {
        // Grid 08:00-19:00, 64 pt per hour, now 14:00: 6 h * 64 + 8 inset + 200 canvas top = 592; minus 600/3.
        let offset = NowMarker.scrollTarget(nowMinutes: 840, shown: 480..<1140, hourHeight: 64, inset: 8,
                                            canvasTop: 200, viewportHeight: 600)
        #expect(offset == 392)
    }

    @Test func scrollTarget_clampsAtTop() {
        let offset = NowMarker.scrollTarget(nowMinutes: 490, shown: 480..<1140, hourHeight: 64, inset: 8,
                                            canvasTop: 100, viewportHeight: 900)
        #expect(offset == 0)
    }

    // MARK: Running entry (PL2b, PL3c)

    @Test func isRunning_startInclusive_endExclusive() {
        let range = 600..<660
        #expect(!NowMarker.isRunning(range: range, nowMinutes: 599))
        #expect(NowMarker.isRunning(range: range, nowMinutes: 600))
        #expect(NowMarker.isRunning(range: range, nowMinutes: 659))
        #expect(!NowMarker.isRunning(range: range, nowMinutes: 660))
    }

    @Test func isRunning_otherDay_isFalse() {
        #expect(!NowMarker.isRunning(range: 600..<660, nowMinutes: nil))
    }

    @Test func remainingMinutes_roundsUp() {
        #expect(NowMarker.remainingMinutes(range: 600..<660, nowMinutes: 632) == 28)
        #expect(NowMarker.remainingMinutes(range: 600..<660, nowMinutes: 600) == 60)
        // The last running minute still says one minute, never zero.
        #expect(NowMarker.remainingMinutes(range: 600..<660, nowMinutes: 659) == 1)
        #expect(NowMarker.remainingMinutes(range: 600..<660, nowMinutes: 700) == 1)
    }

    // MARK: Aligning again (PL4b)

    @Test func realignsOnReturn_after30Minutes() {
        let hidden = instant(2026, 11, 19, 10, 0)
        #expect(NowMarker.realignsOnReturn(hiddenSince: hidden, now: instant(2026, 11, 19, 10, 30)))
        #expect(NowMarker.realignsOnReturn(hiddenSince: hidden, now: instant(2026, 11, 19, 14, 0)))
    }

    @Test func realignsOnReturn_before30Minutes_isFalse() {
        let hidden = instant(2026, 11, 19, 10, 0)
        #expect(!NowMarker.realignsOnReturn(hiddenSince: hidden, now: instant(2026, 11, 19, 10, 29)))
    }

    @Test func realignsOnReturn_neverHidden_isFalse() {
        #expect(!NowMarker.realignsOnReturn(hiddenSince: nil, now: instant(2026, 11, 19, 10, 0)))
    }

    @Test func openingMinutes_prefersFirstEntry() {
        #expect(NowMarker.openingMinutes(firstEntryStart: 600, workStart: 540) == 600)
        #expect(NowMarker.openingMinutes(firstEntryStart: nil, workStart: 540) == 540)
        #expect(NowMarker.openingMinutes(firstEntryStart: nil, workStart: nil) == nil)
    }

    // MARK: Which block carries the focus button (FO4b)

    @Test func focusBlockIndex_prefersTheRunningBlock() {
        let blocks = [540..<600, 600..<660, 720..<780]
        #expect(NowMarker.focusBlockIndex(blockRanges: blocks, nowMinutes: 630) == 1)
        // Of two blocks running at once, the one that started first.
        #expect(NowMarker.focusBlockIndex(blockRanges: [600..<700, 630..<660], nowMinutes: 640) == 0)
    }

    @Test func focusBlockIndex_elseTheNext() {
        let blocks = [540..<600, 720..<780, 840..<900]
        // Between two blocks: the next one that starts after now.
        #expect(NowMarker.focusBlockIndex(blockRanges: blocks, nowMinutes: 650) == 1)
        // Before the first.
        #expect(NowMarker.focusBlockIndex(blockRanges: blocks, nowMinutes: 500) == 0)
        // The end of a block is no longer "running": the next one carries the button.
        #expect(NowMarker.focusBlockIndex(blockRanges: blocks, nowMinutes: 600) == 1)
        // Independent of the order of the list.
        #expect(NowMarker.focusBlockIndex(blockRanges: [840..<900, 540..<600], nowMinutes: 650) == 0)
    }

    @Test func focusBlockIndex_otherDay_isNil() {
        #expect(NowMarker.focusBlockIndex(blockRanges: [540..<600], nowMinutes: nil) == nil)
    }

    @Test func focusBlockIndex_noBlockLeft_isNil() {
        #expect(NowMarker.focusBlockIndex(blockRanges: [540..<600], nowMinutes: 700) == nil)
        #expect(NowMarker.focusBlockIndex(blockRanges: [], nowMinutes: 700) == nil)
    }
}
