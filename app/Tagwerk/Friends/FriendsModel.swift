import Foundation
import Observation
import TagwerkCore

/// What a row of the friends list shows, as plain values.
struct FriendRowData: Identifiable, Equatable {
    let id: UUID
    /// "Jonas Weber".
    var name: String
    /// "Jonas": names the row in the tests and the subtitle of the entry row.
    var firstName: String
    var thumbnail: Data?
    var level: FriendLampLevel
    /// The second line without the rest ("Zuletzt gesehen vor 3 Wochen").
    var history: String
    /// "seit 7 Tagen dran", "noch 4 Tage"; `nil` for the other levels.
    var rest: String?
    /// "Jonas Weber, Melde dich, seit 7 Tagen dran".
    var accessibilityLabel: String

    /// The whole second line.
    var detailLine: String { ([history] + [rest].compactMap { $0 }).joined(separator: " · ") }
}

/// What "Heute gesehen" did.
enum SeenTodayResult: Equatable {
    case logged
    /// A meeting of today exists already; nothing was written.
    case alreadyLogged
    case unknownFriend
}

/// The friends as the views read them: the lamp sections, the counts for the row in "Aufgaben", and the one-tap entry "Heute
/// gesehen" with its confirmation. Reads and writes only through the `FriendsStore`; nothing here leaves the device.
@MainActor
@Observable
final class FriendsModel {
    @ObservationIgnored private let store: FriendsStore
    @ObservationIgnored private let rhythm: () -> FriendRhythm
    @ObservationIgnored private let showNotice: (UndoCenter.Notice) -> Void
    @ObservationIgnored private let locale: Locale

    /// `rhythm` reads the three circles from the settings each time, so a change there reaches the lamp at once.
    init(store: FriendsStore, rhythm: @escaping () -> FriendRhythm, showNotice: @escaping (UndoCenter.Notice) -> Void,
         locale: Locale = .current) {
        self.store = store
        self.rhythm = rhythm
        self.showNotice = showNotice
        self.locale = locale
    }

    var today: PlanDay { store.today }
    var hasFriends: Bool { !store.friends().isEmpty }

    /// Everybody, split by level and in order (see `FriendLamp.sections`).
    var sections: FriendLampSections {
        FriendLamp.sections(store.lampInputs(rhythm: rhythm()), today: store.today, calendar: store.calendar)
    }

    /// All red people; the cap of the list does not change it.
    var redCount: Int { sections.now.count }

    /// The first three of "Jetzt melden".
    var visibleNow: [FriendLampEntry] { Array(sections.now.prefix(FriendLamp.visibleNowLimit)) }

    var hiddenNowCount: Int { max(0, sections.now.count - FriendLamp.visibleNowLimit) }

    /// The values of a row; `nil` when the person is gone.
    func rowData(for entry: FriendLampEntry) -> FriendRowData? {
        guard let friend = store.friend(entry.id) else { return nil }
        let status = entry.status
        let calendar = store.calendar
        return FriendRowData(id: entry.id, name: friend.displayName, firstName: Self.firstName(of: friend),
                             thumbnail: friend.thumbnail, level: status.level,
                             history: FriendText.historyText(status, today: store.today, calendar: calendar, locale: locale),
                             rest: FriendText.restText(status),
                             accessibilityLabel: FriendText.rowLabel(name: friend.displayName, status: status))
    }

    /// The given name; the family name for a person who has none.
    static func firstName(of friend: FriendRecord) -> String {
        friend.givenName.isEmpty ? friend.familyName : friend.givenName
    }

    // MARK: Row in "Aufgaben"

    var entrySubtitle: String {
        let sections = self.sections
        return FriendText.entrySubtitle(hasFriends: hasFriends, redNames: names(of: sections.now), yellowNames: names(of: sections.soon))
    }

    var entryCount: String? { FriendText.entryCount(redCount: redCount) }

    /// The subtitle and, for VoiceOver, how many people are waiting.
    var entryValue: String {
        [entrySubtitle, FriendText.entryCountSpoken(redCount: redCount)].compactMap { $0 }.joined(separator: ", ")
    }

    private func names(of entries: [FriendLampEntry]) -> [String] {
        entries.compactMap { store.friend($0.id).map(Self.firstName(of:)) }
    }

    // MARK: Heute gesehen

    /// Writes a meeting for today and shows the capsule that takes it back. When a meeting of today exists, the capsule only says so.
    @discardableResult
    func markSeenToday(_ id: UUID) -> SeenTodayResult {
        guard let friend = store.friend(id) else { return .unknownFriend }
        let name = friend.displayName
        guard let entry = store.logContact(friendID: id, day: store.today, kind: .met, source: .manual) else {
            var notice = UndoCenter.Notice(title: name, action: {})
            notice.caption = "Schon eingetragen"
            notice.showsAction = false
            notice.announcement = String(localized: "Schon eingetragen: \(name)")
            showNotice(notice)
            return .alreadyLogged
        }
        let entryID = entry.id
        let store = self.store
        var notice = UndoCenter.Notice(title: name, action: { store.deleteContact(entryID) })
        notice.caption = "Heute gesehen"
        notice.actionHint = "Entfernt den Eintrag wieder"
        notice.announcement = String(localized: "Heute gesehen: \(name). Rückgängig verfügbar.")
        showNotice(notice)
        return .logged
    }
}
