import Foundation
import SwiftData
import TagwerkCore

/// Where an entry of the contact history came from. Stored as the raw value.
enum FriendContactSource: String, CaseIterable {
    case manual, evening, calendar, siri, task
}

/// A friend: a copy of a few fields of an address-book contact (or a person without a contact) plus what Tagwerk knows about the
/// rhythm. Same schema rules as the other records: defaults everywhere, nothing unique, no relationships. Only `FriendsStore`
/// writes it. No phone numbers, e-mail addresses or postal addresses are kept.
@Model
final class FriendRecord {
    var id: UUID = UUID()
    var givenName: String = ""
    var familyName: String = ""
    /// `CNContact.identifier` at the time of the choice; only to replace instead of duplicating on a second choice.
    var contactIdentifier: String? = nil
    /// JPEG, longest edge 240 px (120 pt at 2x); `nil` shows the initials.
    var thumbnail: Data? = nil
    var birthdayMonth: Int? = nil
    var birthdayDay: Int? = nil
    /// `FriendCircle.rawValue`.
    var circleRaw: String = "friends"
    var customIntervalDays: Int? = nil
    /// "YYYY-MM-DD" (`NoteDayKey`): "Später".
    var snoozedUntilKey: String? = nil
    var isPaused: Bool = false
    var note: String = ""
    /// `TaskID.key` of the task created by "Als Aufgabe übernehmen".
    var taskKey: String? = nil
    var createdAt: Date = Date.now

    init(givenName: String, familyName: String, circle: FriendCircle, createdAt: Date) {
        self.givenName = givenName
        self.familyName = familyName
        self.circleRaw = circle.rawValue
        self.createdAt = createdAt
    }

    var circle: FriendCircle { FriendCircle(rawValue: circleRaw) ?? .friends }

    var birthday: FriendBirthday? {
        guard let birthdayMonth, let birthdayDay else { return nil }
        return FriendBirthday(month: birthdayMonth, day: birthdayDay)
    }

    /// "Jonas Weber"; one part alone when the other is empty.
    var displayName: String {
        [givenName, familyName].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// "Weber Jonas": the order of people with equal values in the lamp.
    var sortName: String {
        [familyName, givenName].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// One entry of the history of a friend: a day (no time), a kind and an optional note.
@Model
final class FriendContactRecord {
    var id: UUID = UUID()
    var friendID: UUID = UUID()
    /// "YYYY-MM-DD" (`NoteDayKey`).
    var dayKey: String = ""
    /// `FriendContactKind.rawValue`.
    var kindRaw: String = "met"
    var note: String = ""
    /// `FriendContactSource.rawValue`.
    var sourceRaw: String = "manual"
    /// `CalendarEvent.id` of the calendar event this entry was suggested from.
    var eventKey: String? = nil
    var createdAt: Date = Date.now

    init(friendID: UUID, dayKey: String, kind: FriendContactKind, note: String, source: FriendContactSource,
         eventKey: String?, createdAt: Date) {
        self.friendID = friendID
        self.dayKey = dayKey
        self.kindRaw = kind.rawValue
        self.note = note
        self.sourceRaw = source.rawValue
        self.eventKey = eventKey
        self.createdAt = createdAt
    }

    var kind: FriendContactKind { FriendContactKind(rawValue: kindRaw) ?? .met }
    var source: FriendContactSource { FriendContactSource(rawValue: sourceRaw) ?? .manual }
}

/// A calendar suggestion the user declined ("Nein"): the same event is not suggested for the same friend again. The event
/// identifiers belong to this device, so the record is not part of the backup.
@Model
final class FriendSuggestionDismissal {
    var eventKey: String = ""
    var friendID: UUID = UUID()
    /// Start of the event, to prune old declines.
    var start: Date = Date.distantPast

    init(eventKey: String, friendID: UUID, start: Date) {
        self.eventKey = eventKey
        self.friendID = friendID
        self.start = start
    }
}

extension FriendContactRecord {
    var editVersion: FriendContactVersion {
        FriendContactVersion(id: id, friendID: friendID, dayKey: dayKey, kindRaw: kindRaw, note: note)
    }
}
