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
    /// A birthday within the next days leads the second line and shows a gift.
    var hasBirthdayMark = false
    /// "Später" has an effect: the person is red, or yellow with the due day inside the week, and not sent away already.
    var canSnooze = false
    var isPaused = false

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
    /// The birthday as stored; `nil` without one.
    var birthday: FriendBirthday?
    /// "Später (1 Woche)" has an effect (see `FriendRowData.canSnooze`).
    var canSnooze = false
    var isPaused = false
    /// An open task "Bei … melden" of this person exists.
    var hasOpenTask = false
}

/// What the morning start shows of the friends.
enum FriendMorningState: Equatable {
    case hidden
    /// The first red person with the button that takes them over as a task.
    case suggestion(FriendMorningSuggestion)
    /// The suggestion of the day was taken over as a task.
    case adopted(taskTitle: String)
}

/// The one person the morning start suggests.
struct FriendMorningSuggestion: Equatable {
    var row: FriendRowData
    /// "Bei David melden".
    var taskTitle: String
    /// The other red people who wait without a task; they are in "Freunde".
    var othersWaiting: Int
}

/// The question that follows the ticking off of the task of a friend: "Kontakt mit David festhalten?". Lives in memory only (assumption
/// A8): if the app ends before it is answered, it is gone.
struct FriendContactPrompt: Equatable, Identifiable {
    var id: UUID { friendID }
    let friendID: UUID
    /// `TaskID.key` of the task that was ticked off; it goes back to the person when the tick is taken back.
    let taskKey: String
    let firstName: String

    var title: String { FriendText.promptTitle(firstName: firstName) }
}

/// What the friends need of the task list, as closures so that the model does not depend on the whole app.
struct FriendTaskAccess {
    /// Creates a local task due on `day` and returns its key; `nil` when nothing was created.
    var create: @MainActor (_ title: String, _ day: PlanDay) async -> String?
    /// The keys of the open local tasks; `nil` while the local list is not loaded, so a link is never judged stale too early.
    var openKeys: @MainActor () -> Set<String>?

    @MainActor
    static func live(taskList: TaskListModel) -> FriendTaskAccess {
        FriendTaskAccess(
            create: { title, day in
                let due = DueDate(year: day.year, month: day.month, day: day.day)
                return await taskList.create(TaskDraft(title: title, due: due), in: .local)?.id.key
            },
            openKeys: {
                guard taskList.sourceStates[.local] == .loaded else { return nil }
                return Set(taskList.items.filter { $0.id.source == .local }.map(\.id.key))
            })
    }
}

/// One entry of the history of a person.
struct FriendHistoryRow: Identifiable, Equatable {
    let id: UUID
    var kind: FriendContactKind
    var day: PlanDay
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
    /// The switch and the day of the suggestion in the morning start; without settings there is no suggestion.
    @ObservationIgnored private let settings: AppSettings?
    @ObservationIgnored private let tasks: FriendTaskAccess?
    /// People whose task is being created right now, so a second tap on the button creates no second task.
    @ObservationIgnored private var adopting: Set<UUID> = []
    /// The title of the task that was created from the suggestion today; the morning start says so instead of the suggestion.
    private(set) var adoptedTitle: String?
    /// The question after the task of a friend was ticked off; the root view shows it as soon as no other sheet is open.
    private(set) var contactPrompt: FriendContactPrompt?

