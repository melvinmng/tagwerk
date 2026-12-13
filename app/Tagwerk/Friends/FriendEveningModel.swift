import Foundation
import TagwerkCore

/// One chip of the question "Wen hast du heute gesehen?" in the evening wrap-up.
struct FriendEveningChip: Identifiable, Equatable {
    let id: UUID
    /// The given name; the whole name while another chip has the same given name. Names the chip in the tests as well.
    var title: String
    /// Whether the person has any entry on the day of the wrap-up (a meeting, a call or a message).
    var isMarked: Bool
}

/// What a tap on a chip did.
enum FriendEveningToggleResult: Equatable {
    /// A meeting was written for the day.
    case logged
    /// The entries of the day were taken away again.
    case removed
    /// Nothing changed: the person is gone, the day lies ahead, or the only entries of the day carry a note.
    case unchanged
}

/// The question in the evening wrap-up: who was seen on the day of the routine. Reads and writes only through the `FriendsStore`;
/// nothing here leaves the device.
@MainActor
final class FriendEveningModel {
    /// The chips of the question; more people are reached through "Andere …".
    static let chipLimit = 8

    private let store: FriendsStore
    private let rhythm: () -> FriendRhythm
    private let isEnabled: () -> Bool

    /// `rhythm` reads the circles from the settings each time; `isEnabled` is the switch "In der Abendroutine fragen".
    init(store: FriendsStore, rhythm: @escaping () -> FriendRhythm, isEnabled: @escaping () -> Bool) {
        self.store = store
        self.rhythm = rhythm
        self.isEnabled = isEnabled
    }

    /// Whether the wrap-up of `day` asks the question: the switch is on, there are people, and the day is not ahead (a meeting cannot
    /// be written for a day that has not come).
    func isVisible(for day: PlanDay) -> Bool {
        isEnabled() && day <= store.today && !store.friends().isEmpty
    }

    /// The people of the question in the order of urgency (red, yellow, green, open), at most `chipLimit`; paused people are left
    /// out. The wrap-up reads this once when it opens and keeps the order, so a chip does not move when it is tapped.
    func chipOrder() -> [UUID] {
        let sections = FriendLamp.sections(store.lampInputs(rhythm: rhythm()), today: store.today, calendar: store.calendar)
        return (sections.now + sections.soon + sections.fine + sections.open).prefix(Self.chipLimit).map(\.id)
    }

    /// The chips for `order` as they stand now; a person who is gone since is left out.
    func chips(order: [UUID], day: PlanDay) -> [FriendEveningChip] {
        let dayKey = NoteDayKey.string(day)
        let people = order.compactMap { store.friend($0) }
        let givenNames = people.map { Self.firstName(of: $0).lowercased() }
        return people.map { friend in
            let first = Self.firstName(of: friend)
            // Two people with the same given name would be two identical chips; the whole name tells them apart.
            let isAmbiguous = givenNames.filter { $0 == first.lowercased() }.count > 1
            return FriendEveningChip(id: friend.id, title: isAmbiguous ? friend.displayName : first,
                                     isMarked: store.contacts(of: friend.id).contains { $0.dayKey == dayKey })
        }
    }

    /// A tap on a chip. An unmarked chip writes a meeting for `day` (source `evening`). A marked chip takes the entries of that day
    /// away again, whichever way they were written; an entry with a note stays, because the note is the person's own text and is
    /// deleted from the history of the person only.
    @discardableResult
    func toggle(_ id: UUID, on day: PlanDay) -> FriendEveningToggleResult {
        guard store.friend(id) != nil, day <= store.today else { return .unchanged }
        let dayKey = NoteDayKey.string(day)
        let entries = store.contacts(of: id).filter { $0.dayKey == dayKey }
        if entries.isEmpty {
            return store.logContact(friendID: id, day: day, kind: .met, source: .evening) == nil ? .unchanged : .logged
        }
        let removable = entries.filter { $0.note.isEmpty }
        removable.forEach { store.deleteContact($0.id) }
        return removable.isEmpty ? .unchanged : .removed
    }

    /// "Telefoniert" and "Geschrieben" of the context menu: writes the entry for `day` (source `evening`). `false` when the person
    /// has an entry of this kind on that day already, is gone, or the day lies ahead.
    @discardableResult
    func log(_ kind: FriendContactKind, for id: UUID, on day: PlanDay) -> Bool {
        store.logContact(friendID: id, day: day, kind: kind, source: .evening) != nil
    }

    private static func firstName(of friend: FriendRecord) -> String {
        FriendsModel.firstName(of: friend)
    }
}
