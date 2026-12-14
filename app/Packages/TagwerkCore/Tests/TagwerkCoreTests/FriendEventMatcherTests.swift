import Foundation
import Testing
@testable import TagwerkCore

struct FriendEventMatcherTests {
    private let tim = FriendName(id: UUID(), givenName: "Tim", familyName: "Krüger")
    private let otherTim = FriendName(id: UUID(), givenName: "Tim", familyName: "Berg")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let calendar = Calendar(identifier: .gregorian)

    private func event(_ title: String, id: String = "test", daysAgo: Int = 3, calendarID: String = "personal", isBusy: Bool = true)
        -> CalendarEvent {
        let start = calendar.date(byAdding: .day, value: -daysAgo, to: now)!
        return CalendarEvent(id: id, externalID: nil, calendarID: calendarID, title: title, start: start,
                             end: start.addingTimeInterval(3600), isAllDay: false, url: nil, isBusy: isBusy, version: "1")
    }

    private func matches(
        _ events: [CalendarEvent], people: [FriendName]? = nil, dismissed: Set<FriendEventPair> = [],
        recorded: Set<FriendEventPair> = [], metDays: [UUID: Set<PlanDay>] = [:]
    ) -> [FriendEventSuggestion] {
        FriendEventMatcher.suggestions(events: events, friends: people ?? [tim], now: now, calendar: calendar,
                                       excludedCalendarIDs: ["plan"], dismissed: dismissed, recorded: recorded, metDays: metDays)
    }

    @Test func fullNameDisambiguatesFriendsWithTheSameGivenName() {
        #expect(matches([event("Bouldern mit Tim")], people: [tim, otherTim]).isEmpty)
        #expect(matches([event("Bouldern mit TIM KRUGER")], people: [tim, otherTim]).map(\.friendID) == [tim.id])
    }

    @Test(arguments: [
        ("Bouldern mit Tim", true), ("Tim: Kino", true), ("Tim2", false), ("Timing", false),
        ("Max. Abgabe", false), ("Kino mit Max.", true), ("Frühstück mit rene", true)
    ])
    func matchesWholeWordsWithoutTreatingAnAbbreviationAsAName(example: (String, Bool)) {
        let max = FriendName(id: UUID(), givenName: "Max", familyName: "")
        let rene = FriendName(id: UUID(), givenName: "René", familyName: "")
        #expect(!matches([event(example.0)], people: [tim, max, rene]).isEmpty == example.1)
    }

    @Test func attendeeNameMatchesEvenWhenTheTitleDoesNot() {
        var meeting = event("Bouldern")
        meeting.attendeeNames = ["Tim Krüger"]
        #expect(matches([meeting], people: [tim, otherTim]).map(\.friendID) == [tim.id])
    }

    @Test func doesNotMatchAnEmptyName() {
        let empty = FriendName(id: UUID(), givenName: "", familyName: " ")
        #expect(matches([event("Kaffee")], people: [empty]).isEmpty)
    }

    @Test func skipsFutureRunningOldFreeCancelledAndPlanningEvents() {
        var cancelled = event("Tim")
        cancelled.isCancelled = true
        let excluded = [
            event("Tim", daysAgo: -1), event("Tim", daysAgo: 0), event("Tim", daysAgo: 15),
            event("Tim", isBusy: false), cancelled, event("Tim", calendarID: "plan")
        ]
        #expect(matches(excluded).isEmpty)
        #expect(matches([event("Tim", daysAgo: 14)]).count == 1)
    }

    @Test func skipsDismissedAndRecordedPairsAndDaysWithAMeeting() {
        let meeting = event("Tim")
        let pair = FriendEventPair(eventKey: meeting.id, friendID: tim.id)
        let day = PlanDay(date: meeting.start, calendar: calendar)
        #expect(matches([meeting], dismissed: [pair]).isEmpty)
        #expect(matches([meeting], recorded: [pair]).isEmpty)
        #expect(matches([meeting], metDays: [tim.id: [day]]).isEmpty)
    }

    @Test func returnsAtMostThreeDistinctOccurrencesNewestFirst() {
        let newest = event("Tim", id: "series.1", daysAgo: 1)
        let second = event("Tim", id: "series.2", daysAgo: 2)
        let third = event("Tim", id: "series.3", daysAgo: 3)
        let oldest = event("Tim", id: "old", daysAgo: 4)
        #expect(matches([third, newest, oldest, newest, second]).map(\.eventKey) == [newest.id, second.id, third.id])
    }
}