    /// `rhythm` reads the three circles from the settings each time, so a change there reaches the lamp at once.
    init(store: FriendsStore, rhythm: @escaping () -> FriendRhythm, showNotice: @escaping (UndoCenter.Notice) -> Void,
         locale: Locale = .current, settings: AppSettings? = nil, tasks: FriendTaskAccess? = nil) {
        self.store = store
        self.rhythm = rhythm
        self.showNotice = showNotice
        self.locale = locale
        self.settings = settings
        self.tasks = tasks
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
        // A birthday in the next days leads the line; the history follows it.
        let birthday = status.birthdayInDays.map {
            FriendText.upcomingBirthdayText(daysAway: $0, today: store.today, calendar: calendar, locale: locale)
        }
        let history = ([birthday].compactMap { $0 }
            + [FriendText.historyText(status, today: store.today, calendar: calendar, locale: locale)]).joined(separator: " · ")
        return FriendRowData(id: entry.id, name: friend.displayName, firstName: Self.firstName(of: friend),
                             thumbnail: friend.thumbnail, level: status.level, history: history, rest: FriendText.restText(status),
                             accessibilityLabel: FriendText.rowLabel(name: friend.displayName, status: status),
                             hasBirthdayMark: birthday != nil, canSnooze: Self.canSnooze(status), isPaused: friend.isPaused)
    }

