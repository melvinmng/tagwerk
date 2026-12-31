import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The friends store (storing, history, lamp inputs, import, deleting) on an in-memory container. All names are invented.
@MainActor
struct FriendsStoreTests {
    final class Clock { var now = testNow() }
    let container: ModelContainer
    let clock = Clock()
    let store: FriendsStore
    let calendar = testCalendar()
    /// Wednesday, 18 November 2026.
    let today = PlanDay(year: 2026, month: 11, day: 18)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        let clock = self.clock
        store = FriendsStore(context: container.mainContext, now: { clock.now }, calendar: testCalendar())
    }

    private func ago(_ days: Int) -> PlanDay { today.adding(days: -days, calendar: calendar) }

    @discardableResult
    private func addJonas(circle: FriendCircle = .close) throws -> FriendRecord {
        try #require(store.addFriend(givenName: "Jonas", familyName: "Weber", circle: circle))
    }

    // MARK: Adding

    @Test func addFriend_trimsAndRejectsEmptyNames() throws {
        let friend = try #require(store.addFriend(givenName: "  Jonas ", familyName: " Weber\n", circle: .close))
        #expect(friend.givenName == "Jonas" && friend.familyName == "Weber" && friend.circle == .close)
        #expect(friend.displayName == "Jonas Weber" && friend.sortName == "Weber Jonas")
        #expect(friend.createdAt == clock.now)
        #expect(store.addFriend(givenName: "   ", familyName: "\n", circle: .friends) == nil)
        #expect(store.addFriend(givenName: "", circle: .friends) == nil)
        #expect(store.friends().count == 1)
        // A single name (a company, "Hausverwaltung") is a person too.
        #expect(store.addFriend(givenName: "Hausverwaltung", circle: .acquaintances) != nil)
        #expect(store.addFriend(givenName: "", familyName: "Roth", circle: .friends) != nil)
    }

    @Test func detailNoteChecksTheLatestRecordOnExitAndBeforeResolving() throws {
        let friend = try addJonas()
        let id = friend.id
        store.setNote(id, "Newer")
        let untouched = store.revision
        store.finishNote(id)
        #expect(store.revision == untouched)
        #expect(friend.note == "Newer")

        store.noteDrafts.edit(id, displayed: friend.note, text: "Mine")
        store.setNote(id, "Other")
        let beforeExit = store.revision
        store.finishNote(id)
        store.finishNote(id)
        #expect(store.revision == beforeExit)
        #expect(friend.note == "Other")
        let shown = try #require(store.noteDrafts.conflict(for: id, saved: friend.note))
        store.setNote(id, "Latest")
        store.resolveNote(id, shown: shown, choice: .mine)
        #expect(friend.note == "Latest")
        let latest = try #require(store.noteDrafts.conflict(for: id, saved: friend.note))
        store.resolveNote(id, shown: latest, choice: .mine)
        #expect(friend.note == "Mine")
        #expect(store.noteDrafts.conflict(for: id, saved: friend.note) == nil)
    }

    // MARK: History

    @Test func logContact_storesDayKindAndSource() throws {
        let friend = try addJonas()
        let entry = try #require(store.logContact(friendID: friend.id, day: ago(2), kind: .called, note: " Geburtstag ",
                                                  source: .evening, eventKey: "evt-1"))
        #expect(entry.dayKey == "2026-11-16" && entry.kind == .called && entry.note == "Geburtstag")
        #expect(entry.source == .evening && entry.eventKey == "evt-1" && entry.friendID == friend.id)
        #expect(entry.createdAt == clock.now)
        // Today itself is allowed.
        #expect(store.logContact(friendID: friend.id, day: today, kind: .met) != nil)
    }

    @Test func logContact_forAnUnknownPerson_isRefused() {
        #expect(store.logContact(friendID: UUID(), day: today, kind: .met) == nil)
    }

    @Test func logContact_inTheFuture_isRefused() throws {
        let friend = try addJonas()
        #expect(store.logContact(friendID: friend.id, day: today.adding(days: 1, calendar: calendar), kind: .met) == nil)
        #expect(store.contacts(of: friend.id).isEmpty)
    }

    @Test func logContact_sameDayAndKindTwice_isRefused() throws {
        let friend = try addJonas()
        #expect(store.logContact(friendID: friend.id, day: today, kind: .met) != nil)
        #expect(store.logContact(friendID: friend.id, day: today, kind: .met, source: .evening) == nil)
        // Another kind or another day goes.
        #expect(store.logContact(friendID: friend.id, day: today, kind: .wrote) != nil)
        #expect(store.logContact(friendID: friend.id, day: ago(1), kind: .met) != nil)
        #expect(store.contacts(of: friend.id).count == 3)
        // Another person on the same day goes too.
        let other = try #require(store.addFriend(givenName: "David", familyName: "Aksoy", circle: .friends))
        #expect(store.logContact(friendID: other.id, day: today, kind: .met) != nil)
    }

    @Test func logContact_clearsSnooze() throws {
        let friend = try addJonas()
        store.snooze(friend.id, until: today.adding(days: FriendLamp.snoozeDays, calendar: calendar))
        #expect(friend.snoozedUntilKey == "2026-11-25")
        store.logContact(friendID: friend.id, day: ago(3), kind: .wrote)
        #expect(friend.snoozedUntilKey == nil)
    }

    @Test func undoLogKeepsANewerBackdatedContactEvenWithTheSameTimestamp() throws {
        let friend = try addJonas()
        store.snooze(friend.id, until: ago(-7))
        let undo = try #require(store.logContactWithUndo(FriendContactDraft(day: today), for: friend))
        let writer = FriendsStore(context: container.mainContext, now: { clock.now }, calendar: calendar)
        let later = try #require(writer.logContact(friendID: friend.id, day: ago(5), kind: .wrote, source: .evening))
        undo()
        #expect(store.contacts(of: friend.id).map(\.id) == [later.id])
        #expect(friend.snoozedUntilKey == nil)
    }

    @Test func undoLogPreservesANewerSnoozeEvenIfItWasCancelled() throws {
        let friend = try addJonas()
        let draft = FriendContactDraft(kind: .wrote, day: today)
        store.snooze(friend.id, until: ago(-2))
        let undo = try #require(store.logContactWithUndo(draft, for: friend))
        store.snooze(friend.id, until: ago(-7))
        undo()
        #expect(friend.snoozedUntilKey == "2026-11-25")
        #expect(store.contacts(of: friend.id).isEmpty)

        let secondUndo = try #require(store.logContactWithUndo(draft, for: friend))
        store.snooze(friend.id, until: ago(-5))
        friend.snoozedUntilKey = nil
        try container.mainContext.save()
        secondUndo()
        #expect(friend.snoozedUntilKey == nil)
        #expect(store.contacts(of: friend.id).isEmpty)
    }

    @Test func undoLogDoesNotRestoreASnoozeOnItsDueDay() throws {
        let friend = try addJonas()
        store.snooze(friend.id, until: ago(-1))
        let undo = try #require(store.logContactWithUndo(FriendContactDraft(day: today), for: friend))
        clock.now = ago(-1).startDate(in: calendar)
        undo()
        #expect(friend.snoozedUntilKey == nil)
        #expect(store.contacts(of: friend.id).isEmpty)
    }

    @Test(arguments: ["2026-11-17", "2026-11-31", "invalid"])
    func undoLogDiscardsExpiredAndInvalidSnoozeKeys(_ key: String) throws {
        let friend = try addJonas()
        friend.snoozedUntilKey = key
        let undo = try #require(store.logContactWithUndo(FriendContactDraft(day: today), for: friend))
        undo()
        #expect(friend.snoozedUntilKey == nil)
        #expect(store.contacts(of: friend.id).isEmpty)
    }

    @Test func undoLogRespectsChangesToEarlierHistory() throws {
        let friend = try addJonas()
        let earlier = try #require(store.logContact(friendID: friend.id, day: ago(21), kind: .met))
        store.snooze(friend.id, until: ago(-7))
        let undo = try #require(store.logContactWithUndo(FriendContactDraft(day: today), for: friend))
        #expect(store.updateContact(earlier.editVersion, day: ago(1), kind: .called, note: "Workshop") == nil)
        undo()
        #expect(store.contacts(of: friend.id).map(\.id) == [earlier.id])
        #expect(earlier.kind == .called && earlier.note == "Workshop")
        #expect(friend.snoozedUntilKey == nil)
    }

    @Test func undoLogIgnoresAReplacementWithTheSameValues() throws {
        let friend = try addJonas()
        store.snooze(friend.id, until: ago(-7))
        let undo = try #require(store.logContactWithUndo(FriendContactDraft(day: today), for: friend))
        let original = try #require(store.contacts(of: friend.id).first)
        let copy = FriendContactBackup(original)
        store.deleteContact(copy.id)
        container.mainContext.insert(copy.makeRecord())
        try container.mainContext.save()
        undo()
        #expect(store.contacts(of: friend.id).map(FriendContactBackup.init) == [copy])
        #expect(friend.snoozedUntilKey == nil)
    }

    @Test func undoLogDoesNotChangeAReplacementPerson() throws {
        let friend = try addJonas()
        store.snooze(friend.id, until: ago(-7))
        let undo = try #require(store.logContactWithUndo(FriendContactDraft(day: today), for: friend))
        let replacement = FriendBackup(friend).makeRecord()
        container.mainContext.delete(friend)
        container.mainContext.insert(replacement)
        try container.mainContext.save()
        undo()
        #expect(store.contacts(of: replacement.id).count == 1)
        #expect(replacement.snoozedUntilKey == nil)
    }

    @Test func contacts_newestFirst() throws {
        let friend = try addJonas()
        let older = try #require(store.logContact(friendID: friend.id, day: ago(10), kind: .met))
        let newest = try #require(store.logContact(friendID: friend.id, day: ago(1), kind: .wrote))
        clock.now = clock.now.addingTimeInterval(60)
        let sameDayLater = try #require(store.logContact(friendID: friend.id, day: ago(1), kind: .called))
        #expect(store.contacts(of: friend.id).map(\.id) == [sameDayLater.id, newest.id, older.id])
    }

    @Test func updateContact_changesFieldsAndRefusesFutureAndDuplicates() throws {
        let friend = try addJonas()
        let first = try #require(store.logContact(friendID: friend.id, day: ago(5), kind: .met, source: .evening, eventKey: "event"))
        let second = try #require(store.logContact(friendID: friend.id, day: ago(2), kind: .wrote))
        let id = first.id
        let createdAt = first.createdAt
        #expect(store.updateContact(first.editVersion, day: ago(4), kind: .called, note: "") == nil)
        #expect(store.updateContact(first.editVersion, day: ago(4), kind: .called, note: " Telefon ") == nil)
        #expect(store.updateContact(first.editVersion, day: today.adding(days: 1, calendar: calendar), kind: .called, note: "") == .future)
        #expect(store.updateContact(second.editVersion, day: ago(4), kind: .called, note: "") == .duplicate)
        #expect(store.updateContact(second.editVersion, day: ago(4), kind: .wrote, note: "") == nil)

        let history = store.contacts(of: friend.id)
        #expect(Set(history.map(\.id)) == [id, second.id])
        let edited = try #require(history.first { $0.id == id })
        #expect(edited.dayKey == "2026-11-14" && edited.kind == .called && edited.note == "Telefon")
        #expect(edited.source == .evening && edited.eventKey == "event" && edited.createdAt == createdAt)
    }

    @Test func staleContactEditsPreserveHistoryAndPersonNoteDraft() throws {
        let friend = try addJonas()
        store.noteDrafts.edit(friend.id, displayed: "", text: "Personal draft")
        let entry = try #require(store.logContact(friendID: friend.id, day: ago(5), kind: .met, note: "First"))
        for (day, kind, note) in [(ago(4), FriendContactKind.met, "First"), (ago(4), .called, "First"), (ago(4), .called, "")] {
            let original = entry.editVersion
            try #require(store.updateContact(original, day: day, kind: kind, note: note) == nil)
            let current = entry.editVersion
            let revision = store.revision
            #expect(store.updateContact(original, day: today, kind: .wrote, note: "Mine") == .changed)
            #expect(store.revision == revision)
            #expect(store.contacts(of: friend.id).map(\.editVersion) == [current])
        }
        let removed = entry.editVersion
        store.deleteContact(removed.id)
        #expect(store.updateContact(removed, day: today, kind: .wrote, note: "Mine") == .deleted)
        #expect(store.contacts(of: friend.id).isEmpty)
        #expect(store.noteDrafts.text(for: friend.id, saved: friend.note) == "Personal draft")
    }

    @Test func failedContactSaveCanRetryWithoutRollingBackPendingChanges() throws {
        enum Failure: Error { case write }
        let friend = try addJonas()
        let entry = try #require(store.logContact(friendID: friend.id, day: ago(5), kind: .met, note: "First"))
        let original = entry.editVersion
        let failing = FriendsStore(context: container.mainContext, now: store.now, calendar: calendar) { _ in throw Failure.write }
        #expect(failing.updateContact(original, day: today, kind: .called, note: "Mine") == .unavailable)
        #expect(entry.editVersion == original)
        #expect(failing.revision == 0)
        friend.note = "Pending"
        #expect(store.updateContact(original, day: today, kind: .called, note: "Mine") == .unavailable)
        #expect(friend.note == "Pending")
        try container.mainContext.save()
        #expect(store.updateContact(original, day: today, kind: .called, note: "Mine") == nil)
        #expect(entry.note == "Mine")
        #expect(friend.note == "Pending")
    }

    @Test func deleteContact_removesOnlyThatEntry() throws {
        let friend = try addJonas()
        let kept = try #require(store.logContact(friendID: friend.id, day: ago(5), kind: .met))
        let gone = try #require(store.logContact(friendID: friend.id, day: ago(2), kind: .met))
        store.deleteContact(gone.id)
        #expect(store.contacts(of: friend.id).map(\.id) == [kept.id])
    }

    // MARK: Lamp inputs

    @Test func lampInputs_mapCircleCustomRhythmAndContacts() throws {
        let jonas = try addJonas(circle: .close)
        let karl = try #require(store.addFriend(givenName: "Karl", familyName: "", circle: .close))
        store.setCustomInterval(karl.id, days: 7)
        let sophie = try #require(store.addFriend(givenName: "Sophie", familyName: "Brandt", circle: .acquaintances))
        store.logContact(friendID: jonas.id, day: ago(21), kind: .met)
        store.logContact(friendID: jonas.id, day: ago(3), kind: .wrote)
        store.setBirthday(jonas.id, FriendBirthday(month: 11, day: 20))
        store.snooze(sophie.id, until: ago(-7))
        store.setPaused(karl.id, true)

        let inputs = Dictionary(uniqueKeysWithValues: store.lampInputs(rhythm: FriendRhythm()).map { ($0.id, $0) })
        let jonasInput = try #require(inputs[jonas.id])
        #expect(jonasInput.sortName == "Weber Jonas" && jonasInput.rhythmDays == 14 && jonasInput.isPaused == false)
        #expect(Set(jonasInput.contacts) == [FriendContact(day: ago(21), kind: .met), FriendContact(day: ago(3), kind: .wrote)])
        #expect(jonasInput.birthday == FriendBirthday(month: 11, day: 20))
        // The own value of 7 beats the circle; a name without a family name sorts by the given name.
        let karlInput = try #require(inputs[karl.id])
        #expect(karlInput.rhythmDays == 7 && karlInput.isPaused && karlInput.sortName == "Karl")
        let sophieInput = try #require(inputs[sophie.id])
        #expect(sophieInput.rhythmDays == 84 && sophieInput.snoozedUntil == today.adding(days: 7, calendar: calendar))
        // Changed circle values reach the people.
        let changed = store.lampInputs(rhythm: FriendRhythm(closeDays: 21, friendsDays: 28, acquaintancesDays: 56))
        #expect(changed.first { $0.id == jonas.id }?.rhythmDays == 21)
        #expect(changed.first { $0.id == sophie.id }?.rhythmDays == 56)
        #expect(changed.first { $0.id == karl.id }?.rhythmDays == 7)
    }

    @Test func lampInputs_skipUnreadableDayKeys() throws {
        let friend = try addJonas()
        store.logContact(friendID: friend.id, day: ago(5), kind: .met)
        let broken = FriendContactRecord(friendID: friend.id, dayKey: "gestern", kind: .met, note: "", source: .manual, eventKey: nil,
                                         createdAt: clock.now)
        let unknownKind = FriendContactRecord(friendID: friend.id, dayKey: "2026-11-01", kind: .met, note: "", source: .manual,
                                              eventKey: nil, createdAt: clock.now)
        unknownKind.kindRaw = "visited"
        container.mainContext.insert(broken)
        container.mainContext.insert(unknownKind)
        try container.mainContext.save()
        let input = try #require(store.lampInputs(rhythm: FriendRhythm()).first)
        #expect(input.contacts == [FriendContact(day: ago(5), kind: .met)])
    }

    @Test func lampInputs_feedTheLampRules() throws {
        let friend = try addJonas(circle: .close)
        store.logContact(friendID: friend.id, day: ago(21), kind: .met)
        let sections = FriendLamp.sections(store.lampInputs(rhythm: FriendRhythm()), today: today, calendar: calendar)
        #expect(sections.now.map(\.id) == [friend.id] && sections.now.first?.status.daysLeft == -7)
    }

    // MARK: Import

    @Test func importContacts_addsUpdatesAndSkips() throws {
        let photo = Data([1, 2, 3])
        let report = store.importContacts([
            PickedContact(identifier: "id-mia", givenName: "Mia", familyName: "Sommer", thumbnail: photo,
                          birthday: FriendBirthday(month: 3, day: 4)),
            PickedContact(identifier: "id-lea", givenName: "Lea", familyName: "Hoffmann"),
            PickedContact(identifier: "id-none", givenName: " ", familyName: ""),
        ], circle: .friends)
        #expect(report == FriendImportReport(added: 2, updated: 0, skipped: 1))
        let mia = try #require(store.friends().first { $0.contactIdentifier == "id-mia" })
        #expect(mia.givenName == "Mia" && mia.thumbnail == photo && mia.birthday == FriendBirthday(month: 3, day: 4) && mia.circle == .friends)
        let lea = try #require(store.friends().first { $0.contactIdentifier == "id-lea" })
        store.setCircle(lea.id, .close)
        store.logContact(friendID: lea.id, day: ago(24), kind: .met)

        // A second choice of the same contact replaces name, picture and birthday and keeps circle and history.
        let newPhoto = Data([9, 9])
        let second = store.importContacts([
            PickedContact(identifier: "id-lea", givenName: "Lea", familyName: "Hoffmann-Berg", thumbnail: newPhoto,
                          birthday: FriendBirthday(month: 8, day: 1)),
            PickedContact(identifier: "id-noah", givenName: "Noah", familyName: "Berg"),
        ], circle: .acquaintances)
        #expect(second == FriendImportReport(added: 1, updated: 1, skipped: 0))
        #expect(store.friends().count == 3)
        #expect(lea.familyName == "Hoffmann-Berg" && lea.thumbnail == newPhoto && lea.birthday == FriendBirthday(month: 8, day: 1))
        #expect(lea.circle == .close && store.contacts(of: lea.id).count == 1)
        let noah = try #require(store.friends().first { $0.contactIdentifier == "id-noah" })
        #expect(noah.circle == .acquaintances)
    }

    @Test func importContacts_sameContactTwiceInOneChoice_isOnePerson() {
        let report = store.importContacts([
            PickedContact(identifier: "id-mia", givenName: "Mia", familyName: "Sommer"),
            PickedContact(identifier: "id-mia", givenName: "Mia", familyName: "Sommer-Berg"),
        ], circle: .friends)
        #expect(report == FriendImportReport(added: 1, updated: 1, skipped: 0))
        #expect(store.friends().map(\.familyName) == ["Sommer-Berg"])
    }

    @Test func importContacts_updateKeepsWhatThePickerDidNotDeliver() throws {
        store.importContacts([PickedContact(identifier: "id-mia", givenName: "Mia", familyName: "Sommer", thumbnail: Data([7]),
                                            birthday: FriendBirthday(month: 3, day: 4))], circle: .friends)
        let mia = try #require(store.friends().first)
        store.setBirthday(mia.id, FriendBirthday(month: 5, day: 6))
        store.importContacts([PickedContact(identifier: "id-mia", givenName: "Mia", familyName: "Sommer")], circle: .friends)
        #expect(mia.thumbnail == Data([7]) && mia.birthday == FriendBirthday(month: 5, day: 6))
    }

    // MARK: Changing a person

    @Test func rename_setCircleNoteBirthdayAndInterval() throws {
        let friend = try addJonas()
        #expect(store.rename(friend.id, givenName: " Jo ", familyName: "Weber-Roth"))
        #expect(friend.givenName == "Jo" && friend.familyName == "Weber-Roth")
        #expect(!store.rename(friend.id, givenName: " ", familyName: ""))
        #expect(friend.givenName == "Jo")
        store.setCircle(friend.id, .acquaintances)
        store.setNote(friend.id, "Mag Bouldern")
        #expect(friend.circle == .acquaintances && friend.note == "Mag Bouldern")
        store.setCustomInterval(friend.id, days: 1000)
        #expect(friend.customIntervalDays == 365)
        store.setCustomInterval(friend.id, days: 0)
        #expect(friend.customIntervalDays == 1)
        store.setCustomInterval(friend.id, days: nil)
        #expect(friend.customIntervalDays == nil)
        #expect(store.setBirthday(friend.id, FriendBirthday(month: 2, day: 29)))
        #expect(friend.birthdayMonth == 2 && friend.birthdayDay == 29)
        #expect(!store.setBirthday(friend.id, FriendBirthday(month: 13, day: 1)))
        #expect(!store.setBirthday(friend.id, FriendBirthday(month: 4, day: 0)))
        #expect(friend.birthdayMonth == 2)
        #expect(store.setBirthday(friend.id, nil))
        #expect(friend.birthday == nil)
    }

    @Test func snooze_andPause_roundTrip() throws {
        let friend = try addJonas()
        store.snooze(friend.id, until: today.adding(days: 7, calendar: calendar))
        store.setPaused(friend.id, true)
        #expect(friend.snoozedUntilKey == "2026-11-25" && friend.isPaused)
        store.setPaused(friend.id, false)
        #expect(!friend.isPaused)
        // An unknown person changes nothing and does not crash.
        store.snooze(UUID(), until: today)
        store.setPaused(UUID(), true)
        #expect(store.friends().count == 1)
    }

    @Test func taskKey_roundTripsAndFindsTheFriend() throws {
        let friend = try addJonas()
        let other = try #require(store.addFriend(givenName: "David", familyName: "Aksoy", circle: .friends))
        store.setTaskKey("local:1234", for: friend.id)
        #expect(store.friend(forTaskKey: "local:1234")?.id == friend.id)
        #expect(store.friend(forTaskKey: "local:other") == nil)
        store.setTaskKey(nil, for: friend.id)
        #expect(store.friend(forTaskKey: "local:1234") == nil && other.taskKey == nil)
    }

    // MARK: Revision

    @Test func everyWrite_bumpsTheRevision() throws {
        let revision = store.revision
        let friend = try addJonas()
        #expect(store.revision > revision)
        let afterAdd = store.revision
        store.setNote(friend.id, "x")
        #expect(store.revision > afterAdd)
        let afterNote = store.revision
        store.noteExternalChange()
        #expect(store.revision > afterNote)
    }

    // MARK: Deleting

    @Test func deleteFriend_removesHistoryAndDismissals() throws {
        let jonas = try addJonas()
        let david = try #require(store.addFriend(givenName: "David", familyName: "Aksoy", circle: .friends))
        store.logContact(friendID: jonas.id, day: ago(3), kind: .met)
        store.logContact(friendID: david.id, day: ago(3), kind: .met)
        store.dismissSuggestion(eventKey: "evt-1", friendID: jonas.id, start: clock.now)
        store.dismissSuggestion(eventKey: "evt-1", friendID: david.id, start: clock.now)

        store.deleteFriend(jonas.id)

        #expect(store.friends().map(\.id) == [david.id])
        #expect(store.contacts(of: jonas.id).isEmpty && store.contacts(of: david.id).count == 1)
        #expect(store.dismissedPairs() == [FriendEventPair(eventKey: "evt-1", friendID: david.id)])
    }

    @Test func deleteAll_leavesNothing() throws {
        let friend = try addJonas()
        store.logContact(friendID: friend.id, day: ago(3), kind: .met)
        store.dismissSuggestion(eventKey: "evt-1", friendID: friend.id, start: clock.now)
        store.deleteAll()
        let context = container.mainContext
        #expect(try context.fetchCount(FetchDescriptor<FriendRecord>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<FriendContactRecord>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<FriendSuggestionDismissal>()) == 0)
    }

    @Test func undoDeleteAllRestoresTheWholeSelectionWithoutReplacingNewPeople() throws {
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let jonas = try addJonas().id
        let lea = try #require(store.addFriend(givenName: "Lea", circle: .friends)).id
        store.setNote(jonas, "Call after the workshop")
        store.setTaskKey("local:workshop", for: jonas)
        store.setCustomInterval(lea, days: 16)
        store.setPaused(lea, true)
        let meeting = try #require(store.logContact(friendID: jonas, day: ago(3), kind: .met, note: "Workshop")).id
        store.dismissSuggestion(eventKey: "event", friendID: lea, start: clock.now)
        let before = store.friends().map(FriendBackup.init)
        store.deleteAll(undo: undo)
        #expect(store.friends().isEmpty)
        #expect(store.contacts(of: jonas).isEmpty)
        #expect(store.dismissedPairs().isEmpty)
        #expect(undo.notice?.title == "2 Personen")
        let newID = try #require(store.addFriend(givenName: "Mia", circle: .close)).id
        undo.perform()
        #expect(store.friends().filter { $0.id != newID }.map(FriendBackup.init) == before)
        #expect(store.friend(newID)?.displayName == "Mia")
        #expect(store.contacts(of: jonas).map(\.id) == [meeting])
        #expect(store.contacts(of: jonas).first?.note == "Workshop")
        #expect(store.dismissedPairs() == [FriendEventPair(eventKey: "event", friendID: lea)])
        #expect(undo.notice == nil)
    }

    @Test func undoDoesNotDuplicateAReimportedContactOrRestoreOrphanHistory() throws {
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        store.importContacts([PickedContact(identifier: "sample", givenName: "Sam")], circle: .friends)
        let id = try #require(store.friends().first).id
        store.logContact(friendID: id, day: today, kind: .called)
        store.dismissSuggestion(eventKey: "event", friendID: id, start: clock.now)
        store.deleteFriend(id, undo: undo)
        store.importContacts([PickedContact(identifier: "sample", givenName: "Alex")], circle: .close)
        undo.perform()
        #expect(store.friends().map(\.displayName) == ["Alex"])
        #expect(store.contacts(of: id).isEmpty)
        #expect(store.dismissedPairs().isEmpty)
    }

    @Test func dismissals_storeAndPrune() throws {
        let friend = try addJonas()
        let old = clock.now.addingTimeInterval(-20 * 86_400)
        store.dismissSuggestion(eventKey: "evt-old", friendID: friend.id, start: old)
        store.dismissSuggestion(eventKey: "evt-new", friendID: friend.id, start: clock.now)
        // The same pair twice is one decline.
        store.dismissSuggestion(eventKey: "evt-new", friendID: friend.id, start: clock.now)
        #expect(store.dismissedPairs().count == 2)
        store.pruneDismissals(before: clock.now.addingTimeInterval(-14 * 86_400))
        #expect(store.dismissedPairs() == [FriendEventPair(eventKey: "evt-new", friendID: friend.id)])
    }

    // MARK: Schema and settings

    @Test func schema_containsTheThreeModels() {
        let names = Set(ModelContainerFactory.schema.entities.map(\.name))
        #expect(names.isSuperset(of: ["FriendRecord", "FriendContactRecord", "FriendSuggestionDismissal"]))
    }

    @Test func settings_defaultsAre14_28_84_andSwitchesOn() throws {
        let settings = try AppSettings.current(in: container.mainContext)
        #expect(settings.friendCloseDays == 14 && settings.friendFriendsDays == 28 && settings.friendAcquaintancesDays == 84)
        #expect(settings.friendMorningSuggestionEnabled && settings.friendEveningQuestionEnabled && settings.friendCalendarSuggestionsEnabled)
        #expect(settings.friendSuggestionDoneDayKey == nil)
        #expect(settings.friendRhythm == FriendRhythm())
        settings.friendRhythm = FriendRhythm(closeDays: 0, friendsDays: 42, acquaintancesDays: 9999)
        #expect(settings.friendCloseDays == 1 && settings.friendFriendsDays == 42 && settings.friendAcquaintancesDays == 365)
    }
}
