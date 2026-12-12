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

/// What the page of one person shows, as plain values.
struct FriendDetailData: Equatable {
    var id: UUID
    var name: String
    var thumbnail: Data?
    var circle: FriendCircle
    /// "Enge Freunde · alle 2 Wochen".
    var circleLine: String
    var level: FriendLampLevel
    /// "Zuletzt gesehen vor 3 Wochen · seit 7 Tagen dran".
    var statusLine: String
    /// "Jonas Weber, Melde dich, seit 7 Tagen dran".
    var accessibilityLabel: String
    /// The rhythm that counts, in days.
    var rhythmDays: Int
    /// The own rhythm in days, `nil` when the person follows the circle.
    var customDays: Int?
    var note: String
    /// "Geburtstag 4. März".
    var birthdayLine: String?
    /// Whether the person came from the contact picker (and can be updated from it).
    var isFromContacts: Bool
}

/// One entry of the history of a person.
struct FriendHistoryRow: Identifiable, Equatable {
    let id: UUID
    var kind: FriendContactKind
    /// "Mo., 14. Dez.".
    var dayText: String
    var note: String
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

    // MARK: Page of a person

    func detail(for id: UUID) -> FriendDetailData? {
        guard let friend = store.friend(id), let input = store.lampInputs(rhythm: rhythm()).first(where: { $0.id == id }) else { return nil }
        let calendar = store.calendar
        let status = FriendLamp.status(input, today: store.today, calendar: calendar)
        return FriendDetailData(
            id: id, name: friend.displayName, thumbnail: friend.thumbnail, circle: friend.circle,
            circleLine: FriendText.circleLine(friend.circle, rhythmDays: input.rhythmDays), level: status.level,
            statusLine: FriendText.detailLine(status, today: store.today, calendar: calendar, locale: locale),
            accessibilityLabel: FriendText.rowLabel(name: friend.displayName, status: status), rhythmDays: input.rhythmDays,
            customDays: friend.customIntervalDays, note: friend.note,
            birthdayLine: friend.birthday.map { FriendText.birthdayLine($0, locale: locale) },
            isFromContacts: friend.contactIdentifier != nil)
    }

    /// The entries of the history, newest first.
    func history(of id: UUID) -> [FriendHistoryRow] {
        store.contacts(of: id).compactMap { record in
            guard let day = NoteDayKey.day(record.dayKey) else { return nil }
            return FriendHistoryRow(id: record.id, kind: record.kind,
                                    dayText: FriendText.entryDayText(day, today: store.today, calendar: store.calendar, locale: locale),
                                    note: record.note)
        }
    }

    /// Takes a person over without the contacts: a name and a circle. `false` when the name is empty.
    @discardableResult
    func addPerson(givenName: String, familyName: String, circle: FriendCircle) -> Bool {
        store.addFriend(givenName: givenName, familyName: familyName, circle: circle) != nil
    }

    /// Reads name, picture and birthday of the person again from what was chosen in the picker; only the contact the person came
    /// from counts. Shows what happened.
    @discardableResult
    func refreshFromContacts(_ id: UUID, picked: [PickedContact]) -> Bool {
        guard let friend = store.friend(id), let identifier = friend.contactIdentifier,
              picked.contains(where: { $0.identifier == identifier }) else {
            var notice = UndoCenter.Notice(title: String(localized: "Diese Person war nicht dabei"), action: {})
            notice.caption = "Freunde"
            notice.symbol = "person.2.fill"
            notice.showsAction = false
            showNotice(notice)
            return false
        }
        store.importContacts(picked.filter { $0.identifier == identifier }, circle: friend.circle)
        var notice = UndoCenter.Notice(title: store.friend(id)?.displayName ?? "", action: {})
        notice.caption = "Aktualisiert"
        notice.symbol = "person.2.fill"
        notice.showsAction = false
        showNotice(notice)
        return true
    }

    // MARK: Contact sheet

    /// The person's name; empty when the person is gone.
    func name(of id: UUID) -> String { store.friend(id)?.displayName ?? "" }

    /// The rhythm of one person in days, from the circle or the own interval.
    func rhythmDays(of id: UUID) -> Int? {
        store.lampInputs(rhythm: rhythm()).first { $0.id == id }?.rhythmDays
    }

    /// The day the person is due again when `draft` is saved; `nil` when the person is gone.
    func dueDay(of draft: FriendContactDraft, for id: UUID) -> PlanDay? {
        guard let input = store.lampInputs(rhythm: rhythm()).first(where: { $0.id == id }) else { return nil }
        return draft.dueDay(existing: input, today: store.today, calendar: store.calendar)
    }

    /// Whether the person has an entry of the draft's kind on the draft's day already.
    func isDuplicate(_ draft: FriendContactDraft, for id: UUID) -> Bool {
        guard let input = store.lampInputs(rhythm: rhythm()).first(where: { $0.id == id }) else { return false }
        return draft.duplicates(in: input.contacts)
    }

    /// Writes the entry of the sheet and shows the capsule that takes it back. `false` when nothing was written.
    @discardableResult
    func save(_ draft: FriendContactDraft, for id: UUID) -> Bool {
        guard let friend = store.friend(id),
              let entry = store.logContact(friendID: id, day: draft.day, kind: draft.kind, note: draft.note, source: .manual) else { return false }
        let name = friend.displayName
        let entryID = entry.id
        let store = self.store
        var notice = UndoCenter.Notice(title: name, action: { store.deleteContact(entryID) })
        switch draft.kind {
        case .met: notice.caption = "Getroffen"
        case .called: notice.caption = "Telefoniert"
        case .wrote: notice.caption = "Geschrieben"
        }
        notice.actionHint = "Entfernt den Eintrag wieder"
        showNotice(notice)
        return true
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
