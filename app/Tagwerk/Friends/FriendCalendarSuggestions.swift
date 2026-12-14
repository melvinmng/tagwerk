import Foundation
import RemindersKit
import TagwerkCore

/// Reads possible meetings using the app's existing calendar access. Calendar data is never saved as contact history until approved.
@MainActor
struct FriendCalendarSuggestions {
    struct Scope: Hashable {
        let isEnabled: Bool
        let hasCalendarAccess: Bool
        let selectedCalendarIDs: Set<String>?
        let planCalendarID: String?

        var excludedCalendarIDs: Set<String> { Set([planCalendarID].compactMap { $0 }) }
        var calendarIDs: Set<String>? { selectedCalendarIDs?.subtracting(excludedCalendarIDs) }
        var canRead: Bool { isEnabled && hasCalendarAccess && calendarIDs?.isEmpty != true }
    }

    let store: FriendsStore
    let eventSearcher: any EventSearching

    func load(in scope: Scope) async -> [FriendEventSuggestion] {
        let now = store.now()
        let calendar = store.calendar
        if let pruneBefore = calendar.date(byAdding: .day, value: -30, to: now) {
            store.pruneDismissals(before: pruneBefore)
        }
        guard scope.canRead, !store.friends().isEmpty,
              let since = calendar.date(byAdding: .day, value: -FriendEventMatcher.lookbackDays, to: now) else { return [] }

        let calendarIDs = scope.calendarIDs
        let events = await eventSearcher.events(in: DateInterval(start: since, end: now), calendarIDs: calendarIDs)
        guard !Task.isCancelled else { return [] }

        let friends = store.friends().map { FriendName(id: $0.id, givenName: $0.givenName, familyName: $0.familyName) }
        var recorded: Set<FriendEventPair> = []
        var metDays: [UUID: Set<PlanDay>] = [:]
        for friend in friends {
            for entry in store.contacts(of: friend.id) {
                if let eventKey = entry.eventKey {
                    recorded.insert(FriendEventPair(eventKey: eventKey, friendID: friend.id))
                }
                if entry.kindRaw == FriendContactKind.met.rawValue, let day = NoteDayKey.day(entry.dayKey) {
                    metDays[friend.id, default: []].insert(day)
                }
            }
        }
        return FriendEventMatcher.suggestions(
            events: events.filter { calendarIDs?.contains($0.calendarID) != false }, friends: friends, now: now, calendar: calendar,
            excludedCalendarIDs: scope.excludedCalendarIDs, dismissed: store.dismissedPairs(),
            recorded: recorded, metDays: metDays
        )
    }

    @discardableResult
    func accept(_ suggestion: FriendEventSuggestion) -> Bool {
        guard !store.dismissedPairs().contains(suggestion.id) else { return false }
        return store.logContact(friendID: suggestion.friendID, day: suggestion.day, kind: .met,
                                source: .calendar, eventKey: suggestion.eventKey) != nil
    }

    func decline(_ suggestion: FriendEventSuggestion) {
        guard store.friend(suggestion.friendID) != nil else { return }
        store.dismissSuggestion(eventKey: suggestion.eventKey, friendID: suggestion.friendID, start: suggestion.start)
    }
}
