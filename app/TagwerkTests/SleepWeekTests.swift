import Foundation
import HealthBridge
import Testing
@testable import Tagwerk

struct SleepWeekTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func week(_ nights: [Night] = [], _ samples: [HealthSleepInterval] = []) -> SleepWeek {
        SleepWeek(nights: nights, samples: samples, endingIn: date(11, 16)..<date(11, 23), calendar: calendar, now: date(11, 23))
    }

    @Test func clockChangesUseElapsedTimeAndLocalWakeClocks() {
        for (month, day, hours) in [(3, 29, 7), (10, 25, 9)] {
            let first = Night(start: date(month, day - 2, 23), end: date(month, day - 1, 7), snores: nil)
            let second = Night(start: date(month, day - 1, 23), end: date(month, day, 7), snores: nil)
            let figures = SleepWeek(nights: [first, second], samples: [], endingIn: date(month, day - 1)..<date(month, day + 1),
                                    calendar: calendar, now: date(month, day + 1))
            #expect(figures.inBed?.days == 2)
            #expect((figures.inBed?.meanDuration ?? -1) == Double(8 + hours) * 1800)
            #expect(figures.inBed?.meanWakeChangeMinutes == 0)
            #expect(figures.asleep == nil)
        }
    }

    @Test func travelUsesRecordedZoneForClockButReportZoneForWeekAndDay() {
        let berlin = Night(start: date(11, 15, 23), end: date(11, 16, 7), snores: nil, timeZoneID: "Europe/Berlin")
        let york = Night(start: date(11, 17, 5), end: date(11, 17, 13), snores: nil, timeZoneID: "America/New_York")
        #expect(week([berlin, york]).inBed?.meanWakeChangeMinutes == 0)
        let late = Night(start: date(11, 18, 19), end: date(11, 18, 23, 55), snores: nil)
        let early = Night(start: date(11, 19, 0, 1), end: date(11, 19, 0, 5), snores: nil)
        #expect(week([late, early]).inBed?.meanWakeChangeMinutes == 10)
        #expect(week([berlin, early]).inBed?.meanWakeChangeMinutes == nil)
    }

    @Test func unionAcrossDevicesExcludesAwakeOnlyFromSleep() {
        let night = Night(start: date(11, 15, 22), end: date(11, 16, 7), snores: nil)
        let samples: [HealthSleepInterval] = [
            .init(state: .inBed, start: date(11, 15, 23), end: date(11, 16, 8)),
            .init(state: .asleep, start: date(11, 15, 23), end: date(11, 16, 6)),
            .init(state: .asleep, start: date(11, 16, 3), end: date(11, 16, 7)),
            .init(state: .awake, start: date(11, 16, 1), end: date(11, 16, 1, 45)),
            .init(state: .awake, start: date(11, 16, 1, 15), end: date(11, 16, 2)),
            .init(state: .asleep, start: date(11, 16, 9), end: date(11, 16, 8))
        ]
        let figures = week([night, night], samples + samples.reversed())
        #expect((figures.inBed?.meanDuration ?? -1) == 10 * 3600)
        #expect((figures.asleep?.meanDuration ?? -1) == 7 * 3600)
        #expect(figures.asleep?.days == 1)
        #expect(week([], samples.filter { $0.state == .awake }).isEmpty)
        #expect(week([], [.init(state: .awake, start: night.start, end: night.end),
                          .init(state: .asleep, start: night.start, end: night.end)]).isEmpty)
    }

    @Test func assignsWholeEpisodeByLastWakeBeforeFilteringAndIgnoresIncompleteRecords() {
        let monday = date(11, 16)
        let next = date(11, 23)
        let exact = Night(start: date(11, 15, 22), end: monday, snores: nil)
        let excluded = Night(start: date(11, 22, 21), end: next, snores: nil)
        let samples: [HealthSleepInterval] = [
            .init(state: .asleep, start: date(11, 15, 22), end: date(11, 15, 23, 50)),
            .init(state: .asleep, start: date(11, 16, 0, 10), end: date(11, 16, 6)),
            .init(state: .asleep, start: date(11, 22, 23), end: next),
            .init(state: .asleep, start: next, end: date(11, 23, 7))
        ]
        let figures = week([exact, excluded], samples)
        #expect((figures.inBed?.meanDuration ?? -1) == 7200)
        #expect((figures.asleep?.meanDuration ?? -1) == 460 * 60)
        #expect(SleepWeek(nights: [excluded], samples: samples, endingIn: monday..<next,
                          calendar: calendar, now: date(11, 16, 5)).isEmpty)
    }

    @Test func napContributesToDurationButNotMainWakeTime() {
        let nights = [
            Night(start: date(11, 15, 23), end: date(11, 16, 7), snores: nil),
            Night(start: date(11, 16, 14), end: date(11, 16, 15), snores: nil),
            Night(start: date(11, 17), end: date(11, 17, 7, 30), snores: nil)
        ]
        let figures = week(nights)
        #expect(figures.inBed?.days == 2)
        #expect((figures.inBed?.meanDuration ?? -1) == 495 * 60)
        #expect(figures.inBed?.meanWakeChangeMinutes == 30)
    }
}
