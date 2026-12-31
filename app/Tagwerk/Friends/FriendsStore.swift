import Foundation
import Observation
import SwiftData
import TagwerkCore

/// What a contact import did.
struct FriendImportReport: Equatable {
    var added = 0
    var updated = 0
    var skipped = 0
}

/// The friends on this device and their contact history. The only place that writes `FriendRecord`, `FriendContactRecord` and
/// `FriendSuggestionDismissal`; views and models read through it. Nothing here leaves the device.
@MainActor
@Observable
final class FriendsStore {
    @ObservationIgnored let context: ModelContext
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored let calendar: Calendar
    @ObservationIgnored private let saveHistory: (ModelContext) throws -> Void
    /// Only the entry that cleared a snooze may restore it. A later snooze wins even if cancelled again.
    @ObservationIgnored private var snoozeClearedBy: [UUID: UUID] = [:]
    /// Bumped by every write (and by `noteExternalChange()`); views read it to follow changes.
    private(set) var revision = 0
    var noteDrafts = FriendNoteDrafts()

    init(context: ModelContext, now: @escaping () -> Date = Date.init, calendar: Calendar = .tagwerk,
         saveHistory: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.saveHistory = saveHistory
        self.context = context
        self.now = now
        self.calendar = calendar
    }

    /// The calendar day of the store's clock.
    var today: PlanDay { PlanDay(date: now(), calendar: calendar) }

    // MARK: Reading

    /// All people, oldest first.
    func friends() -> [FriendRecord] {
        _ = revision
        return ((try? context.fetch(FetchDescriptor<FriendRecord>())) ?? []).sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
    }

    func friend(_ id: UUID) -> FriendRecord? {
        _ = revision
        return friendRecord(id)
    }

    /// The history of a person, newest first (by day, then by the time it was written).
    func contacts(of friendID: UUID) -> [FriendContactRecord] {
        _ = revision
        return contactRecords(of: friendID).sorted { ($0.dayKey, $0.createdAt) > ($1.dayKey, $1.createdAt) }
    }

    /// People and entries as the rules of the lamp read them. Entries with an unreadable day or kind are left out.
    func lampInputs(rhythm: FriendRhythm, people: [FriendRecord]? = nil) -> [FriendLampInput] {
        _ = revision
        let allContacts = Dictionary(grouping: (try? context.fetch(FetchDescriptor<FriendContactRecord>())) ?? [], by: \.friendID)
        return (people ?? friends()).map { friend in
            let contacts = (allContacts[friend.id] ?? []).compactMap { record -> FriendContact? in
                Self.lampContact(record)
            }
            return Self.lampInput(friend, contacts: contacts, rhythm: rhythm)
        }
    }

