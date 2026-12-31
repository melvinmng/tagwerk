import Foundation
import TagwerkCore

/// What the sheet "Kontakt festhalten" edits before it is saved: the kind, the day and a note. The rules around it (no day after today,
/// when the person is due again, what a message is worth) live here, so they are covered by unit tests.
struct FriendContactDraft: Equatable {
    var kind: FriendContactKind
    var day: PlanDay
    var note: String
    private let originalNote: String

    init(kind: FriendContactKind = .met, day: PlanDay, note: String = "") {
        self.kind = kind
        self.day = day
        self.note = note
        originalNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Compare the text as FriendsStore saves it, including an intentional deletion.
    var hasNoteChanges: Bool {
        note.trimmingCharacters(in: .whitespacesAndNewlines) != originalNote
    }

    /// The latest day that can be chosen; an earlier or equal `day` stays.
    static func limited(_ day: PlanDay, today: PlanDay) -> PlanDay { min(day, today) }

    /// Whether the draft lies after `today` (the sheet does not offer such days, the store refuses them).
    func isInTheFuture(today: PlanDay) -> Bool { day > today }

    /// The latest end of all rests, including the draft. A new entry clears the person's snooze.
    func dueDay(existing input: FriendLampInput, today: PlanDay, calendar: Calendar, clearsSnooze: Bool = true) -> PlanDay? {
        var input = input
        input.contacts.append(FriendContact(day: day, kind: kind))
        if clearsSnooze { input.snoozedUntil = nil }
        return FriendLamp.status(input, today: today, calendar: calendar).dueDay
    }

    /// Whether the person has an entry of this kind on this day already (the store would refuse a second one).
    func duplicates(in contacts: [FriendContact]) -> Bool {
        contacts.contains { $0.day == day && $0.kind == kind }
    }

    /// "Eine Nachricht hält ein Viertel des Rhythmus (4 von 14 Tagen).": only for a message, which is worth a quarter of the rhythm.
    func messageHint(rhythmDays: Int) -> String? {
        guard kind == .wrote else { return nil }
        let rest = FriendLamp.restDays(kind: .wrote, rhythmDays: rhythmDays)
        let rhythm = FriendRhythm.clamped(rhythmDays)
        return String(localized: "Eine Nachricht hält ein Viertel des Rhythmus (\(rest) von \(rhythm) Tagen).")
    }
}