    /// "Später" moves the due day only when it lies inside the week: for a red person, and for a yellow one who is due within it.
    static func canSnooze(_ status: FriendLampStatus) -> Bool {
        guard !status.isSnoozed, let daysLeft = status.daysLeft else { return false }
        return (status.level == .red || status.level == .yellow) && daysLeft < FriendLamp.snoozeDays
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
            isFromContacts: friend.contactIdentifier != nil, birthday: friend.birthday, canSnooze: Self.canSnooze(status),
            isPaused: friend.isPaused, hasOpenTask: friendsWithOpenTask().contains(id))
    }

    /// The entries of the history, newest first.
    func history(of id: UUID) -> [FriendHistoryRow] {
        store.contacts(of: id).compactMap { record in
            guard let day = NoteDayKey.day(record.dayKey) else { return nil }
            return FriendHistoryRow(id: record.id, kind: record.kind, day: day,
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

    /// A missing preview means that the person or the entry being edited disappeared.
    func contactPreview(of draft: FriendContactDraft, for id: UUID, replacing contactID: UUID?)
        -> (isDuplicate: Bool, dueDay: PlanDay?, rhythmDays: Int)? {
        guard let contactID else {
            guard let days = rhythmDays(of: id) else { return nil }
            return (isDuplicate(draft, for: id), dueDay(of: draft, for: id), days)
        }
        guard let input = store.contactEditInput(for: id, replacing: contactID, rhythm: rhythm()) else { return nil }
        return (draft.duplicates(in: input.contacts),
                draft.dueDay(existing: input, today: today, calendar: store.calendar, clearsSnooze: false),
                input.rhythmDays)
    }

    /// Writes the entry of the sheet and shows the capsule that takes it back. `false` when nothing was written.
    @discardableResult
    func save(_ draft: FriendContactDraft, for id: UUID, source: FriendContactSource = .manual) -> Bool {
        guard let friend = store.friend(id),
              let entry = store.logContact(friendID: id, day: draft.day, kind: draft.kind, note: draft.note, source: source) else { return false }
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

    // MARK: Later and pause

    /// "Später": the person stays out of "Jetzt melden" for a week; the next red person moves up. Logging a contact ends it.
    func postpone(_ id: UUID) {
        store.snooze(id, until: store.today.adding(days: FriendLamp.snoozeDays, calendar: store.calendar))
    }

    func setPaused(_ id: UUID, _ paused: Bool) {
        store.setPaused(id, paused)
    }

    // MARK: Tasks of friends

    /// The people whose task "Bei … melden" is open. A link to a task that is gone does not count; while the local list is not
    /// loaded the links count as open, so nothing is suggested twice in the first moments of the app.
    private func friendsWithOpenTask() -> Set<UUID> {
        let open = tasks?.openKeys()
        return Set(store.friends().compactMap { friend -> UUID? in
            guard let key = friend.taskKey else { return nil }
            guard let open else { return friend.id }
            return open.contains(key) ? friend.id : nil
        })
    }

    func hasOpenTask(_ id: UUID) -> Bool { friendsWithOpenTask().contains(id) }

    /// Forgets the links to tasks that were deleted. Called when a screen appears, never while one is drawn; does nothing before the
    /// local list is loaded.
    func pruneStaleTaskKeys() {
        guard let open = tasks?.openKeys() else { return }
        for friend in store.friends() {
            if let key = friend.taskKey, !open.contains(key) { store.setTaskKey(nil, for: friend.id) }
        }
    }

    /// Creates the local task "Bei … melden" for today and remembers it at the person. `fromSuggestion` also ends the suggestion of
    /// the day. `false` when no task was created: unknown person, a task of this person is open or being created, or the write failed.
    @discardableResult
    func adoptTask(for id: UUID, fromSuggestion: Bool = false) async -> Bool {
        guard let tasks, let friend = store.friend(id), !adopting.contains(id), !friendsWithOpenTask().contains(id) else { return false }
        adopting.insert(id)
        defer { adopting.remove(id) }
        let day = store.today
        let title = FriendText.taskTitle(firstName: Self.firstName(of: friend))
        guard let key = await tasks.create(title, day) else { return false }
        store.setTaskKey(key, for: id)
        if fromSuggestion, let settings {
            settings.friendSuggestionDoneDayKey = NoteDayKey.string(day)
            adoptedTitle = title
        } else {
            var notice = UndoCenter.Notice(title: title, action: {})
            notice.caption = "Aufgabe angelegt"
            notice.symbol = "checklist"
            notice.showsAction = false
            notice.announcement = FriendText.adoptedText(taskTitle: title)
            showNotice(notice)
        }
        return true
    }

    // MARK: Suggestion in the morning start

    /// What the morning start shows: the first red person without an open task, unless the switch is off or today's suggestion was
    /// taken over already (then it says so). "Später" ends nothing: the next red person follows.
    var morningState: FriendMorningState {
        guard let settings, settings.friendMorningSuggestionEnabled else { return .hidden }
        let today = store.today
        if settings.friendSuggestionDoneDayKey == NoteDayKey.string(today) {
            return adoptedTitle.map { FriendMorningState.adopted(taskTitle: $0) } ?? FriendMorningState.hidden
        }
        let excluded = friendsWithOpenTask()
        let inputs = store.lampInputs(rhythm: rhythm())
        let calendar = store.calendar
        guard let entry = FriendLamp.suggestion(inputs, today: today, calendar: calendar, excluding: excluded),
              let row = rowData(for: entry) else { return .hidden }
        let others = FriendLamp.sections(inputs, today: today, calendar: calendar).now
            .filter { $0.id != entry.id && !excluded.contains($0.id) }.count
        return .suggestion(FriendMorningSuggestion(row: row, taskTitle: FriendText.taskTitle(firstName: row.firstName), othersWaiting: others))
    }

    // MARK: Question after ticking off the task

    /// From the hook of the completion of a task: when the task belongs to a friend, the question "Kontakt festhalten?" is set up and
    /// the link is dropped. The root view shows it as soon as no other sheet is open.
    func taskCompleted(_ id: TaskID) {
        guard let friend = store.friend(forTaskKey: id.key) else { return }
        store.setTaskKey(nil, for: friend.id)
        contactPrompt = FriendContactPrompt(friendID: friend.id, taskKey: id.key, firstName: Self.firstName(of: friend))
    }

    /// The tick was taken back: a question that is still open goes away and the task belongs to the person again. An entry that was
    /// written already stays; it can be deleted in the history.
    func taskReopened(_ id: TaskID) {
        guard let prompt = contactPrompt, prompt.taskKey == id.key else { return }
        contactPrompt = nil
        store.setTaskKey(id.key, for: prompt.friendID)
    }

    /// "Abbrechen" or a swipe away: nothing is written.
    func dismissContactPrompt() {
        contactPrompt = nil
    }

    /// "Sichern" of the question: writes the entry with the source "task". `false` when nothing was written.
    @discardableResult
    func saveContactPrompt(_ draft: FriendContactDraft) -> Bool {
        guard let prompt = contactPrompt else { return false }
        guard save(draft, for: prompt.friendID, source: .task) else { return false }
        contactPrompt = nil
        return true
    }
}
