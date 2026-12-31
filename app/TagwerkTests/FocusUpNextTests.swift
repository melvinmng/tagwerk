import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct FocusUpNextTests {
    private let sessionID = UUID()
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()
    private var dayStart: Date { PlanDay(year: 2027, month: 1, day: 15).startDate(in: calendar) }

    private func date(_ minutes: Int) -> Date { dayStart.addingTimeInterval(TimeInterval(minutes * 60)) }

    private func event(_ id: String, _ title: String, from: Int, to: Int) -> CalendarEvent {
        CalendarEvent(id: id, externalID: nil, calendarID: "cal", title: title, start: date(from), end: date(to),
                      isAllDay: false, url: nil, isBusy: true, version: "1")
    }

    private func block(_ id: String, from: Int, to: Int) -> TimelineRow {
        .block(event(id, "Bericht schreiben", from: from, to: to), TaskID(source: .local, rawValue: id))
    }

    private func departure(_ eventID: String, at start: Int, minutes: Int) -> TimelineRow {
        .travel(TravelSegment(eventID: eventID, range: start..<(start + minutes), minutes: minutes, origin: .home))
    }

    private var timeline: [TimelineRow] {
        [.event(event("a", "Mittag mit Jana", from: 13 * 60, to: 14 * 60)),
         block("b", from: 14 * 60, to: 15 * 60),
         .gap(15 * 60..<(15 * 60 + 5)),
         departure("c", at: 15 * 60 + 5, minutes: 25),
         .event(event("c", "Zahnarzt", from: 15 * 60 + 30, to: 16 * 60 + 30))]
    }

    @Test func rows_startWithTheBlockEnd() {
        let rows = FocusUpNext.make(timeline: timeline, blockEventID: "b", nowMinutes: 14 * 60 + 32, dayStart: dayStart).rows
        #expect(rows.map(\.startMinutes) == [15 * 60, 15 * 60 + 5, 15 * 60 + 30])
        #expect(rows.first?.kind == .blockEnd(title: "Bericht schreiben"))
    }

    @Test func rows_includeDepartures() {
        let rows = FocusUpNext.make(timeline: timeline, blockEventID: "b", nowMinutes: 14 * 60 + 32, dayStart: dayStart).rows
        #expect(rows[1].kind == .departure(minutes: 25))
        #expect(rows[2].kind == .entry(title: "Zahnarzt", endMinutes: 16 * 60 + 30))
    }

    @Test func rows_skipGapsAndPastEntries() {
        let rows = FocusUpNext.make(timeline: timeline + [.lunch(startMinutes: 14 * 60 + 40, minutes: 20)], blockEventID: nil,
                                    nowMinutes: 14 * 60 + 32, dayStart: dayStart).rows
        // The lunch row, the past event "Mittag mit Jana", the running block and the gap are not listed.
        #expect(rows.map(\.startMinutes) == [15 * 60 + 5, 15 * 60 + 30])
        #expect(rows.allSatisfy { if case .blockEnd = $0.kind { false } else { true } })
    }

    @Test func rows_respectTheLimit() {
        let rows = FocusUpNext.make(timeline: timeline, blockEventID: "b", nowMinutes: 14 * 60 + 32, dayStart: dayStart, limit: 2).rows
        #expect(rows.count == 2)
        #expect(FocusUpNext.make(timeline: timeline, blockEventID: "b", nowMinutes: 23 * 60, dayStart: dayStart).rows.isEmpty)
    }

    private func request(at date: Date, revision: Int = 0, active: Bool = true) -> FocusSchedule.Request? {
        FocusSchedule.Request(sessionID: sessionID, date: date, calendar: calendar, planRevision: revision, isActive: active)
    }

    @Test func refreshKey_ignoresTicksButTracksActivitySessionAndPlan() {
        let now = date(14 * 60)
        let current = request(at: now)
        #expect(current != nil)
        #expect(request(at: now.addingTimeInterval(1)) == current)
        #expect(request(at: date(23 * 60 + 59)) == current)
        #expect(request(at: now, active: false) == nil)
        #expect(request(at: now, revision: 1) != current)
        #expect(FocusSchedule.Request(sessionID: UUID(), date: now, calendar: calendar, planRevision: 0, isActive: true) != current)
    }

    @Test @MainActor func departure_remainsVisibleBeyondThreeShortAppointments() async {
        let schedule = FocusSchedule()
        let now = date(540)
        let current = request(at: now)
        await schedule.refresh(current) { _ in
            [.event(event("a", "Check-in", from: 545, to: 550)),
             .event(event("b", "Call", from: 550, to: 555)),
             .event(event("c", "Review", from: 555, to: 560)),
             .event(event("d", "Update", from: 560, to: 565)),
             departure("e", at: 570, minutes: 30),
             .event(event("e", "Workshop", from: 600, to: 660))]
        }

        let upcoming = schedule.upNext(for: current, blockEventID: nil, at: now)
        #expect(upcoming.rows.map(\.startMinutes) == [545, 550, 555])
        #expect(upcoming.departure == FocusUpNextRow(startMinutes: 570, kind: .departure(minutes: 30)))
        #expect(schedule.upNext(for: current, blockEventID: nil, at: date(571)).departure == nil)
    }

    @Test @MainActor func midnight_hidesOldRowsAndReadsTheNewDay() async {
        let schedule = FocusSchedule()
        let midnight = date(24 * 60)
        let before = request(at: midnight.addingTimeInterval(-1))
        let after = request(at: midnight)
        await schedule.refresh(before) { _ in [block("b", from: 23 * 60, to: 24 * 60 + 10)] }
        #expect(before != after)
        #expect(schedule.upNext(for: before, blockEventID: "b", at: midnight.addingTimeInterval(-1)).rows.count == 1)
        #expect(schedule.upNext(for: after, blockEventID: "b", at: midnight).rows.isEmpty)
        await schedule.refresh(after) { day in
            #expect(day == PlanDay(year: 2027, month: 1, day: 16))
            return [departure("a", at: 5, minutes: 10),
                    .event(event("a", "Zug", from: 24 * 60 + 15, to: 24 * 60 + 45))]
        }
        #expect(schedule.upNext(for: after, blockEventID: nil, at: midnight).rows.map(\.startMinutes) == [5, 15])
    }

    @Test @MainActor func returnToForeground_replacesDepartureAndEventEvenWhenPreviousReadFinishesLast() async {
        let schedule = FocusSchedule()
        let now = date(14 * 60 + 32)
        let current = request(at: now)
        await schedule.refresh(current) { _ in
            await schedule.refresh(request(at: now, active: false)) { _ in
                Issue.record("An inactive timer must not read the plan.")
                return []
            }
            await schedule.refresh(current) { _ in
                [departure("c", at: 16 * 60, minutes: 15),
                 .event(event("c", "Zahnarzt", from: 16 * 60 + 15, to: 17 * 60))]
            }
            return timeline
        }
        let upcoming = schedule.upNext(for: current, blockEventID: nil, at: now)
        let rows = upcoming.rows
        #expect(upcoming.departure == rows.first)
        #expect(rows.map(\.startMinutes) == [16 * 60, 16 * 60 + 15])
        #expect(rows.first?.kind == .departure(minutes: 15))
        #expect(schedule.upNext(for: current, blockEventID: nil, at: date(16 * 60 + 1)).rows.count == 1)
    }

    @Test @MainActor func planChange_hidesPreviousRowsAndClearsDeletedAppointments() async {
        let schedule = FocusSchedule()
        let now = date(14 * 60 + 32)
        let initial = request(at: now)
        let changed = request(at: now, revision: 1)
        await schedule.refresh(initial) { _ in timeline }
        #expect(schedule.upNext(for: initial, blockEventID: nil, at: now).rows.count == 2)
        #expect(schedule.upNext(for: changed, blockEventID: nil, at: now).rows.isEmpty)
        #expect(schedule.upNext(for: changed, blockEventID: nil, at: now).departure == nil)
        await schedule.refresh(changed) { _ in [] }
        #expect(schedule.upNext(for: changed, blockEventID: nil, at: now).rows.isEmpty)
    }

    @Test @MainActor func cancelledRead_doesNotPublishRows() async {
        let schedule = FocusSchedule()
        let now = date(14 * 60 + 32)
        let current = request(at: now)
        let read = Task { @MainActor in
            await schedule.refresh(current) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return timeline
            }
        }
        await read.value
        #expect(schedule.upNext(for: current, blockEventID: nil, at: now).rows.isEmpty)
    }
}
