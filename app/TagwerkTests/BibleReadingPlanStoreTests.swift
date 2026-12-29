import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// Bible reading plans on the notes store (#239): storing, advancing from sessions, manual changes. All texts are invented.
@MainActor
struct BibleReadingPlanStoreTests {
    final class Clock { var now = testNow() }
    let container: ModelContainer
    let clock = Clock()
    let store: NoteStore
    let german = Locale(identifier: "de_DE")
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "de_DE")
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()
    let today = PlanDay(year: 2026, month: 12, day: 9)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        let clock = self.clock
        store = NoteStore(context: container.mainContext, now: { clock.now })
    }

    private var romans: BibleBook { BibleBooks.book(number: 45)! }
    private var john: BibleBook { BibleBooks.book(number: 43)! }
    private func ref(_ chapter: Int, _ verse: Int) -> BibleReference { BibleReference(chapter: chapter, verse: verse) }

    @discardableResult
    private func createRomansPlan(unit: BibleReadingUnit = .chapters, amount: Int = 1, weekdays: Set<Int> = Set(1...7)) throws -> BibleReadingPlanRecord {
        try #require(store.createReadingPlan(book: romans, fromChapter: 1, toChapter: 16, unit: unit, amount: amount,
                                             weekdays: weekdays, startDay: today))
    }

    /// Starts and completes a session of `book` over `passage`; the end is the one chosen when completing.
    private func readSession(book: BibleBook? = nil, _ passage: BiblePassage?, freeText: String? = nil) -> BibleStudySessionRecord {
        let started = store.startSession(book: book ?? romans, passage: passage, freeText: freeText, dayKey: today.dayKey,
                                         dateText: "09.12.2026", locale: german)
        store.completeSession(started.session.id, end: passage?.end)
        return started.session
    }

    @Test func createPlan_storesSectionsAndIsActive() throws {
        let record = try createRomansPlan()
        #expect(record.isActive && record.book == "45" && record.unit == .chapters && record.amount == 1)
        #expect(record.startDayKey == "2026-12-09" && record.anchorDayKey == "2026-12-09" && record.anchorSection == 0)
        #expect(record.weekdayMask == 127)
        let plan = try #require(record.plan)
        #expect(plan.sections.count == 16 && plan.doneCount == 0)
        #expect(store.activeReadingPlan?.id == record.id)
        #expect(store.readingPlans().count == 1)
    }

    @Test func createPlan_whileOneRuns_isRefused() throws {
        try createRomansPlan()
        let second = store.createReadingPlan(book: john, fromChapter: 1, toChapter: 21, unit: .chapters, amount: 1,
                                             weekdays: Set(1...7), startDay: today)
        #expect(second == nil && store.readingPlans().count == 1)
    }

    @Test func createPlan_invalidRange_isRefused() {
        #expect(store.createReadingPlan(book: romans, fromChapter: 5, toChapter: 4, unit: .chapters, amount: 1,
                                        weekdays: [], startDay: today) == nil)
        #expect(store.createReadingPlan(book: romans, fromChapter: 1, toChapter: 17, unit: .chapters, amount: 1,
                                        weekdays: [], startDay: today) == nil)
        #expect(store.createReadingPlan(book: romans, fromChapter: 1, toChapter: 16, unit: .chapters, amount: 0,
                                        weekdays: [], startDay: today) == nil)
        #expect(store.readingPlans().isEmpty)
    }

    @Test func record_roundTripsThroughThePlanValue() throws {
        let record = try createRomansPlan(weekdays: [2, 3, 4, 5, 6])
        var plan = try #require(record.plan)
        plan.markRead(throughSection: 2)
        plan.redistribute(from: PlanDay(year: 2026, month: 12, day: 12))
        record.apply(plan)
        #expect(record.plan == plan)
        #expect(record.weekdays == [2, 3, 4, 5, 6])
        record.sectionsData = Data("not json".utf8)
        #expect(record.plan == nil)
        record.sectionsData = nil
        #expect(record.plan == nil)
    }

    @Test func completeSession_contiguous_advancesThePlan() throws {
        let record = try createRomansPlan()
        _ = readSession(BiblePassage(start: ref(1, 1), end: ref(1, 32)))
        #expect(record.plan?.doneCount == 1)
        #expect(record.plan?.next?.passage == BiblePassage(start: ref(2, 1), end: ref(2, 29)))
    }

    @Test func completeSession_openEndChosenWhileCompleting_advancesToThatEnd() throws {
        let record = try createRomansPlan()
        let started = store.startSession(book: romans, passage: BiblePassage(start: ref(1, 1)), dayKey: today.dayKey,
                                         dateText: "09.12.2026", locale: german)
        store.completeSession(started.session.id, end: ref(1, 20))
        #expect(record.plan?.readThrough == ref(1, 20))
        #expect(record.plan?.next?.isRest == true)
    }

    @Test func completeSession_twice_advancesOnce() throws {
        let record = try createRomansPlan()
        let session = readSession(BiblePassage(start: ref(1, 1), end: ref(1, 32)))
        store.completeSession(session.id, end: ref(2, 29))
        #expect(record.plan?.readThrough == ref(1, 32))
    }

    @Test func completeSession_otherBook_leavesThePlanAlone() throws {
        let record = try createRomansPlan()
        _ = readSession(book: john, BiblePassage(start: ref(1, 1), end: ref(1, 51)))
        #expect(record.plan?.doneCount == 0)
    }

    @Test func completeSession_freeText_leavesThePlanAlone() throws {
        let record = try createRomansPlan()
        _ = readSession(nil, freeText: "Einleitung")
        #expect(record.plan?.doneCount == 0)
    }

    @Test func completeSession_sessionAfterGap_leavesThePlanAlone() throws {
        let record = try createRomansPlan()
        _ = readSession(BiblePassage(start: ref(3, 1), end: ref(3, 31)))
        #expect(record.plan?.doneCount == 0)
    }

    @Test func completeSession_lastSection_closesThePlan() throws {
        let record = try createRomansPlan()
        store.markReadingPlanRead(record, throughSection: 14)
        _ = readSession(BiblePassage(start: ref(16, 1), end: ref(16, 27)))
        #expect(record.plan?.isFinished == true)
        #expect(record.closedAt == clock.now)
        #expect(store.activeReadingPlan == nil)
        #expect(store.latestClosedReadingPlan?.id == record.id)
    }

    @Test func markRead_andReopen_moveThePointer() throws {
        let record = try createRomansPlan()
        store.markReadingPlanRead(record, throughSection: 4)
        #expect(record.plan?.doneCount == 5)
        store.reopenReadingPlan(record, fromSection: 2)
        #expect(record.plan?.doneCount == 2)
        store.reopenReadingPlan(record, fromSection: 0)
        #expect(record.plan?.readThrough == nil && record.readChapter == 0)
    }

    @Test func markRead_lastSection_closesThePlan() throws {
        let record = try createRomansPlan()
        store.markReadingPlanRead(record, throughSection: 15)
        #expect(record.closedAt != nil && store.activeReadingPlan == nil)
    }

    @Test func reopen_closedPlan_reactivatesIt_unlessAnotherRuns() throws {
        let record = try createRomansPlan()
        store.markReadingPlanRead(record, throughSection: 15)
        store.reopenReadingPlan(record, fromSection: 15)
        #expect(record.isActive && record.plan?.doneCount == 15)

        store.markReadingPlanRead(record, throughSection: 15)
        let other = try #require(store.createReadingPlan(book: john, fromChapter: 1, toChapter: 21, unit: .chapters, amount: 1,
                                                         weekdays: [], startDay: today))
        store.reopenReadingPlan(record, fromSection: 15)
        #expect(record.closedAt != nil && store.activeReadingPlan?.id == other.id)
        #expect(record.plan?.doneCount == 15)
    }

    @Test func updatePlan_changedPace_resplitsAndReschedules() throws {
        let record = try createRomansPlan()
        store.markReadingPlanRead(record, throughSection: 7)
        let later = PlanDay(year: 2026, month: 12, day: 12)
        store.updateReadingPlan(record, unit: .verses, amount: 15, weekdays: Set(1...7), today: later)
        let plan = try #require(record.plan)
        #expect(record.unit == .verses && record.amount == 15)
        #expect(plan.doneCount == 8 && plan.sections[8].passage == BiblePassage(start: ref(9, 1), end: ref(9, 17)))
        #expect(plan.anchorDay == later && plan.anchorSection == 8)
        #expect(plan.status(today: later, calendar: calendar) == .dueToday)
    }

    @Test func updatePlan_onlyWeekdays_keepsSections() throws {
        let record = try createRomansPlan()
        let before = try #require(record.plan).sections
        store.updateReadingPlan(record, unit: .chapters, amount: 1, weekdays: [2, 3, 4, 5, 6], today: today)
        #expect(record.plan?.sections == before)
        #expect(record.weekdays == [2, 3, 4, 5, 6])
    }

    @Test func redistribute_clearsTheBacklog() throws {
        let record = try createRomansPlan()
        let later = PlanDay(year: 2026, month: 12, day: 12)
        #expect(record.plan?.status(today: later, calendar: calendar) == .behind(readingDays: 3))
        store.redistributeReadingPlan(record, today: later)
        #expect(record.plan?.status(today: later, calendar: calendar) == .dueToday)
    }

    @Test func undoRedistribution_restoresEveryDueDateAndKeepsPartialProgressAndNoteEdits() throws {
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let record = try createRomansPlan(weekdays: [2, 4, 6])
        store.markReadingPlanRead(record, throughSection: 0)
        store.redistributeReadingPlan(record, today: PlanDay(year: 2026, month: 12, day: 11))
        let session = readSession(BiblePassage(start: ref(2, 1), end: ref(3, 5)))
        let savedSession = BibleStudySessionBackup(session)
        let note = try #require(store.bibleNote(bookKey: romans.key))
        let saturday = PlanDay(year: 2026, month: 12, day: 19)
        let before = try #require(store.readingPlanOffer(today: saturday, calendar: calendar))
        let dates = before.plan.sections.indices.map { before.plan.dueDay(ofSection: $0, calendar: calendar) }
        #expect(dates[15] == PlanDay(year: 2027, month: 1, day: 13))
        #expect(before.status == .behind(readingDays: 3))
        let habitRevision = store.habitRevision
        let sections = record.sectionsData
        var changes = 0
        store.onBibleStudyChanged = { changes += 1 }

        store.redistributeReadingPlan(record, today: saturday, undo: undo)
        let moved = try #require(record.plan)
        #expect(moved.anchorSection == 2 && moved.status(today: saturday, calendar: calendar) == .restDay)
        #expect(moved.dueDay(ofSection: 15, calendar: calendar) == PlanDay(year: 2027, month: 1, day: 20))
        #expect(moved.next == before.next && moved.readThrough == ref(3, 5))
        #expect(undo.notice?.showsAction == true && changes == 1)
        store.updateText(note.id, text: note.text + "\nObservation")
        let editedNote = NoteBackup(note)
        undo.perform()

        let reloaded = NoteStore(context: ModelContext(container))
        let restored = try #require(reloaded.readingPlanOffer(today: saturday, calendar: calendar))
        let restoredDates = restored.plan.sections.indices.map { restored.plan.dueDay(ofSection: $0, calendar: calendar) }
        #expect(restoredDates == dates && restored == before)
        #expect(reloaded.activeReadingPlan?.sectionsData == sections)
        #expect(reloaded.sessions().map(BibleStudySessionBackup.init) == [savedSession])
        let savedNote = try #require(reloaded.bibleNote(bookKey: romans.key))
        #expect(NoteBackup(savedNote) == editedNote)
        #expect(undo.notice == nil && changes == 2 && store.habitRevision == habitRevision)
    }

    @Test func undoRedistribution_retiresAfterPaceProgressOrClosureChanges() throws {
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let record = try createRomansPlan()
        let later = today.adding(days: 3, calendar: calendar)
        store.redistributeReadingPlan(record, today: later, undo: undo)
        let first = try #require(undo.notice)
        store.updateReadingPlan(record, unit: .chapters, amount: 1, weekdays: [2, 4], today: later)
        #expect(undo.notice == nil)
        store.updateReadingPlan(record, unit: .chapters, amount: 1, weekdays: Set(1...7), today: later)
        first.action()
        #expect(record.anchorDayKey == later.dayKey)

        let nextWeek = later.adding(days: 7, calendar: calendar)
        store.redistributeReadingPlan(record, today: nextWeek, undo: undo)
        #expect(undo.notice != nil)
        _ = readSession(BiblePassage(start: ref(1, 1), end: ref(1, 10)))
        #expect(undo.notice == nil)
        undo.perform()
        #expect(record.anchorDayKey == nextWeek.dayKey && record.plan?.readThrough == ref(1, 10))

        store.redistributeReadingPlan(record, today: nextWeek.adding(days: 7, calendar: calendar), undo: undo)
        #expect(undo.notice != nil)
        store.closeReadingPlan(record)
        #expect(undo.notice == nil)
    }

    @Test func undoRedistribution_refusesChangesOutsideThePlanEditor() throws {
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let record = try createRomansPlan()
        store.redistributeReadingPlan(record, today: today.adding(days: 5, calendar: calendar), undo: undo)
        #expect(undo.notice != nil)
        record.weekdayMask = 62
        try container.mainContext.save()
        let changed = BibleReadingPlanBackup(record)
        let revision = store.revision
        undo.perform()
        #expect(BibleReadingPlanBackup(record) == changed && store.revision == revision)
    }

    @Test func undoRedistribution_rejectsAnIdenticalReplacementWithTheSamePlanID() throws {
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let record = try createRomansPlan()
        store.redistributeReadingPlan(record, today: today.adding(days: 3, calendar: calendar), undo: undo)
        let moved = BibleReadingPlanBackup(record)
        let replacement = moved.makeRecord()
        container.mainContext.delete(record)
        container.mainContext.insert(replacement)
        try container.mainContext.save()
        #expect(undo.notice != nil)
        undo.perform()
        #expect(store.activeReadingPlan === replacement)
        #expect(BibleReadingPlanBackup(replacement) == moved)
    }

    @Test func undoRedistribution_onlyRevertsTheLatestMove() throws {
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let record = try createRomansPlan()
        store.redistributeReadingPlan(record, today: today.adding(days: 3, calendar: calendar), undo: undo)
        let first = try #require(undo.notice)
        let intermediate = BibleReadingPlanBackup(record)
        let later = today.adding(days: 7, calendar: calendar)
        store.redistributeReadingPlan(record, today: later, undo: undo)
        first.action()
        #expect(record.anchorDayKey == later.dayKey)
        undo.perform()
        #expect(BibleReadingPlanBackup(record) == intermediate && undo.notice == nil)
    }

    @Test func redistribute_ignoresUnchangedOrClosedPlansAndPreservesOtherNotices() throws {
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let record = try createRomansPlan()
        undo.showDeletion("Other") {}
        let original = try #require(undo.notice)
        let revision = store.revision
        store.redistributeReadingPlan(record, today: today, undo: undo)
        #expect(undo.notice?.id == original.id && store.revision == revision)
        store.closeReadingPlan(record)
        store.redistributeReadingPlan(record, today: today.adding(days: 1, calendar: calendar), undo: undo)
        #expect(undo.notice?.id == original.id && record.anchorDayKey == today.dayKey)
    }

    @Test func closePlan_keepsSessionsAndNotes() throws {
        let record = try createRomansPlan()
        _ = readSession(BiblePassage(start: ref(1, 1), end: ref(1, 32)))
        store.closeReadingPlan(record)
        #expect(record.closedAt == clock.now && store.activeReadingPlan == nil)
        #expect(store.sessions().count == 1 && store.bibleNote(bookKey: "45") != nil)
    }

    @Test func resume_keepsExactProgressAndReschedulesOnlyTheUnreadSections() throws {
        let record = try createRomansPlan()
        let session = readSession(BiblePassage(start: ref(1, 1), end: ref(2, 14)))
        let note = try #require(store.bibleNote(bookKey: romans.key))
        let noteText = note.text
        let noteUpdatedAt = note.updatedAt
        let completedAt = session.completedAt
        let sectionsData = record.sectionsData
        store.closeReadingPlan(record)
        let resumedDay = today.adding(days: 10, calendar: calendar)
        #expect(store.resumableReadingPlan?.id == record.id)
        #expect(store.readingPlanOffer(today: resumedDay, calendar: calendar) == nil)
        var changes = 0
        store.onBibleStudyChanged = { changes += 1 }

        store.resumeReadingPlan(id: record.id, today: resumedDay)

        let reloaded = NoteStore(context: ModelContext(container))
        let offer = try #require(reloaded.readingPlanOffer(today: resumedDay, calendar: calendar))
        #expect(reloaded.readingPlans().map(\.id) == [record.id])
        #expect(record.closedAt == nil && record.startDayKey == today.dayKey)
        #expect(record.sectionsData == sectionsData && record.unit == .chapters && record.amount == 1)
        #expect(offer.status == .dueToday && offer.plan.anchorDay == resumedDay && offer.plan.anchorSection == 1)
        #expect(offer.plan.dueDay(ofSection: 0, calendar: calendar) == nil)
        #expect(offer.plan.dueDay(ofSection: 1, calendar: calendar) == resumedDay)
        #expect(offer.plan.readThrough == ref(2, 14) && offer.plan.doneCount == 1)
        #expect(offer.next.passage == BiblePassage(start: ref(2, 15), end: ref(2, 29)))
        #expect(store.reminderPlanPassage()?.passage == offer.next.passage && changes == 1)
        let savedNote = try #require(reloaded.bibleNote(bookKey: romans.key))
        #expect(savedNote.id == note.id && savedNote.text == noteText && savedNote.updatedAt == noteUpdatedAt)
        let savedSession = try #require(reloaded.sessions().first)
        #expect(reloaded.sessions().count == 1 && savedSession.id == session.id)
        #expect(savedSession.completedAt == completedAt && savedSession.resolvedEnd == ref(2, 14))
    }

    @Test func resume_withoutProgress_startsAtTheFirstVerseOnTheNextReadingDay() throws {
        let record = try createRomansPlan(weekdays: [2, 6])
        store.closeReadingPlan(record)
        let saturday = PlanDay(year: 2026, month: 12, day: 12)

        store.resumeReadingPlan(id: record.id, today: saturday)

        let offer = try #require(store.readingPlanOffer(today: saturday, calendar: calendar))
        #expect(offer.plan.readThrough == nil && offer.plan.doneCount == 0)
        #expect(offer.plan.anchorDay == saturday && offer.plan.anchorSection == 0)
        #expect(offer.plan.weekdays == [2, 6] && offer.status == .restDay)
        #expect(offer.plan.dueDay(ofSection: 0, calendar: calendar) == PlanDay(year: 2026, month: 12, day: 14))
        #expect(offer.next.passage == BiblePassage(start: ref(1, 1), end: ref(1, 32)))
    }

    @Test func resume_choosesMostRecentlyEndedUnfinishedPlan_andRefusesWhileOneRuns() throws {
        let older = try createRomansPlan()
        store.closeReadingPlan(older)
        clock.now += 60
        let newer = try createRomansPlan(amount: 2)
        store.closeReadingPlan(newer)
        clock.now += 60
        let finished = try #require(store.createReadingPlan(book: john, fromChapter: 1, toChapter: 1, unit: .chapters, amount: 1,
                                                            weekdays: [], startDay: today))
        #expect(store.resumableReadingPlan == nil)
        store.resumeReadingPlan(id: newer.id, today: today)
        #expect(store.activeReadingPlan?.id == finished.id && newer.closedAt != nil)

        store.markReadingPlanRead(finished, throughSection: 0)
        #expect(store.latestClosedReadingPlan?.id == finished.id)
        #expect(store.resumableReadingPlan?.id == newer.id)
        store.resumeReadingPlan(id: finished.id, today: today)
        store.resumeReadingPlan(id: older.id, today: today)
        #expect(store.activeReadingPlan == nil)

        store.resumeReadingPlan(id: newer.id, today: today)
        let tomorrow = today.adding(days: 1, calendar: calendar)
        store.resumeReadingPlan(id: newer.id, today: tomorrow)
        #expect(store.readingPlans().filter(\.isActive).map(\.id) == [newer.id])
        #expect(newer.anchorDayKey == today.dayKey)
        #expect(older.closedAt != nil && finished.closedAt != nil && finished.plan?.isFinished == true)
    }

    @Test func deletePlan_removesOnlyThePlan() throws {
        let record = try createRomansPlan()
        _ = readSession(BiblePassage(start: ref(1, 1), end: ref(1, 32)))
        store.deleteReadingPlan(record)
        #expect(store.readingPlans().isEmpty)
        #expect(store.sessions().count == 1 && store.bibleNote(bookKey: "45") != nil)
    }

    @Test func undoPlanDeletionRestoresReadingPositionAndNotifiesReminders() throws {
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let record = try createRomansPlan(weekdays: [2, 4, 6])
        store.markReadingPlanRead(record, throughSection: 3)
        let before = try #require(store.readingPlanOffer(today: today, calendar: calendar))
        var changes = 0
        store.onBibleStudyChanged = { changes += 1 }
        store.deleteReadingPlan(record, undo: undo)
        #expect(store.readingPlans().isEmpty)
        #expect(undo.notice != nil)
        undo.perform()
        #expect(store.readingPlanOffer(today: today, calendar: calendar) == before)
        #expect(store.readingPlans().count == 1)
        #expect(changes == 2)
    }

    @Test func creatingAnotherPlanRetiresOnlyTheDeletedPlansUndo() throws {
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        store.deleteReadingPlan(try createRomansPlan(), undo: undo)
        let replacement = try createRomansPlan(amount: 2)
        #expect(undo.notice == nil)
        undo.perform()
        #expect(store.readingPlans().map { $0.id } == [replacement.id])
        store.deleteReadingPlan(replacement, undo: undo)
        undo.showDeletion("Other") {}
        try createRomansPlan(amount: 3)
        #expect(undo.notice?.title == "Other")
    }

    @Test func offer_namesNextSectionStatusAndEnd() throws {
        let record = try createRomansPlan()
        store.markReadingPlanRead(record, throughSection: 7)
        // The plan starts on 9 December with one section per day, so 9 sections are due through 17 December: on the 18th, 8 read
        // sections are one reading day behind, and the 8 sections left fill the days from the 18th to the 25th.
        let later = PlanDay(year: 2026, month: 12, day: 18)
        let offer = try #require(store.readingPlanOffer(today: later, calendar: calendar))
        #expect(offer.planID == record.id && offer.book.number == 45)
        #expect(offer.next.passage == BiblePassage(start: ref(9, 1), end: ref(9, 33)))
        #expect(offer.number == 9 && offer.sectionCount == 16)
        #expect(offer.status == .behind(readingDays: 1))
        #expect(offer.projectedEnd == PlanDay(year: 2026, month: 12, day: 25))
    }

    @Test func offer_withoutActivePlan_isNil() throws {
        #expect(store.readingPlanOffer(today: today, calendar: calendar) == nil)
        let record = try createRomansPlan()
        store.closeReadingPlan(record)
        #expect(store.readingPlanOffer(today: today, calendar: calendar) == nil)
    }

    @Test func reminderPlanPassage_namesBookAndNextSection() throws {
        #expect(store.reminderPlanPassage() == nil)
        let record = try createRomansPlan()
        store.markReadingPlanRead(record, throughSection: 7)
        let reminder = try #require(store.reminderPlanPassage())
        #expect(reminder.book.number == 45)
        #expect(reminder.passage == BiblePassage(start: ref(9, 1), end: ref(9, 33)))
    }

    @Test func everyChange_notifiesBibleStudyObserver() throws {
        var changes = 0
        store.onBibleStudyChanged = { changes += 1 }
        let record = try createRomansPlan()
        #expect(changes == 1)
        store.markReadingPlanRead(record, throughSection: 2)
        #expect(changes == 2)
        store.reopenReadingPlan(record, fromSection: 1)
        #expect(changes == 3)
        store.redistributeReadingPlan(record, today: today)
        #expect(changes == 4)
        store.updateReadingPlan(record, unit: .verses, amount: 15, weekdays: Set(1...7), today: today)
        #expect(changes == 5)
        store.closeReadingPlan(record)
        #expect(changes == 6)
        store.deleteReadingPlan(record)
        #expect(changes == 7)
    }

    @Test func planChanges_doNotTouchTheHabitRevision() throws {
        let before = store.habitRevision
        let record = try createRomansPlan()
        store.markReadingPlanRead(record, throughSection: 1)
        #expect(store.habitRevision == before)
    }
}
