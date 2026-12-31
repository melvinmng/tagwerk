import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The question of the evening wrap-up: which chips there are and in which order, what a tap and the context menu write, and when
/// the section is hidden. All names are invented.
@MainActor
struct FriendEveningTests {
    final class Box {
        var now = testNow()
        var rhythm = FriendRhythm()
        var isEnabled = true
        var failSave = false
    }

    let container: ModelContainer
    let box = Box()
    let store: FriendsStore
    let model: FriendEveningModel
    let calendar = testCalendar()
    /// Wednesday, 18 November 2026.
    let today = PlanDay(year: 2026, month: 11, day: 18)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        let box = self.box
        store = FriendsStore(context: container.mainContext, now: { box.now }, calendar: testCalendar()) { context in
            if box.failSave { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        }
        model = FriendEveningModel(store: store, rhythm: { box.rhythm }, isEnabled: { box.isEnabled })
    }

    private func ago(_ days: Int) -> PlanDay { today.adding(days: -days, calendar: calendar) }

    @discardableResult
    private func add(_ given: String, _ family: String = "", circle: FriendCircle = .close, metDaysAgo days: Int? = nil) throws -> FriendRecord {
        let friend = try #require(store.addFriend(givenName: given, familyName: family, circle: circle))
        if let days { store.logContact(friendID: friend.id, day: ago(days), kind: .met) }
        return friend
    }

    private func titles(_ chips: [FriendEveningChip]) -> [String] { chips.map(\.title) }

    private func entries(of friend: FriendRecord, on day: PlanDay) -> [FriendContactRecord] {
        store.contacts(of: friend.id).filter { $0.dayKey == NoteDayKey.string(day) }
    }

    // MARK: Chips

    @Test func chips_areOrderedByUrgency_withoutPaused_atMostEight() throws {
        // Close circle (14 days): red are overdue, yellow within the warning time (four days), green are recent, open has no entry.
        try add("Open")
        try add("Green", metDaysAgo: 2)
        try add("Yellow", metDaysAgo: 11)
        try add("RedLate", metDaysAgo: 30)
        try add("RedEarly", metDaysAgo: 15)
        let paused = try add("Paused", metDaysAgo: 40)
        store.setPaused(paused.id, true)
        let order = model.chipOrder()
        let chips = model.chips(order: order, day: today)
        #expect(titles(chips) == ["RedLate", "RedEarly", "Yellow", "Green", "Open"])

        for index in 0..<6 { try add("Extra\(index)", metDaysAgo: 1) }
        #expect(model.chipOrder().count == FriendEveningModel.chipLimit)
        #expect(!model.chips(order: model.chipOrder(), day: today).contains { $0.title == "Paused" })
    }

    @Test func chips_keepTheirOrderWhileTheTapMovesTheLamp() throws {
        let jonas = try add("Jonas", metDaysAgo: 30)
        try add("David", metDaysAgo: 20)
        try add("Tim", metDaysAgo: 2)
        let order = model.chipOrder()
        #expect(titles(model.chips(order: order, day: today)) == ["Jonas", "David", "Tim"])
        model.toggle(jonas.id, on: today)
        // Jonas is green now; his chip stays where it was and is marked.
        let after = model.chips(order: order, day: today)
        #expect(titles(after) == ["Jonas", "David", "Tim"])
        #expect(after.map(\.isMarked) == [true, false, false])
        #expect(titles(model.chips(order: model.chipOrder(), day: today)) != ["Jonas", "David", "Tim"], "a new reading orders by the new levels")
    }

    @Test func chips_nameTwoPeopleWithTheSameGivenNameInFull() throws {
        try add("Lea", "Hoffmann", metDaysAgo: 30)
        try add("Lea", "Brandt", metDaysAgo: 25)
        try add("Jonas", "Weber", metDaysAgo: 20)
        let chips = model.chips(order: model.chipOrder(), day: today)
        #expect(Set(titles(chips)) == ["Lea Hoffmann", "Lea Brandt", "Jonas"])
    }

    @Test func chips_leaveOutAPersonWhoIsGoneSinceTheOrderWasRead() throws {
        let jonas = try add("Jonas", metDaysAgo: 30)
        try add("David", metDaysAgo: 20)
        let order = model.chipOrder()
        store.deleteFriend(jonas.id)
        #expect(titles(model.chips(order: order, day: today)) == ["David"])
    }

