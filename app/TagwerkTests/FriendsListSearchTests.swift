import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct FriendsListSearchTests {
    private let sections: FriendLampSections = {
        let calendar = testCalendar()
        let today = PlanDay(year: 2026, month: 11, day: 18)
        func friend(_ sortName: String, metDaysAgo days: Int? = nil, paused: Bool = false) -> FriendLampInput {
            let contacts = days.map { [FriendContact(day: today.adding(days: -$0, calendar: calendar), kind: .met)] } ?? []
            return FriendLampInput(sortName: sortName, rhythmDays: 14, contacts: contacts, isPaused: paused)
        }
        return FriendLamp.sections([
            friend("Müller Nina", metDaysAgo: 16), friend("Müller David", metDaysAgo: 20),
            friend("Weber Ben", metDaysAgo: 19), friend("Müller Zoë", metDaysAgo: 21),
            friend("Müller Alex", metDaysAgo: 18), friend("Müller Lea", metDaysAgo: 12),
            friend("Müller Tim", metDaysAgo: 2), friend("Müller Sophie"), friend("Müller Mara", paused: true)
        ], today: today, calendar: calendar)
    }()

    @Test func matchesKeepEveryLampGroupAndTheOriginalOrderBeyondTheLimit() {
        let hits = sections.matchingNames("mULLer")
        #expect(hits.now.map(\.input.sortName) == ["Müller Zoë", "Müller David", "Müller Alex", "Müller Nina"])
        #expect(hits.soon == sections.soon)
        #expect(hits.fine == sections.fine)
        #expect(hits.open == sections.open)
        #expect(hits.paused == sections.paused)
    }

    @Test func allNamePartsMustMatchTheSamePersonInEitherOrder() {
        let hits = sections.matchingNames("  ZOE  müll\n")
        #expect(hits.now.map(\.input.sortName) == ["Müller Zoë"])
        #expect(hits == sections.matchingNames("MULL zoe"))
        #expect(sections.matchingNames("muller ben").isEmpty)
        let paused = sections.matchingNames("Mara")
        #expect(!paused.isEmpty)
        #expect(paused == FriendLampSections(paused: sections.paused))
    }

    @Test func blankSearchRestoresAllSections() {
        #expect(sections.matchingNames("") == sections)
        #expect(sections.matchingNames(" \n\t ") == sections)
    }
}
