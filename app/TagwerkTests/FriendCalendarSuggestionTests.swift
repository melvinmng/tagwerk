import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct FriendCalendarSuggestionTests {
    let container: ModelContainer
    let store: FriendsStore
    let searcher = FakeEventSearcher()
    let calendar = testCalendar()
    let now = testNow()

    init() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        self.container = container
        store = FriendsStore(context: container.mainContext, now: { testNow() }, calendar: testCalendar())
        let start = calendar.date(byAdding: .day, value: -3, to: now)!
        searcher.events = [CalendarEvent(id: "meeting", externalID: nil, calendarID: "personal", title: "Kaffee mit Tim",
                                         start: start, end: start.addingTimeInterval(1800), isAllDay: false, url: nil,
                                         isBusy: true, version: "1")]
    }

    private var model: FriendCalendarSuggestions {
        FriendCalendarSuggestions(store: store, eventSearcher: searcher)
    }

    private func scope(enabled: Bool = true, access: Bool = true, selected: Set<String>? = ["personal", "plan"])
        -> FriendCalendarSuggestions.Scope {
        .init(isEnabled: enabled, hasCalendarAccess: access, selectedCalendarIDs: selected, planCalendarID: "plan")
    }

    @Test func readsFourteenDaysOfSelectedCalendarsExcludingThePlanCalendar() async throws {
        let friend = try #require(store.addFriend(givenName: "Tim", circle: .friends))
        let suggestions = await model.load(in: scope())
        let call = try #require(searcher.calls.first)
        #expect(searcher.calls.count == 1)
        #expect(call.0.start == calendar.date(byAdding: .day, value: -14, to: now))
        #expect(call.0.end == now)
        #expect(call.1 == ["personal"])
        #expect(suggestions.map(\.friendID) == [friend.id])
    }

    @Test func doesNotReadWithoutAccessWhenDisabledOrWithNoSelectedCalendars() async {
        store.addFriend(givenName: "Tim", circle: .friends)
        #expect(await model.load(in: scope(access: false)).isEmpty)
        #expect(await model.load(in: scope(enabled: false)).isEmpty)
        #expect(await model.load(in: scope(selected: ["plan"])).isEmpty)
        #expect(searcher.calls.isEmpty)
    }

    @Test func acceptsOnceAndStoresTheMeetingDayAndEventKey() async throws {
        let friend = try #require(store.addFriend(givenName: "Tim", circle: .friends))
        let suggestions = await model.load(in: scope())
        let suggestion = try #require(suggestions.first)
        #expect(model.accept(suggestion))
        #expect(!model.accept(suggestion))
        let history = store.contacts(of: friend.id)
        let contact = try #require(history.first)
        #expect(history.count == 1)
        #expect(NoteDayKey.day(contact.dayKey) == suggestion.day)
        #expect(contact.kindRaw == FriendContactKind.met.rawValue)
        #expect(contact.sourceRaw == FriendContactSource.calendar.rawValue)
        #expect(contact.eventKey == "meeting")
        #expect(await model.load(in: scope()).isEmpty)
    }

    @Test func declinePersistsAndOldDismissalsArePruned() async throws {
        let friend = try #require(store.addFriend(givenName: "Tim", circle: .friends))
        let suggestions = await model.load(in: scope())
        let suggestion = try #require(suggestions.first)
        store.dismissSuggestion(eventKey: "old", friendID: friend.id, start: calendar.date(byAdding: .day, value: -31, to: now)!)
        model.decline(suggestion)
        #expect(await model.load(in: scope()).isEmpty)
        #expect(store.dismissedPairs() == [suggestion.id])
        #expect(!model.accept(suggestion))
        #expect(store.contacts(of: friend.id).isEmpty)
    }
}
