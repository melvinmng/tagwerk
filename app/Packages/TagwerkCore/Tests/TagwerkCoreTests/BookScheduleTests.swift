import Testing
@testable import TagwerkCore

struct BookScheduleTests {
    @Test func balancedSessionsAndDeadlines() throws {
        let plan = try #require(BookSchedule(starts: [1, 9, 25, 41], last: 48))
        #expect(plan.sessions(after: 0, budget: 8) == [1...8, 9...16, 17...24, 25...32, 33...40, 41...48])
        #expect(plan.sessions(after: 12, budget: 8).first == 13...18)
        #expect(plan.budget(after: 0, days: 6) == 8)
        #expect(plan.budget(after: 0, days: 3) == nil)
        #expect(plan.sessions(after: 48, budget: 8).isEmpty)
        #expect(BookSchedule(starts: [1, 1], last: 12) == nil)
        #expect(BookSchedule(starts: [2, 1], last: 12) == nil)
        #expect(BookSchedule(starts: [0], last: 12) == nil)
    }

    @Test func sessionsAlwaysCoverTheUnreadPages() throws {
        let plan = try #require(BookSchedule(starts: [3, 10, 27], last: 42))
        for page in 2..<42 {
            for budget in 1...42 {
                let sessions = plan.sessions(after: page, budget: budget)
                #expect(sessions.flatMap { Array($0) } == Array((page + 1)...42))
                #expect(sessions.allSatisfy { $0.count <= budget })
            }
        }
    }
}