    @Test func chip_isMarkedWhenAnyEntryExistsForTheDay() throws {
        let jonas = try add("Jonas", metDaysAgo: 30)
        let david = try add("David", metDaysAgo: 30)
        try add("Tim", metDaysAgo: 30)
        store.logContact(friendID: jonas.id, day: today, kind: .called)
        store.logContact(friendID: david.id, day: ago(1), kind: .met)
        let marked = Dictionary(uniqueKeysWithValues: model.chips(order: model.chipOrder(), day: today).map { ($0.title, $0.isMarked) })
        #expect(marked == ["Jonas": true, "David": false, "Tim": false])
    }

    // MARK: Writing

    @Test func tap_logsMeetingForTheRoutineDay() throws {
        let jonas = try add("Jonas", metDaysAgo: 30)
        // The wrap-up after midnight belongs to yesterday.
        let routineDay = ago(1)
        #expect(model.toggle(jonas.id, on: routineDay) == .logged)
        let written = try #require(entries(of: jonas, on: routineDay).first)
        #expect(written.kind == .met && written.source == .evening)
        #expect(entries(of: jonas, on: today).isEmpty)
    }

    @Test func secondTap_removesTheEntryOfThatDay() throws {
        let jonas = try add("Jonas", metDaysAgo: 30)
        #expect(model.toggle(jonas.id, on: today) == .logged)
        #expect(model.toggle(jonas.id, on: today) == .removed)
        #expect(entries(of: jonas, on: today).isEmpty)
        // The older entry stays.
        #expect(store.contacts(of: jonas.id).count == 1)
    }

    @Test func secondTap_removesACallWrittenByTheMenuToo() throws {
        let jonas = try add("Jonas", metDaysAgo: 30)
        #expect(model.log(.called, for: jonas.id, on: today))
        #expect(model.toggle(jonas.id, on: today) == .removed)
        #expect(entries(of: jonas, on: today).isEmpty)
    }

    @Test func secondTap_keepsAnEntryWithANote() throws {
        let jonas = try add("Jonas", metDaysAgo: 30)
        store.logContact(friendID: jonas.id, day: today, kind: .met, note: "Bouldern")
        #expect(model.toggle(jonas.id, on: today) == .unchanged)
        #expect(entries(of: jonas, on: today).count == 1)
    }

    @Test func tap_forADayAheadOrAnUnknownPerson_changesNothing() throws {
        let jonas = try add("Jonas", metDaysAgo: 30)
        #expect(model.toggle(jonas.id, on: today.adding(days: 1, calendar: calendar)) == .unchanged)
        #expect(model.toggle(UUID(), on: today) == .unchanged)
        #expect(store.contacts(of: jonas.id).count == 1)
    }

    @Test func menu_logsCallOrMessage() throws {
        let jonas = try add("Jonas", metDaysAgo: 30)
        #expect(model.log(.called, for: jonas.id, on: today))
        #expect(model.log(.wrote, for: jonas.id, on: today))
        let written = entries(of: jonas, on: today)
        #expect(Set(written.map(\.kind)) == [.called, .wrote])
        #expect(written.allSatisfy { $0.source == .evening })
        // The same kind twice on one day is not written again.
        #expect(!model.log(.called, for: jonas.id, on: today))
        #expect(entries(of: jonas, on: today).count == 2)
    }

    @Test func tap_endsALaterSnooze() throws {
        let jonas = try add("Jonas", metDaysAgo: 30)
        store.snooze(jonas.id, until: today.adding(days: 5, calendar: calendar))
        model.toggle(jonas.id, on: today)
        #expect(store.friend(jonas.id)?.snoozedUntilKey == nil)
    }

    // MARK: Grouped undo

