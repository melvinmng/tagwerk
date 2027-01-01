import SwiftData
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
    case failed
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
    func toggle(_ id: UUID, on day: PlanDay, undo: UndoCenter? = nil) -> FriendEveningToggleResult {
        change(id, on: day, adding: nil, undo: undo)
    }

    @discardableResult
    func log(_ kind: FriendContactKind, for id: UUID, on day: PlanDay, undo: UndoCenter? = nil) -> Bool {
        change(id, on: day, adding: kind, undo: undo) == .logged
    }

    private func change(_ id: UUID, on day: PlanDay, adding kind: FriendContactKind?, undo: UndoCenter?) -> FriendEveningToggleResult {
        do {
            switch try store.changeEveningContacts(for: id, on: day, adding: kind) {
            case .unchanged: return .unchanged
            case .logged: return .logged
            case .removed(let removal):
                let title = removal.entries.map { entry in
                    guard let kind = FriendContactKind(rawValue: entry.kindRaw) else { return String(localized: "Eintrag") }
                    return FriendText.kindName(kind)
                }.formatted(.list(type: .and))
                undo?.showDeletion(title) { [self, weak undo] in
                    if let undo { restore(removal, undo: undo) }
                }
                return .removed
            }
        } catch {
            if let undo { showFailure(undo) }
            return .failed
        }
    }

    private func restore(_ removal: FriendsStore.EveningRemoval, undo: UndoCenter) {
        do {
            if try !store.restoreEveningContacts(removal) {
                var notice = UndoCenter.Notice(title: String(localized: "Einige Einträge konnten nicht wiederhergestellt werden."), action: {})
                notice.caption = "Rückgängig"
                notice.symbol = "exclamationmark.triangle.fill"
                notice.showsAction = false
                undo.show(notice)
            }
        } catch {
            showFailure(undo, retry: removal)
        }
    }

    private func showFailure(_ undo: UndoCenter, retry: FriendsStore.EveningRemoval? = nil) {
        let title = debugTypes(store.context)
        var notice = UndoCenter.Notice(title: title) { [self, weak undo] in
            if let retry, let undo { restore(retry, undo: undo) }
        }
        notice.caption = "Speichern fehlgeschlagen"
        notice.symbol = "exclamationmark.triangle.fill"
        notice.showsAction = retry != nil
        notice.actionTitle = "Erneut versuchen"
        notice.actionHint = "Stellt die gelöschten Daten wieder her"
        undo.show(notice)
    }

    private static func firstName(of friend: FriendRecord) -> String {
        FriendsModel.firstName(of: friend)
    }
}

private func debugTypes(_ context: ModelContext) -> String {
    let names = (context.changedModelsArray + context.insertedModelsArray + context.deletedModelsArray).map { String(describing: type(of: $0)) }
    return "Pending models: " + Set(names).sorted().joined(separator: ", ")
}
