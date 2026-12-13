import Foundation

public struct FriendName: Sendable, Hashable {
    public let id: UUID
    public let givenName: String
    public let familyName: String

    public init(id: UUID, givenName: String, familyName: String) {
        self.id = id
        self.givenName = givenName
        self.familyName = familyName
    }
}

public struct FriendEventPair: Sendable, Hashable {
    public let eventKey: String
    public let friendID: UUID

    public init(eventKey: String, friendID: UUID) {
        self.eventKey = eventKey
        self.friendID = friendID
    }
}

public struct FriendEventSuggestion: Sendable, Hashable, Identifiable {
    public let id: FriendEventPair
    public let day: PlanDay
    public let title: String
    public let start: Date
    public let end: Date

    public var eventKey: String { id.eventKey }
    public var friendID: UUID { id.friendID }
}

/// Finds possible meetings from event titles and attendee names. It never writes a contact.
public enum FriendEventMatcher {
    public static let lookbackDays = 14
    public static let limit = 3

    public static func suggestions(
        events: [CalendarEvent], friends: [FriendName], now: Date, calendar: Calendar,
        excludedCalendarIDs: Set<String>, dismissed: Set<FriendEventPair>,
        recorded: Set<FriendEventPair>, metDays: [UUID: Set<PlanDay>]
    ) -> [FriendEventSuggestion] {
        guard let since = calendar.date(byAdding: .day, value: -lookbackDays, to: now) else { return [] }
        let names = friends.map { friend in
            let given = words(in: friend.givenName)
            let family = words(in: friend.familyName)
            return (id: friend.id, given: given, family: family)
        }
        let byGivenName = Dictionary(grouping: names) { $0.given }
        var seen = dismissed.union(recorded)
        var suggestions: [FriendEventSuggestion] = []
        let pastEvents = events.filter { event in
            event.start >= since && event.end < now && event.end >= event.start
                && event.isBusy && !event.isCancelled && !excludedCalendarIDs.contains(event.calendarID)
        }.sorted { ($0.start, $0.id) > ($1.start, $1.id) }

        for event in pastEvents {
            let day = PlanDay(date: event.start, calendar: calendar)
            let phrases = ([event.title] + event.attendeeNames).map { words(in: $0, excludeAbbreviations: true) }
            for name in names {
                let pair = FriendEventPair(eventKey: event.id, friendID: name.id)
                guard !seen.contains(pair), metDays[name.id]?.contains(day) != true else { continue }
                let fullName = name.given + name.family
                let matchesFullName = !name.family.isEmpty && phrases.contains { contains(fullName, in: $0) }
                let matchesGivenName = byGivenName[name.given]?.count == 1
                    && phrases.contains { contains(name.given, in: $0) }
                guard matchesFullName || matchesGivenName else { continue }
                seen.insert(pair)
                suggestions.append(FriendEventSuggestion(id: pair, day: day, title: event.title, start: event.start, end: event.end))
                if suggestions.count == limit { return suggestions }
            }
        }
        return suggestions
    }

    private static func contains(_ name: [String], in phrase: [String]) -> Bool {
        guard !name.isEmpty, name.count <= phrase.count else { return false }
        return (0...(phrase.count - name.count)).contains { start in
            phrase[start..<(start + name.count)].elementsEqual(name)
        }
    }

    private static func words(in phrase: String, excludeAbbreviations: Bool = false) -> [String] {
        let folded = phrase.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var result: [String] = []
        var index = folded.startIndex
        while index < folded.endIndex {
            guard folded[index].isLetter || folded[index].isNumber else {
                folded.formIndex(after: &index)
                continue
            }
            let start = index
            while index < folded.endIndex, folded[index].isLetter || folded[index].isNumber {
                folded.formIndex(after: &index)
            }
            let isAbbreviation = excludeAbbreviations && index < folded.endIndex && folded[index] == "."
                && folded[folded.index(after: index)...].contains { $0.isLetter || $0.isNumber }
            // Keep a gap so that two words cannot become adjacent when an abbreviation is ignored.
            result.append(isAbbreviation ? "" : String(folded[start..<index]))
        }
        return result
    }
}