    private let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })

    @Test func oneUndoRestoresAllKindsWithOriginalMetadata() throws {
        let friend = try add("Jonas", metDaysAgo: 3)
        let day = ago(1)
        store.logContact(friendID: friend.id, day: day, kind: .met, source: .calendar, eventKey: "event")
        store.logContact(friendID: friend.id, day: day, kind: .called, source: .task)
        model.log(.wrote, for: friend.id, on: day)
        let before = store.contacts(of: friend.id).map(FriendContactBackup.init)
        #expect(before.count == 4)
        #expect(model.toggle(friend.id, on: day, undo: undo) == .removed)
        #expect(entries(of: friend, on: day).isEmpty)
        #expect(store.contacts(of: friend.id).count == 1)
        #expect(undo.notice?.showsAction == true)
        undo.perform()
        #expect(undo.notice == nil)
        let after = store.contacts(of: friend.id).map(FriendContactBackup.init)
        #expect(after.count == before.count)
        #expect(before.allSatisfy { after.contains($0) })
    }

    @Test func undoLeavesNotesAndNewerContactsAlone() throws {
        let friend = try add("Jonas")
        let note = try #require(store.logContact(friendID: friend.id, day: today, kind: .wrote, note: "Original"))
        #expect(model.toggle(friend.id, on: today, undo: undo) == .unchanged)
        #expect(undo.notice == nil)
        model.log(.met, for: friend.id, on: today)
        model.log(.called, for: friend.id, on: today)
        #expect(model.toggle(friend.id, on: today, undo: undo) == .removed)
        #expect(entries(of: friend, on: today).map(\.id) == [note.id])
        #expect(store.updateContact(note.editVersion, day: today, kind: .wrote, note: "Edited") == nil)
        let newer = try #require(store.logContact(friendID: friend.id, day: today, kind: .called, note: "New"))
        undo.perform()
        let current = entries(of: friend, on: today)
        #expect(current.count == 3)
        #expect(current.contains { $0.id == note.id && $0.note == "Edited" })
        #expect(current.contains { $0.id == newer.id && $0.note == "New" })
        #expect(current.contains { $0.kind == .met })
        #expect(undo.notice?.showsAction == false)
    }

    @Test func undoSkipsMovedEventAndReusedID() throws {
        let friend = try add("Jonas")
        let other = try add("David")
        store.logContact(friendID: friend.id, day: today, kind: .met, source: .calendar, eventKey: "event")
        let id = try #require(store.logContact(friendID: friend.id, day: today, kind: .wrote)).id
        model.toggle(friend.id, on: today, undo: undo)
        store.logContact(friendID: friend.id, day: ago(1), kind: .called, source: .calendar, eventKey: "event")
        let replacement = try #require(store.logContact(friendID: other.id, day: today, kind: .met))
        replacement.id = id
        try store.context.save()
        undo.perform()
        #expect(entries(of: friend, on: today).isEmpty)
        #expect(store.contacts(of: friend.id).count == 1)
        #expect(store.contacts(of: other.id).map(\.id) == [id])
        #expect(undo.notice?.showsAction == false)
    }

    @Test func undoDoesNotAttachHistoryToReplacementPerson() throws {
        let id = try add("Jonas").id
        model.toggle(id, on: today)
        model.toggle(id, on: today, undo: undo)
        store.deleteFriend(id)
        let replacement = try add("David")
        replacement.id = id
        try store.context.save()
        undo.perform()
        #expect(store.contacts(of: id).isEmpty)
        #expect(undo.notice?.showsAction == false)
    }

    @Test func failedRemovalAndRestoreAreAtomicAndRestoreCanBeRetried() throws {
        let id = try add("Jonas").id
        model.log(.called, for: id, on: today)
        model.log(.wrote, for: id, on: today)
        let revision = store.revision
        box.failSave = true
        #expect(model.toggle(id, on: today, undo: undo) == .failed)
        #expect(undo.notice?.showsAction == false)
        #expect(store.revision == revision)
        #expect(store.contacts(of: id).count == 2)
        box.failSave = false
        #expect(model.toggle(id, on: today, undo: undo) == .removed)
        box.failSave = true
        undo.perform()
        #expect(store.contacts(of: id).isEmpty)
        #expect(store.revision == revision + 1)
        #expect(undo.notice?.actionTitle.key == "Erneut versuchen")
        box.failSave = false
        undo.perform()
        #expect(store.contacts(of: id).count == 2)
        #expect(store.revision == revision + 2)
    }

    @Test func pendingEditsSurviveRemovalAndUndoAttempts() throws {
        let id = try add("Jonas").id
        let other = try add("David")
        model.toggle(id, on: today)
        other.givenName = "Pending"
        #expect(model.toggle(id, on: today, undo: undo) == .failed)
        #expect(other.givenName == "Pending")
        #expect(store.context.hasChanges)
        try store.context.save()
        #expect(model.toggle(id, on: today, undo: undo) == .removed)
        other.givenName = "Later"
        undo.perform()
        #expect(other.givenName == "Later")
        #expect(store.context.hasChanges)
        try store.context.save()
        undo.perform()
        #expect(store.contacts(of: id).count == 1)
    }

    // MARK: Visibility

    @Test func section_hiddenWithoutFriendsOrWithSwitchOff() throws {
        #expect(!model.isVisible(for: today), "no friends")
        try add("Jonas", metDaysAgo: 30)
        #expect(model.isVisible(for: today))
        box.isEnabled = false
        #expect(!model.isVisible(for: today), "switch off")
    }

    @Test func section_hiddenForADayAhead_shownForAnEarlierDay() throws {
        try add("Jonas", metDaysAgo: 30)
        #expect(!model.isVisible(for: today.adding(days: 1, calendar: calendar)))
        #expect(model.isVisible(for: ago(3)))
    }
}
