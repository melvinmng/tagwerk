import Foundation
import Testing
@testable import TagwerkCore

struct FocusCollectionTests {
    /// A Monday-first calendar in UTC, so the tests do not depend on the machine's region.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    private func date(_ day: Int, _ hour: Int = 10) -> Date {
        // November 2026: the 16th is a Monday.
        DateComponents(calendar: calendar, timeZone: calendar.timeZone, year: 2026, month: 11, day: day, hour: hour).date!
    }

    private func session(_ day: Int, hour: Int = 10, _ piece: FocusRewardPiece, minutes: Int)
        -> (endedAt: Date, piece: FocusRewardPiece, focusedSeconds: Int) {
        (date(day, hour), piece, minutes * 60)
    }

    @Test func weeks_groupByWeekAndWeekday() {
        let weeks = FocusCollection.weeks(sessions: [
            session(16, .completed(.three), minutes: 25),
            session(16, hour: 14, .endedEarly(.two), minutes: 12),
            session(18, .completed(.four), minutes: 50),
            session(22, .completed(.one), minutes: 3),
        ], calendar: calendar)
        #expect(weeks.count == 1)
        let week = weeks[0]
        #expect(week.start == date(16, 0))
        #expect(week.days.count == 7)
        // Monday has two bricks in the order the sessions ended; Wednesday one; Sunday (index 6) one.
        #expect(week.days[0].map(\.piece) == [.completed(.three), .endedEarly(.two)])
        #expect(week.days[0].map(\.focusedMinutes) == [25, 12])
        #expect(week.days[2].map(\.piece) == [.completed(.four)])
        #expect(week.days[6].map(\.piece) == [.completed(.one)])
        #expect(week.days[1].isEmpty && week.days[3].isEmpty && week.days[4].isEmpty && week.days[5].isEmpty)
        #expect(week.summary == FocusCollectionSummary(completed: 3, endedEarly: 1))
    }

    @Test func weeks_followTheFirstWeekdayOfTheCalendar() {
        var sunday = calendar
        sunday.firstWeekday = 1
        let weeks = FocusCollection.weeks(sessions: [session(22, .completed(.one), minutes: 3), session(23, .completed(.one), minutes: 3)],
                                          calendar: sunday)
        // Sunday 22 Nov starts a week in a Sunday-first calendar; Monday 23 Nov is its second day.
        #expect(weeks.count == 1)
        #expect(weeks[0].days[0].count == 1 && weeks[0].days[1].count == 1)
    }

    @Test func weeks_newestFirst() {
        let weeks = FocusCollection.weeks(sessions: [
            session(9, .completed(.one), minutes: 5),
            session(23, .completed(.two), minutes: 10),
            session(17, .completed(.three), minutes: 30),
        ], calendar: calendar)
        #expect(weeks.map(\.start) == [date(23, 0), date(16, 0), date(9, 0)])
    }

    @Test func weeks_sumFocusMinutes() {
        let weeks = FocusCollection.weeks(sessions: [
            session(16, .completed(.three), minutes: 25),
            session(17, .endedEarly(.two), minutes: 12),
            session(18, .completed(.four), minutes: 50),
        ], calendar: calendar)
        #expect(weeks[0].focusedMinutes == 87)
        #expect(FocusCollection.weeks(sessions: [], calendar: calendar).isEmpty)
    }

    @Test func dayMinutes_sumSecondsBeforeDroppingTheRemainder() throws {
        let week = try #require(FocusCollection.weeks(sessions: [
            (date(16), .completed(.one), 100),
            (date(16, 11), .endedEarly(.one), 100),
            (date(17), .completed(.one), 100),
        ], calendar: calendar).first)
        #expect(week.days[0].map(\.focusedMinutes) == [1, 1])
        #expect(FocusCollection.dayMinutes(week.days[0]) == 3)
        #expect(FocusCollection.dayMinutes(week.days[1]) == 1)
        #expect(FocusCollection.dayMinutes(week.days[2]) == 0)
        // The weekly total keeps the remainders from both days.
        #expect(week.focusedMinutes == 5)
        #expect(week.summary == FocusCollectionSummary(completed: 2, endedEarly: 1))
    }

    @Test func sessionDetails_followEndTimeAcrossMidnightAndKeepInputOrderForTies() throws {
        let start = date(15, 23)
        let midnight = date(16, 0)
        let weeks = FocusCollection.weeks(sessionDetails: [
            (date(16, 9), date(16), "Draft", .completed(.three), 1500),
            (start, midnight, "Notes", .endedEarly(.one), 100),
            (date(16, 8), date(16), "", .completed(.two), 600),
        ], calendar: calendar)
        #expect(weeks.count == 1)
        let week = try #require(weeks.first)
        #expect(week.start == midnight)
        let day = week.days[0]
        #expect(day.map(\.title) == ["Notes", "Draft", ""])
        #expect(day.map(\.piece) == [.endedEarly(.one), .completed(.three), .completed(.two)])
        let first = try #require(day.first)
        #expect(first.start == start)
        #expect(first.endedAt == midnight)
        #expect(first.focusedSeconds == 100)
    }

    @Test func search_findsPartialTitlesAcrossWeeksAndSumsOnlyMatchingSeconds() throws {
        let weeks = FocusCollection.weeks(sessionDetails: [
            (date(16, 9), date(16), "Café", .completed(.one), 110),
            (date(23, 9), date(23), "Café visits", .endedEarly(.one), 110),
            (date(23, 10), date(23, 11), "Other", .completed(.four), 3000),
            (date(23, 11), date(23, 12), "Plan café menu", .completed(.one), 110),
            (date(24, 9), date(24), "Café", .completed(.one), 110),
        ], calendar: calendar)
        let matches = try #require(FocusCollection.search(in: weeks, query: "  cAFé\n", title: \.title))
        #expect(matches.map(\.endedAt) == [date(24), date(23, 12), date(23), date(16)])
        #expect(matches.map(\.title) == ["Café", "Plan café menu", "Café visits", "Café"])
        #expect(FocusCollection.totalMinutes(matches) == 7)
    }

    @Test func searchPeriod_usesEndWeekAcrossNewYearAndSumsOnlyMatches() throws {
        let january = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))
        let monday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28)))
        let sunday = monday.addingTimeInterval(-60)
        let weeks = FocusCollection.weeks(sessionDetails: [
            (nil, sunday, "Notes Sunday", .completed(.one), 480),
            (sunday, monday, "Notes Monday", .endedEarly(.one), 60),
            (nil, january, "Notes January", .completed(.one), 120),
            (nil, january, "Other", .completed(.two), 600)
        ], calendar: calendar)

        func matches(_ period: FocusCollection.SearchPeriod) throws -> [FocusBrick] {
            let selected = period.weeks(in: weeks, now: january, calendar: calendar)
            return try #require(FocusCollection.search(in: selected, query: "notes", title: \.title))
        }

        let current = try matches(.thisWeek)
        #expect(current.map(\.title) == ["Notes January", "Notes Monday"])
        #expect(FocusCollection.totalMinutes(current) == 3)
        let previous = try matches(.lastWeek)
        #expect(previous.map(\.title) == ["Notes Sunday"])
        #expect(FocusCollection.totalMinutes(previous) == 8)
        let all = try matches(.all)
        #expect(all == current + previous)
        #expect(FocusCollection.totalMinutes(all) == 11)
    }

    @Test func searchPeriod_doesNotSubstituteTheLastPopulatedWeek() {
        let weeks = FocusCollection.weeks(sessions: [session(2, .completed(.one), minutes: 5)], calendar: calendar)
        for period in [FocusCollection.SearchPeriod.thisWeek, .lastWeek] {
            #expect(period.weeks(in: weeks, now: date(16), calendar: calendar).isEmpty)
        }
    }

    @Test func search_distinguishesNoMatchesFromClearingTheQuery() throws {
        let weeks = FocusCollection.weeks(sessionDetails: [
            (nil, date(16), "Notes", .completed(.one), 100),
            (nil, date(23), "", .endedEarly(.one), 100),
        ], calendar: calendar)
        let none = try #require(FocusCollection.search(in: weeks, query: "missing", title: \.title))
        #expect(none.isEmpty)
        #expect(FocusCollection.totalMinutes(none) == 0)
        for query in ["", " \n\t"] {
            #expect(FocusCollection.search(in: weeks, query: query, title: \.title) == nil)
        }
        let free = FocusCollection.search(in: weeks, query: "FREE") { $0.title.isEmpty ? "Free focus" : $0.title }
        #expect(free?.map(\.endedAt) == [date(23)])
    }

    @Test func heights_followTheStage() {
        let bricks = FocusRewardStage.allCases.map { FocusBrick(piece: .completed($0), focusedMinutes: $0.minimumMinutes) }
        #expect(FocusCollection.heights(of: bricks, available: 1000) == [8, 14, 22, 32, 44])
        #expect(FocusCollection.heights(of: [], available: 100).isEmpty)
        // Early-ended bricks keep the height of their stage.
        #expect(FocusCollection.heights(of: [FocusBrick(piece: .endedEarly(.four), focusedMinutes: 30)], available: 100) == [32])
    }

    @Test func heights_shrinkWhenTheColumnOverflows() {
        let bricks = Array(repeating: FocusBrick(piece: .completed(.five), focusedMinutes: 90), count: 8)
        let heights = FocusCollection.heights(of: bricks, available: 200)
        let used = heights.reduce(0, +) + FocusCollection.brickSpacing * 7
        #expect(abs(used - 200) < 0.001)
        // The bricks shrink together: the ratio between stages stays.
        let mixed = [FocusBrick(piece: .completed(.five), focusedMinutes: 90), FocusBrick(piece: .completed(.one), focusedMinutes: 1)]
        let small = FocusCollection.heights(of: mixed, available: 30)
        #expect(abs(small[0] / small[1] - 44.0 / 8.0) < 0.001)
        #expect(small.reduce(0, +) + FocusCollection.brickSpacing <= 30.001)
    }
}
