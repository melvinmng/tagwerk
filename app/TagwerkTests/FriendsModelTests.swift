import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The friends model: the sections of the lamp, the counts and texts of the row in "Aufgaben", and "Heute gesehen". All names are invented.
@MainActor
struct FriendsModelTests {
    final class Box {
        var now = testNow()
        var rhythm = FriendRhythm()
        var notices: [UndoCenter.Notice] = []
    }

    let container: ModelContainer
    let box = Box()
    let store: FriendsStore
    let model: FriendsModel
    let calendar = testCalendar()
    /// Wednesday, 18 November 2026.
    let today = PlanDay(year: 2026, month: 11, day: 18)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        let box = self.box
        store = FriendsStore(context: container.mainContext, now: { box.now }, calendar: testCalendar())
        model = FriendsModel(store: store, rhythm: { box.rhythm }, showNotice: { box.notices.append($0) },
                             locale: Locale(identifier: "de_DE"))
    }

    private func ago(_ days: Int) -> PlanDay { today.adding(days: -days, calendar: calendar) }

    /// A person with one meeting `days` days ago.
    @discardableResult
    private func add(_ given: String, _ family: String = "", circle: FriendCircle = .close, metDaysAgo days: Int? = nil) throws -> FriendRecord {
        let friend = try #require(store.addFriend(givenName: given, familyName: family, circle: circle))
        if let days { store.logContact(friendID: friend.id, day: ago(days), kind: .met) }
        return friend
    }

    // MARK: Sections and counts

    @Test func circleFilterKeepsOrderAndPersonalIntervalsBeyondThreeDueFriends() throws {
        for days in 16...19 {
            try add("Nina \(days)", "Müller", metDaysAgo: days)
        }
        let other = try add("Nina", "Müller", circle: .friends, metDaysAgo: 45)
        let custom = try add("Ada", circle: .close, metDaysAgo: 8)
        store.setCustomInterval(custom.id, days: 7)
        let original = model.sections
        let close = model.sections(in: .close)
        #expect(close.now == original.now.filter { $0.id != other.id })
        #expect(close.now.first { $0.id == custom.id }?.input.rhythmDays == 7)
        let filter = FriendsListFilter(circle: .close)
        #expect(filter.visibleNow(in: close, expanded: false).count == 5)
        let combined = FriendsListFilter(circle: .close, searchText: "nina muller")
        #expect(combined.visibleNow(in: close.matchingNames(combined.query), expanded: false).count == 4)
        let blank = FriendsListFilter(searchText: "  ")
        #expect(blank.visibleNow(in: original, expanded: false).count == 3)
        #expect(blank.visibleNow(in: original, expanded: true).count == original.now.count)
        #expect(model.sections(in: .friends).now.map(\.id) == [other.id])
        #expect(model.sections(in: .acquaintances).isEmpty)
        #expect(model.sections(in: nil) == original)
    }

    @Test func circleFilterReflectsMovesAcrossSectionsAndPausedFriends() throws {
        let friend = try add("Nina", "Roth", metDaysAgo: 16)
        #expect(model.sections(in: .close).now.map(\.id) == [friend.id])
        store.setCircle(friend.id, .friends)
        #expect(model.sections(in: .close).isEmpty)
        #expect(model.sections(in: .friends).fine.map(\.id) == [friend.id])
        store.setPaused(friend.id, true)
        store.setCircle(friend.id, .acquaintances)
        #expect(model.sections(in: .friends).isEmpty)
        #expect(model.sections(in: .acquaintances).matchingNames("roth").paused.map(\.id) == [friend.id])
    }

    @Test func overviewTracksMidnightEditsDeletionAndExternalReplacement() throws {
        let friend = try add("Mira", metDaysAgo: 13)
        let entry = try #require(model.sections.soon.first)
        #expect(model.redCount == 0)
        box.now = today.adding(days: 1, calendar: calendar).startDate(in: calendar)
        #expect(model.redCount == 1)
        #expect(model.rowData(for: entry)?.level == .red)
        #expect(store.rename(friend.id, givenName: "Ada", familyName: ""))
        #expect(model.rowData(for: entry)?.firstName == "Ada")
        #expect(model.entrySubtitle.contains("Ada"))
        store.setPaused(friend.id, true)
        #expect(model.redCount == 0)
        #expect(model.rowData(for: entry)?.isPaused == true)
        store.setPaused(friend.id, false)
        #expect(model.redCount == 1)
        // A direct save, as during a restore, precedes the store notification.
        friend.givenName = "Mila"
        try container.mainContext.save()
        #expect(model.entrySubtitle.contains("Mila"))
        store.noteExternalChange()
        #expect(model.rowData(for: entry)?.firstName == "Mila")
        store.deleteFriend(friend.id)
        #expect(!model.hasFriends && model.rowData(for: entry) == nil)
    }

    @Test func derivedReadsReuseOnlyCleanMatchingRevisions() throws {
        let friend = try add("Mira")
        let cache = RevisionCache<Int, String>(context: container.mainContext)
        var reads = 0
        func read(cacheable: Bool = true) -> String {
            cache.value(for: store.revision, cacheable: cacheable) {
                reads += 1
                return friend.givenName
            }
        }
        #expect(read() == "Mira")
        #expect(read() == "Mira")
        #expect(reads == 1)
        friend.givenName = "Ada"
        #expect(read() == "Ada")
        try container.mainContext.save()
        #expect(read() == "Ada")
        #expect(reads == 3)
        store.noteExternalChange()
        #expect(read() == "Ada")
        #expect(reads == 4)
        #expect(read(cacheable: false) == "Ada")
        #expect(read() == "Ada")
        #expect(reads == 6)
    }

    @Test func redCount_countsEveryRedPerson_whileTheListShowsThree() throws {
        // Close circle: 14 days. All four are overdue.
        for (name, days) in [("Jonas", 21), ("David", 20), ("Ben", 19), ("Nina", 16)] { try add(name, metDaysAgo: days) }
        try add("Tim", metDaysAgo: 2)
        #expect(model.redCount == 4)
        #expect(model.visibleNow.count == FriendLamp.visibleNowLimit)
        #expect(model.hiddenNowCount == 1)
        #expect(model.visibleNow.map(\.id) == model.sections.now.prefix(3).map(\.id))
    }

    @Test func hiddenNowCount_isZeroWithThreeOrFewer() throws {
        try add("Jonas", metDaysAgo: 21)
        try add("David", metDaysAgo: 20)
        #expect(model.redCount == 2 && model.hiddenNowCount == 0 && model.visibleNow.count == 2)
    }

    @Test func sections_followTheCirclesOfTheSettings() throws {
        let david = try add("David", circle: .friends, metDaysAgo: 41)
        #expect(model.sections.now.map(\.id) == [david.id])
        box.rhythm = FriendRhythm(closeDays: 14, friendsDays: 42, acquaintancesDays: 84)
        #expect(model.sections.now.isEmpty && model.sections.soon.map(\.id) == [david.id])
    }

    @Test func rowData_namesPersonLevelAndTexts() throws {
        let jonas = try add("Jonas", "Weber", metDaysAgo: 21)
        let entry = try #require(model.sections.now.first)
        let data = try #require(model.rowData(for: entry))
        #expect(data.id == jonas.id && data.name == "Jonas Weber" && data.firstName == "Jonas")
        #expect(data.level == .red && data.rest == "seit 7 Tagen dran" && data.history == "Zuletzt gesehen vor 3 Wochen")
        #expect(data.accessibilityLabel == "Jonas Weber, Melde dich, seit 7 Tagen dran")
        #expect(data.detailLine == "Zuletzt gesehen vor 3 Wochen · seit 7 Tagen dran")
    }

    @Test func firstName_fallsBackToTheFamilyName() throws {
        let company = try #require(store.addFriend(givenName: "", familyName: "Roth", circle: .friends))
        #expect(FriendsModel.firstName(of: company) == "Roth")
    }

    // MARK: Row in "Aufgaben"

    @Test func entry_withoutFriends_invitesToAddSome() {
        #expect(!model.hasFriends)
        #expect(model.entrySubtitle == "Freunde hinzufügen" && model.entryCount == nil)
        #expect(model.entryValue == "Freunde hinzufügen")
    }

    @Test func entry_namesTheMostUrgentAndCountsAllRedPeople() throws {
        // Overdue shares of the rhythm: Jonas 7/14, David 6/14, Ben 5/14, Nina 2/14.
        for (name, days) in [("Nina", 16), ("Ben", 19), ("David", 20), ("Jonas", 21)] { try add(name, metDaysAgo: days) }
        #expect(model.entrySubtitle == "Jonas, David und 2 weitere melden")
        #expect(model.entryCount == "4")
        #expect(model.entryValue == "Jonas, David und 2 weitere melden, 4 Personen warten")
    }

    @Test func entry_withOnlyYellow_namesTheFirstOfThem() throws {
        try add("Lea", circle: .friends, metDaysAgo: 24)
        try add("Tim", circle: .friends, metDaysAgo: 2)
        #expect(model.entrySubtitle == "Bald: Lea" && model.entryCount == nil)
    }

    @Test func entry_withOnlyGreenOrOpenPeople_saysAllGood() throws {
        try add("Tim", circle: .friends, metDaysAgo: 2)
        try add("Sophie")
        #expect(model.entrySubtitle == "Alles gut" && model.entryCount == nil)
    }

    // MARK: Heute gesehen

    @Test func markSeenToday_writesAMeetingAndOffersUndo() throws {
        let jonas = try add("Jonas", "Weber", metDaysAgo: 21)
        #expect(model.markSeenToday(jonas.id) == .logged)
        let entries = store.contacts(of: jonas.id)
        #expect(entries.count == 2 && entries.first?.dayKey == "2026-11-18" && entries.first?.kind == .met && entries.first?.source == .manual)
        #expect(model.sections.fine.map(\.id) == [jonas.id])
        let notice = try #require(box.notices.last)
        #expect(notice.title == "Jonas Weber" && notice.showsAction)
        notice.action()
        #expect(store.contacts(of: jonas.id).count == 1)
        #expect(model.sections.now.map(\.id) == [jonas.id])
    }

    @Test func markSeenToday_twice_saysAlreadyLoggedAndWritesNothing() throws {
        let jonas = try add("Jonas")
        #expect(model.markSeenToday(jonas.id) == .logged)
        #expect(model.markSeenToday(jonas.id) == .alreadyLogged)
        #expect(store.contacts(of: jonas.id).count == 1)
        let notice = try #require(box.notices.last)
        #expect(notice.title == "Jonas" && !notice.showsAction)
    }

    @Test func markSeenToday_forAnUnknownPerson_doesNothing() {
        #expect(model.markSeenToday(UUID()) == .unknownFriend)
        #expect(box.notices.isEmpty)
    }

    @Test func undo_removesOnlyTheEntryItWrote() throws {
        let jonas = try add("Jonas", metDaysAgo: 3)
        store.logContact(friendID: jonas.id, day: today, kind: .called)
        model.markSeenToday(jonas.id)
        try #require(box.notices.last).action()
        let kinds = store.contacts(of: jonas.id).map(\.kind)
        #expect(kinds.count == 2 && kinds.contains(.called) && kinds.contains(.met))
    }

    @Test func undoSeenTodayRestoresTheOriginalSnoozeAndLampAfterMidnight() throws {
        let friend = try add("Jonas", metDaysAgo: 21)
        model.postpone(friend.id)
        let history = model.history(of: friend.id)
        #expect(model.markSeenToday(friend.id) == .logged)
        #expect(friend.snoozedUntilKey == nil)
        #expect(model.sections.fine.first?.status.isSnoozed == false)

        box.now = ago(-1).startDate(in: calendar)
        try #require(box.notices.last).action()
        #expect(friend.snoozedUntilKey == "2026-11-25")
        #expect(model.history(of: friend.id) == history)
        let status = try #require(model.sections.fine.first?.status)
        #expect(status.isSnoozed && status.daysLeft == 6)
    }

    @Test func undoSeenTodayKeepsAnEditedMeetingAndLeavesTheSnoozeCleared() throws {
        let friend = try add("Jonas", metDaysAgo: 21)
        model.postpone(friend.id)
        #expect(model.markSeenToday(friend.id) == .logged)
        let version = try #require(model.history(of: friend.id).first).version
        #expect(store.updateContact(version, day: today, kind: .met, note: "Workshop") == nil)
        let revision = store.revision
        try #require(box.notices.last).action()
        #expect(store.revision == revision)
        #expect(model.history(of: friend.id).first?.note == "Workshop")
        #expect(friend.snoozedUntilKey == nil)
    }

    // MARK: Contact sheet

    @Test func save_writesTheEntryAndOffersUndo() throws {
        let david = try add("David", circle: .friends, metDaysAgo: 41)
        let draft = FriendContactDraft(kind: .wrote, day: today, note: " Zum Geburtstag gratuliert ")
        #expect(model.save(draft, for: david.id))
        let newest = try #require(store.contacts(of: david.id).first)
        #expect(newest.kind == .wrote && newest.note == "Zum Geburtstag gratuliert" && newest.source == .manual)
        // A message holds a quarter of 28 days (7): David leaves "Jetzt melden" and is due again in a week.
        #expect(model.sections.soon.map(\.id) == [david.id])
        let notice = try #require(box.notices.last)
        #expect(notice.title == "David" && notice.showsAction)
        notice.action()
        #expect(store.contacts(of: david.id).count == 1 && model.sections.now.map(\.id) == [david.id])
    }

    @Test func undoDraftRestoresOnlyTheSnoozeAndKeepsUnrelatedChanges() throws {
        let friend = try add("David", metDaysAgo: 21)
        let other = try add("Lea")
        store.snooze(friend.id, until: ago(-3))
        let draft = FriendContactDraft(kind: .called, day: ago(2), note: " Workshop ")
        #expect(model.save(draft, for: friend.id))
        #expect(friend.snoozedUntilKey == nil)
        store.setPaused(friend.id, true)
        store.setNote(friend.id, "Birthday")
        store.logContact(friendID: other.id, day: today, kind: .wrote)
        let revision = store.revision

        try #require(box.notices.last).action()
        #expect(store.revision == revision + 1)
        #expect(friend.snoozedUntilKey == "2026-11-21")
        #expect(friend.isPaused && friend.note == "Birthday")
        #expect(model.history(of: friend.id).map(\.day) == [ago(21)])
        #expect(model.history(of: other.id).map(\.kind) == [.wrote])
    }

    @Test func save_refusesADuplicateAndAFutureDay() throws {
        let david = try add("David", metDaysAgo: 3)
        #expect(!model.save(FriendContactDraft(kind: .met, day: ago(3)), for: david.id))
        #expect(!model.save(FriendContactDraft(kind: .met, day: today.adding(days: 1, calendar: calendar)), for: david.id))
        #expect(box.notices.isEmpty && store.contacts(of: david.id).count == 1)
        #expect(model.isDuplicate(FriendContactDraft(kind: .met, day: ago(3)), for: david.id))
    }

    @Test func dueDay_andRhythm_followTheCircleAndTheDraft() throws {
        let david = try add("David", circle: .friends, metDaysAgo: 41)
        #expect(model.rhythmDays(of: david.id) == 28)
        let due = model.dueDay(of: FriendContactDraft(kind: .wrote, day: today), for: david.id)
        #expect(due == today.adding(days: 7, calendar: calendar))
        #expect(model.name(of: david.id) == "David" && model.name(of: UUID()) == "")
    }

    @Test func editingReplacesOneContactInTheLampAndKeepsTheSnooze() throws {
        let jonas = try add("Jonas", metDaysAgo: 11)
        let entry = try #require(store.logContact(friendID: jonas.id, day: today, kind: .met))
        let opened = try #require(model.history(of: jonas.id).first).version
        let original = FriendContactDraft(kind: .met, day: today)
        let duplicate = FriendContactDraft(kind: .met, day: ago(11))
        let edit = FriendContactDraft(kind: .wrote, day: ago(2))

        #expect(model.contactPreview(of: original, for: jonas.id, replacing: entry.editVersion)?.isDuplicate == false)
        #expect(model.contactPreview(of: duplicate, for: jonas.id, replacing: entry.editVersion)?.isDuplicate == true)
        #expect(model.contactPreview(of: edit, for: jonas.id, replacing: entry.editVersion)?.dueDay == ago(-3))
        #expect(model.detail(for: jonas.id)?.level == .green)
        #expect(store.updateContact(opened, day: edit.day, kind: edit.kind, note: edit.note) == nil)
        #expect(model.contactPreview(of: original, for: jonas.id, replacing: opened)?.error == .changed)
        #expect(model.detail(for: jonas.id)?.level == .yellow)

        store.snooze(jonas.id, until: ago(-7))
        #expect(model.contactPreview(of: edit, for: jonas.id, replacing: entry.editVersion)?.dueDay == ago(-7))
        #expect(store.updateContact(entry.editVersion, day: edit.day, kind: edit.kind, note: "Umzug") == nil)
        #expect(jonas.snoozedUntilKey == NoteDayKey.string(ago(-7)))
        let removed = entry.editVersion
        store.deleteContact(removed.id)
        #expect(model.contactPreview(of: edit, for: jonas.id, replacing: removed)?.error == .deleted)
        #expect(store.updateContact(removed, day: edit.day, kind: edit.kind, note: "Umzug") == .deleted)
        #expect(box.notices.isEmpty)
    }

    // MARK: Page of a person

    @Test func detail_namesCircleRhythmAndLamp() throws {
        let jonas = try add("Jonas", "Weber", metDaysAgo: 21)
        var data = try #require(model.detail(for: jonas.id))
        #expect(data.name == "Jonas Weber" && data.circleLine == "Enge Freunde · alle 2 Wochen" && data.level == .red)
        #expect(data.statusLine == "Zuletzt gesehen vor 3 Wochen · seit 7 Tagen dran" && data.customDays == nil && data.rhythmDays == 14)
        #expect(!data.isFromContacts && data.birthdayLine == nil)
        store.setCustomInterval(jonas.id, days: 25)
        data = try #require(model.detail(for: jonas.id))
        #expect(data.customDays == 25 && data.rhythmDays == 25 && data.level == .yellow && data.circleLine == "Enge Freunde · alle 25 Tage")
        #expect(model.detail(for: UUID()) == nil)
    }

    @Test func history_listsNewestFirstWithKindAndNote() throws {
        let jonas = try add("Jonas", metDaysAgo: 21)
        store.logContact(friendID: jonas.id, day: ago(5), kind: .wrote, note: "Umzug")
        let rows = model.history(of: jonas.id)
        #expect(rows.map(\.kind) == [.wrote, .met] && rows.first?.note == "Umzug")
        #expect(rows.map(\.day) == [ago(5), ago(21)])
        // The separators of the date style belong to the system; the parts are what matters.
        let dayText = try #require(rows.first?.dayText)
        #expect(dayText.hasPrefix("Fr") && dayText.contains("13") && dayText.contains("Nov"), "\(dayText)")
        store.deleteContact(try #require(rows.first).id)
        #expect(model.history(of: jonas.id).count == 1)
    }

    @Test func addPerson_keepsNamesakesSeparate() throws {
        let original = try add("Jonas", "Weber", circle: .close)
        #expect(model.addPerson(givenName: "Jonas", familyName: "Weber", circle: .friends))
        let people = store.friends()
        #expect(people.count == 2)
        #expect(people.first { $0.id == original.id }?.circle == .close)
        #expect(people.first { $0.id != original.id }?.circle == .friends)
    }

    @Test func addPerson_needsAName_andLandsInNoEntryYet() throws {
        #expect(!model.addPerson(givenName: "  ", familyName: "", circle: .friends))
        #expect(model.addPerson(givenName: "Sophie", familyName: "Brandt", circle: .acquaintances))
        let entry = try #require(model.sections.open.first)
        #expect(model.rowData(for: entry)?.name == "Sophie Brandt")
    }

    @Test func refreshFromContacts_updatesOnlyThePersonItCameFrom() throws {
        let report = store.importContacts([PickedContact(identifier: "lea", givenName: "Lea", familyName: "Hoffmann", thumbnail: nil, birthday: nil)],
                                          circle: .friends)
        #expect(report.added == 1)
        let lea = try #require(store.friends().first)
        store.logContact(friendID: lea.id, day: ago(3), kind: .met)
        let renamed = PickedContact(identifier: "lea", givenName: "Lea", familyName: "Hoffmann-Berg", thumbnail: nil, birthday: nil)
        let other = PickedContact(identifier: "other", givenName: "Fremd", familyName: "Person", thumbnail: nil, birthday: nil)
        #expect(model.refreshFromContacts(lea.id, picked: [other, renamed]))
        #expect(store.friends().count == 1 && store.friend(lea.id)?.displayName == "Lea Hoffmann-Berg" && store.contacts(of: lea.id).count == 1)
        #expect(!model.refreshFromContacts(lea.id, picked: [other]))
        #expect(store.friends().count == 1)
        #expect(box.notices.count == 2 && box.notices.allSatisfy { !$0.showsAction })
    }
}
