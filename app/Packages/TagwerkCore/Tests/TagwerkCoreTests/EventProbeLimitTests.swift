import Testing
@testable import TagwerkCore

/// The limit of a task for the event probe: the earlier of its due date and its anchor.
struct EventProbeLimitTests {
    private func limit(_ day: Int, _ time: (Int, Int)? = nil) -> DueDate {
        DueDate(year: 2026, month: 11, day: day, hour: time?.0, minute: time?.1)
    }

    @Test func earlierDayWins() {
        #expect(earlierLimit(limit(21), limit(20, (12, 0))) == limit(20, (12, 0)))
        #expect(earlierLimit(limit(20, (12, 0)), limit(21)) == limit(20, (12, 0)))
    }

    @Test func aTimeIsEarlierThanTheWholeSameDay() {
        #expect(earlierLimit(limit(20), limit(20, (12, 0))) == limit(20, (12, 0)))
        #expect(earlierLimit(limit(20, (12, 0)), limit(20)) == limit(20, (12, 0)))
    }

    @Test func missingLimitsAreNoLimit() {
        #expect(earlierLimit(nil, nil) == nil)
        #expect(earlierLimit(limit(20), nil) == limit(20))
        #expect(earlierLimit(nil, limit(20, (9, 30))) == limit(20, (9, 30)))
    }

    @Test func equalLimitsStayTheSame() {
        #expect(earlierLimit(limit(20, (9, 30)), limit(20, (9, 30))) == limit(20, (9, 30)))
    }
}