    /// Re-read the same person and entry for both the preview and the final synchronous write.
    private func checkedHistory(_ original: FriendContactVersion) throws
        -> (person: FriendRecord, entry: FriendContactRecord, history: [FriendContactRecord]) {
        _ = revision
        let id = original.friendID
        guard let person = try context.fetch(FetchDescriptor<FriendRecord>(predicate: #Predicate { $0.id == id })).first
        else { throw FriendContactEditError.deleted }
        let history = try context.fetch(FetchDescriptor<FriendContactRecord>(predicate: #Predicate { $0.friendID == id }))
        let index = try original.checkedIndex(in: history.lazy.map(\.editVersion))
        return (person, history[index], history)
    }

    func contactEditInput(replacing original: FriendContactVersion, rhythm: FriendRhythm) throws -> FriendLampInput {
        let (person, _, history) = try checkedHistory(original)
        let others = history.compactMap { $0.id == original.id ? nil : Self.lampContact($0) }
        return Self.lampInput(person, contacts: others, rhythm: rhythm)
    }

    private static func lampContact(_ record: FriendContactRecord) -> FriendContact? {
        guard let day = NoteDayKey.day(record.dayKey), let kind = FriendContactKind(rawValue: record.kindRaw) else { return nil }
        return FriendContact(day: day, kind: kind)
    }

    private static func lampInput(_ friend: FriendRecord, contacts: [FriendContact], rhythm: FriendRhythm) -> FriendLampInput {
        FriendLampInput(id: friend.id, sortName: friend.sortName,
                        rhythmDays: rhythm.days(circle: friend.circle, custom: friend.customIntervalDays),
                        contacts: contacts, snoozedUntil: friend.snoozedUntilKey.flatMap(NoteDayKey.day),
                        isPaused: friend.isPaused, birthday: friend.birthday)
    }

    // MARK: Adding

    /// `nil` when both names are empty after trimming.
    @discardableResult
    func addFriend(givenName: String, familyName: String = "", circle: FriendCircle) -> FriendRecord? {
        let given = givenName.trimmingCharacters(in: .whitespacesAndNewlines)
        let family = familyName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !given.isEmpty || !family.isEmpty else { return nil }
        let record = FriendRecord(givenName: given, familyName: family, circle: circle, createdAt: now())
        context.insert(record)
        save()
        return record
    }

    /// Takes the people the picker returned. A person whose `contactIdentifier` is known gets the new name; the picture and the
    /// birthday are replaced when the picker delivered one (a missing field never wipes what the person kept, for instance a
    /// birthday entered by hand), the circle and the history stay. A person without any name is skipped.
    @discardableResult
    func importContacts(_ picked: [PickedContact], circle: FriendCircle) -> FriendImportReport {
        var report = FriendImportReport()
        var known: [String: FriendRecord] = [:]
        for friend in (try? context.fetch(FetchDescriptor<FriendRecord>())) ?? [] {
            if let identifier = friend.contactIdentifier { known[identifier] = friend }
        }
        for contact in picked {
            let given = contact.givenName.trimmingCharacters(in: .whitespacesAndNewlines)
            let family = contact.familyName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !given.isEmpty || !family.isEmpty else {
                report.skipped += 1
                continue
            }
            if let existing = known[contact.identifier] {
                existing.givenName = given
                existing.familyName = family
                if let thumbnail = contact.thumbnail { existing.thumbnail = thumbnail }
                if let birthday = contact.birthday {
                    existing.birthdayMonth = birthday.month
                    existing.birthdayDay = birthday.day
                }
                report.updated += 1
            } else {
                let record = FriendRecord(givenName: given, familyName: family, circle: circle, createdAt: now())
                record.contactIdentifier = contact.identifier
                record.thumbnail = contact.thumbnail
                record.birthdayMonth = contact.birthday?.month
                record.birthdayDay = contact.birthday?.day
                context.insert(record)
                known[contact.identifier] = record
                report.added += 1
            }
        }
        if report.added + report.updated > 0 { save() }
        return report
    }

    // MARK: Contact history

    /// Writes one entry. `nil` when the person does not exist, the day lies after today, or the person already has an entry of
    /// this kind on this day. A new entry ends a "Später".
    @discardableResult
    func logContact(friendID: UUID, day: PlanDay, kind: FriendContactKind, note: String = "", source: FriendContactSource = .manual,
                    eventKey: String? = nil) -> FriendContactRecord? {
        guard let friend = friendRecord(friendID), day <= today else { return nil }
        let dayKey = NoteDayKey.string(day)
        let isDuplicate = contactRecords(of: friendID).contains {
            ($0.dayKey == dayKey && $0.kindRaw == kind.rawValue) || (eventKey != nil && $0.eventKey == eventKey)
        }
        guard !isDuplicate else { return nil }
        let record = FriendContactRecord(friendID: friendID, dayKey: dayKey, kind: kind,
                                         note: note.trimmingCharacters(in: .whitespacesAndNewlines), source: source,
                                         eventKey: eventKey, createdAt: now())
        context.insert(record)
        snoozeClearedBy[friendID] = nil
        friend.snoozedUntilKey = nil
        save()
        return record
    }

    /// The confirmation keeps the values actually saved, including the trimmed note.
    func logContactWithUndo(_ draft: FriendContactDraft, for friend: FriendRecord,
                            source: FriendContactSource = .manual) -> (@MainActor () -> Void)? {
        let previous = friend.snoozedUntilKey.flatMap(NoteDayKey.day)
        guard let entry = logContact(friendID: friend.id, day: draft.day, kind: draft.kind,
                                     note: draft.note, source: source) else { return nil }
        let snapshot = FriendContactBackup(entry)
        let recordID = entry.persistentModelID
        let personID = friend.persistentModelID
        let snooze = source == .manual ? clearedSnooze(previous, by: entry) : nil
        return { [self] in
            guard let current = contactRecord(snapshot.id), current.persistentModelID == recordID,
                  FriendContactBackup(current) == snapshot,
                  let person = friendRecord(snapshot.friendID), person.persistentModelID == personID else { return }
            if let snooze, snoozeClearedBy[person.id] == snapshot.id {
                snoozeClearedBy[person.id] = nil
                if person.snoozedUntilKey == nil, snooze.until > today, historySnapshot(of: person.id) == snooze.history {
                    person.snoozedUntilKey = NoteDayKey.string(snooze.until)
                }
            }
            context.delete(current)
            save()
        }
    }

    private struct ClearedSnooze {
        let until: PlanDay
        let history: [PersistentIdentifier: FriendContactBackup]
    }

    private func clearedSnooze(_ until: PlanDay?, by entry: FriendContactRecord) -> ClearedSnooze? {
        guard let until, until > today,
              DateComponents(year: until.year, month: until.month, day: until.day).isValidDate(in: calendar) else { return nil }
        let history = historySnapshot(of: entry.friendID)
        guard history[entry.persistentModelID] != nil else { return nil }
        snoozeClearedBy[entry.friendID] = entry.id
        return ClearedSnooze(until: until, history: history)
    }

    /// Another writer can add a backdated contact or edit the history without advancing this store's clock.
    private func historySnapshot(of friendID: UUID) -> [PersistentIdentifier: FriendContactBackup] {
        Dictionary(uniqueKeysWithValues: contactRecords(of: friendID).map { ($0.persistentModelID, FriendContactBackup($0)) })
    }

    struct EveningRemoval {
        let personID: PersistentIdentifier
        let entries: [FriendContactBackup]
    }

    enum EveningChange {
        case unchanged, logged
        case removed(EveningRemoval)
    }

    private enum HistoryError: Error { case pendingChanges }

    // Cloud sync observes this context. Only roll it back if it was clean before this synchronous edit.
    private func commitHistory(_ edit: () -> Void) throws {
        guard !context.hasChanges else { throw HistoryError.pendingChanges }
        edit()
        do {
            try saveHistory(context)
            revision += 1
        } catch {
            context.rollback()
            throw error
        }
    }

    /// A menu choice always adds a kind. A regular tap toggles the entire day.
    func changeEveningContacts(for id: UUID, on day: PlanDay, adding kind: FriendContactKind? = nil) throws -> EveningChange {
        guard day <= today,
              let person = try context.fetch(FetchDescriptor<FriendRecord>(predicate: #Predicate { $0.id == id })).first
        else { return .unchanged }
        let key = NoteDayKey.string(day)
        let entries = try context.fetch(FetchDescriptor<FriendContactRecord>(predicate: #Predicate {
            $0.friendID == id && $0.dayKey == key
        }))
        if kind == nil, !entries.isEmpty {
            let removed = entries.filter { $0.note.isEmpty }
            guard !removed.isEmpty else { return .unchanged }
            let snapshot = EveningRemoval(personID: person.persistentModelID, entries: removed.map(FriendContactBackup.init))
            try commitHistory {
                for entry in removed { context.delete(entry) }
            }
            return .removed(snapshot)
        }

        let choice = kind ?? .met
        guard !entries.contains(where: { $0.kindRaw == choice.rawValue }) else { return .unchanged }
        try commitHistory {
            context.insert(FriendContactRecord(friendID: id, dayKey: key, kind: choice, note: "",
                                               source: .evening, eventKey: nil, createdAt: now()))
            person.snoozedUntilKey = nil
        }
        snoozeClearedBy[id] = nil
        return .logged
    }

    /// Keep a replacement person and newer entries intact. An event can have moved to another day.
    func restoreEveningContacts(_ removal: EveningRemoval) throws -> Bool {
        guard let first = removal.entries.first else { return false }
        let id = first.friendID
        guard let person = try context.fetch(FetchDescriptor<FriendRecord>(predicate: #Predicate { $0.id == id })).first,
              person.persistentModelID == removal.personID else { return false }
        let history = try context.fetch(FetchDescriptor<FriendContactRecord>(predicate: #Predicate { $0.friendID == id }))
        var kinds = Set(history.filter { $0.dayKey == first.dayKey }.map(\.kindRaw))
        var events = Set(history.compactMap(\.eventKey))
        var ids = Set<UUID>()
        var missing: [FriendContactBackup] = []
        for entry in removal.entries {
            let entryID = entry.id
            guard !kinds.contains(entry.kindRaw), entry.eventKey.map(events.contains) != true,
                  ids.insert(entryID).inserted,
                  try context.fetchCount(FetchDescriptor<FriendContactRecord>(predicate: #Predicate { $0.id == entryID })) == 0
            else { continue }
            missing.append(entry)
            kinds.insert(entry.kindRaw)
            if let event = entry.eventKey { events.insert(event) }
        }
        if !missing.isEmpty {
            try commitHistory {
                for entry in missing { context.insert(entry.makeRecord()) }
            }
        }
        return missing.count == removal.entries.count
    }

    func deleteContact(_ id: UUID, undo: UndoCenter? = nil) {
        guard let record = contactRecord(id) else { return }
        let copy = FriendContactRecord(friendID: record.friendID, dayKey: record.dayKey, kind: record.kind,
                                       note: record.note, source: record.source, eventKey: record.eventKey, createdAt: record.createdAt)
        copy.id = id
        context.delete(record)
        save()
        undo?.showDeletion(FriendText.kindName(copy.kind)) { [self] in
            guard friend(copy.friendID) != nil, !contacts(of: copy.friendID).contains(where: {
                $0.id == id || ($0.dayKey == copy.dayKey && $0.kindRaw == copy.kindRaw) ||
                    (copy.eventKey != nil && $0.eventKey == copy.eventKey)
            }) else { return }
            context.insert(copy)
            save()
        }
    }

    func updateContact(_ original: FriendContactVersion, day: PlanDay, kind: FriendContactKind, note: String) -> FriendContactEditError? {
        do {
            let (_, record, history) = try checkedHistory(original)
            guard day <= today else { return .future }
            let dayKey = NoteDayKey.string(day)
            guard !original.wouldDuplicate(dayKey: dayKey, kindRaw: kind.rawValue, in: history.lazy.map(\.editVersion)) else {
                return .duplicate
            }
            try commitHistory {
                record.dayKey = dayKey
                record.kindRaw = kind.rawValue
                record.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return nil
        } catch let error as FriendContactEditError {
            return error
        } catch {
            return .unavailable
        }
    }

    // MARK: Changing a person

    /// `false` when both names are empty after trimming.
    @discardableResult
    func rename(_ id: UUID, givenName: String, familyName: String) -> Bool {
        let given = givenName.trimmingCharacters(in: .whitespacesAndNewlines)
        let family = familyName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let friend = friendRecord(id), !given.isEmpty || !family.isEmpty else { return false }
        friend.givenName = given
        friend.familyName = family
        save()
        return true
    }

    func setCircle(_ id: UUID, _ circle: FriendCircle) {
        change(id) { $0.circleRaw = circle.rawValue }
    }

    /// An own rhythm in days (kept between 1 and 365), or `nil` to follow the circle again.
    func setCustomInterval(_ id: UUID, days: Int?) {
        change(id) { $0.customIntervalDays = days.map(FriendRhythm.clamped) }
    }

    func setNote(_ id: UUID, _ note: String) {
        change(id) { $0.note = note }
    }

    func finishNote(_ id: UUID) {
        let friend = friendRecord(id)
        guard let text = noteDrafts.finish(id, saved: friend?.note), let friend else { return }
        friend.note = text
        save()
    }

    func resolveNote(_ id: UUID, shown: FriendNoteDrafts.Conflict, choice: FriendNoteDrafts.Choice) {
        guard let friend = friendRecord(id),
              let text = noteDrafts.resolve(id, shown: shown, choice: choice, saved: friend.note) else { return }
        friend.note = text
        save()
    }

    /// Month and day without a year; `nil` removes it. An impossible month or day is refused (`false`).
    @discardableResult
    func setBirthday(_ id: UUID, _ birthday: FriendBirthday?) -> Bool {
        if let birthday, !(1...12).contains(birthday.month) || !(1...31).contains(birthday.day) { return false }
        guard friendRecord(id) != nil else { return false }
        change(id) {
            $0.birthdayMonth = birthday?.month
            $0.birthdayDay = birthday?.day
        }
        return true
    }

    /// "Später": the person stays out of the red until `day`.
    func snooze(_ id: UUID, until day: PlanDay) {
        snoozeClearedBy[id] = nil
        change(id) { $0.snoozedUntilKey = NoteDayKey.string(day) }
    }

    func clearSnooze(_ id: UUID) {
        change(id) { $0.snoozedUntilKey = nil }
    }

    func setPaused(_ id: UUID, _ paused: Bool) {
        change(id) { $0.isPaused = paused }
    }

    /// Remembers (or forgets, with `nil`) the task that "Als Aufgabe übernehmen" created for the person.
    func setTaskKey(_ key: String?, for id: UUID) {
        change(id) { $0.taskKey = key }
    }

    func friend(forTaskKey key: String) -> FriendRecord? {
        _ = revision
        return (try? context.fetch(FetchDescriptor<FriendRecord>()))?.first { $0.taskKey == key }
    }

    // MARK: Declined calendar suggestions

    func dismissSuggestion(eventKey: String, friendID: UUID, start: Date) {
        guard !dismissals().contains(where: { $0.eventKey == eventKey && $0.friendID == friendID }) else { return }
        context.insert(FriendSuggestionDismissal(eventKey: eventKey, friendID: friendID, start: start))
        save()
    }

    func dismissedPairs() -> Set<FriendEventPair> {
        _ = revision
        return Set(dismissals().map { FriendEventPair(eventKey: $0.eventKey, friendID: $0.friendID) })
    }

    /// Forgets the declines of events that started before `date`.
    func pruneDismissals(before date: Date) {
        let old = dismissals().filter { $0.start < date }
        guard !old.isEmpty else { return }
        old.forEach { context.delete($0) }
        save()
    }

    // MARK: Deleting

    /// Removes the person with their history and their declined suggestions.
    func deleteFriend(_ id: UUID, undo: UndoCenter? = nil) {
        guard let friend = friendRecord(id) else { return }
        remove([friend], history: contactRecords(of: id), ignored: dismissals().filter { $0.friendID == id }, undo: undo)
    }

    func deleteAll(undo: UndoCenter? = nil) {
        guard let people = try? context.fetch(FetchDescriptor<FriendRecord>()),
              let history = try? context.fetch(FetchDescriptor<FriendContactRecord>()),
              let ignored = try? context.fetch(FetchDescriptor<FriendSuggestionDismissal>()) else { return }
        remove(people, history: history, ignored: ignored, undo: undo)
    }

    /// The snapshots live only for this one undo offer. Copy values before deleting SwiftData records.
    private func remove(_ people: [FriendRecord], history: [FriendContactRecord], ignored: [FriendSuggestionDismissal],
                        undo: UndoCenter?) {
        let title = people.count == 1 ? people[0].displayName : String(localized: "\(people.count) Personen")
        let friends = people.map(FriendBackup.init)
        let contacts = history.map(FriendContactBackup.init)
        let declined = ignored.map { FriendSuggestionDismissal(eventKey: $0.eventKey, friendID: $0.friendID, start: $0.start) }
        for record in history { context.delete(record) }
        for record in ignored { context.delete(record) }
        for record in people {
            snoozeClearedBy[record.id] = nil
            noteDrafts.discard(record.id)
            context.delete(record)
        }
        save()
        guard let undo, !friends.isEmpty else { return }
        undo.showDeletion(title) { [self] in
            guard let current = try? context.fetch(FetchDescriptor<FriendRecord>()) else { return }
            let existing = Set(current.map(\.id))
            let imported = Set(current.compactMap(\.contactIdentifier))
            var restored = Set<UUID>()
            for friend in friends where !existing.contains(friend.id) {
                if let identifier = friend.contactIdentifier, imported.contains(identifier) { continue }
                context.insert(friend.makeRecord())
                restored.insert(friend.id)
            }
            guard !restored.isEmpty else { return }
            for record in contacts where restored.contains(record.friendID) { context.insert(record.makeRecord()) }
            for record in declined where restored.contains(record.friendID) { context.insert(record) }
            save()
        }
    }

    /// The records were replaced behind the store (a restore): everything that follows `revision` reads them again.
    func noteExternalChange() {
        snoozeClearedBy.removeAll()
        revision += 1
    }

    // MARK: Private

    private func change(_ id: UUID, _ mutation: (FriendRecord) -> Void) {
        guard let friend = friendRecord(id) else { return }
        mutation(friend)
        save()
    }

    private func friendRecord(_ id: UUID) -> FriendRecord? {
        try? context.fetch(FetchDescriptor<FriendRecord>(predicate: #Predicate { $0.id == id })).first
    }

    private func contactRecord(_ id: UUID) -> FriendContactRecord? {
        try? context.fetch(FetchDescriptor<FriendContactRecord>(predicate: #Predicate { $0.id == id })).first
    }

    private func contactRecords(of friendID: UUID) -> [FriendContactRecord] {
        (try? context.fetch(FetchDescriptor<FriendContactRecord>(predicate: #Predicate { $0.friendID == friendID }))) ?? []
    }

    private func dismissals() -> [FriendSuggestionDismissal] {
        (try? context.fetch(FetchDescriptor<FriendSuggestionDismissal>())) ?? []
    }

    private func save() {
        try? context.save()
        revision += 1
    }
}
