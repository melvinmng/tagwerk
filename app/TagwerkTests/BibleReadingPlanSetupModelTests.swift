import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The state and result lines of the sheet "Leseplan" (#239).
@MainActor
struct BibleReadingPlanSetupModelTests {
    let container: ModelContainer
    let store: NoteStore
    let calendar = testCalendar()
    let locale = Locale(identifier: "de_DE")
    let today = PlanDay(year: 2026, month: 12, day: 9)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        store = NoteStore(context: container.mainContext, now: { testNow() })
    }

    private var romans: BibleBook { BibleBooks.book(number: 45)! }
    private var john: BibleBook { BibleBooks.book(number: 43)! }
    private func ref(_ chapter: Int, _ verse: Int) -> BibleReference { BibleReference(chapter: chapter, verse: verse) }

    private func newModel() -> BibleReadingPlanSetupModel {
        BibleReadingPlanSetupModel(store: store, today: today, calendar: calendar, locale: locale)
    }

    private func startSession(in book: BibleBook) {
        store.startSession(book: book, passage: BiblePassage(start: ref(1, 1)), dayKey: today.dayKey, dateText: "09.12.2026", locale: locale)
    }

    @Test func defaults_lastBookWholeBookOneChapterEveryDayFromToday() {
        startSession(in: romans)
        let model = newModel()
        #expect(model.book == romans && model.usesWholeBook && model.unit == .chapters)
        #expect(model.chapterAmount == 1 && model.verseAmount == 15 && model.amount == 1)
        #expect(model.weekdays == Set(1...7) && model.startDay == today)
        #expect(model.sectionCount == 16 && model.canSave && !model.isEditing)
    }

    @Test func defaults_withoutSession_startWithGenesis() {
        let model = newModel()
        #expect(model.book.number == 1 && model.sectionCount == 50)
    }

    @Test func summary_namesSectionCountAndEndDay() {
        startSession(in: romans)
        let model = newModel()
        #expect(model.summary == "16 Abschnitte · bis Do., 24.12.2026")
        #expect(model.endDay == PlanDay(year: 2026, month: 12, day: 24))
    }

    @Test func detail_namesFirstAndLastSection() {
        startSession(in: romans)
        #expect(newModel().detail == "Erster Abschnitt: 1,1–32 · letzter Abschnitt: 16,1–27")
    }

    @Test func changingBook_resetsScopeToWholeBook() {
        startSession(in: romans)
        let model = newModel()
        model.usesWholeBook = false
        model.setFromChapter(9)
        model.setToChapter(11)
        #expect(model.sectionCount == 3)
        model.select(john)
        #expect(model.book == john && model.usesWholeBook && model.fromChapter == 1 && model.toChapter == 21 && model.sectionCount == 21)
    }

    @Test func toChapter_neverBeforeFromChapter() {
        startSession(in: romans)
        let model = newModel()
        model.setFromChapter(9)
        model.setToChapter(4)
        #expect(model.toChapter == 9)
        model.setToChapter(11)
        model.setFromChapter(12)
        #expect(model.fromChapter == 12 && model.toChapter == 12)
        model.setToChapter(99)
        #expect(model.toChapter == 16)
    }

    @Test func unitVerses_usesVerseAmount() {
        startSession(in: romans)
        let model = newModel()
        model.unit = .verses
        #expect(model.amount == 15 && model.sectionCount == 29)
        #expect(model.amountText == "Etwa 15 Verse je Lesetag")
        model.stepAmount(by: 1)
        #expect(model.verseAmount == 20)
        model.stepAmount(by: -1)
        model.stepAmount(by: -1)
        #expect(model.verseAmount == 10)
    }

    @Test func chapterAmount_stepsInsideTheOfferedRange() {
        let model = newModel()
        model.stepAmount(by: -1)
        #expect(model.chapterAmount == 1)
        for _ in 0..<20 { model.stepAmount(by: 1) }
        #expect(model.chapterAmount == 10 && model.amountText == "10 Kapitel je Lesetag")
    }

    @Test func noWeekday_disablesSaveAndDropsEndDay() {
        startSession(in: romans)
        let model = newModel()
        for weekday in 1...7 { model.toggle(weekday: weekday) }
        #expect(model.weekdays.isEmpty && !model.canSave && model.endDay == nil)
        #expect(model.summary == "16 Abschnitte")
        #expect(model.save() == nil && store.readingPlans().isEmpty)
    }

    @Test func save_createsThePlan() throws {
        startSession(in: romans)
        let model = newModel()
        model.unit = .verses
        model.toggle(weekday: 1)
        model.toggle(weekday: 7)
        let id = try #require(model.save())
        let record = try #require(store.activeReadingPlan)
        #expect(record.id == id && record.unit == .verses && record.amount == 15 && record.weekdays == [2, 3, 4, 5, 6])
        #expect(record.plan?.sections.count == 29)
    }

    private func storeFailingFirstSave() -> NoteStore {
        var shouldFail = true
        return NoteStore(context: container.mainContext, saveContext: { context in
            if shouldFail {
                shouldFail = false
                throw CocoaError(.fileWriteOutOfSpace)
            }
            try context.save()
        })
    }

    @Test func failedCreationKeepsDraftAndRetryPersistsOnePlan() throws {
        let writer = storeFailingFirstSave()
        let model = BibleReadingPlanSetupModel(store: writer, today: today, calendar: calendar)
        model.select(romans)
        model.usesWholeBook = false
        model.setFromChapter(3)
        model.setToChapter(8)
        model.chapterAmount = 2
        model.apply(.weekend)
        let start = today.adding(days: 3, calendar: calendar)
        model.startDay = start
        let note = NoteRecord(text: "Pending note")
        container.mainContext.insert(note)
        var changes = 0
        writer.onBibleStudyChanged = { changes += 1 }

        #expect(model.save() == nil)
        #expect(writer.readingPlans().isEmpty)
        #expect(writer.revision == 0 && changes == 0)
        #expect(model.canSave && model.book == romans && !model.usesWholeBook)
        #expect(model.fromChapter == 3 && model.toChapter == 8 && model.chapterAmount == 2)
        #expect(model.startDay == start && model.weekdayPreset == .weekend)

        let id = try #require(model.save())
        #expect(!model.canSave && model.save() == nil)
        #expect(writer.revision == 1 && changes == 1)
        let reader = ModelContext(container)
        let plans = try reader.fetch(FetchDescriptor<BibleReadingPlanRecord>())
        #expect(plans.map(\.id) == [id])
        #expect(plans.first?.plan?.sections.count == 3)
        #expect(plans.first?.startDayKey == start.dayKey && plans.first?.weekdays == [1, 7])
        let notes = try reader.fetch(FetchDescriptor<NoteRecord>())
        #expect(notes.map(\.id) == [note.id])
    }

    @Test func failedPaceChangeRestoresRecordAndRetryReportsSuccessOnce() throws {
        let record = try #require(store.createReadingPlan(book: romans, fromChapter: 1, toChapter: 16, unit: .chapters,
                                                          amount: 1, weekdays: [2, 4], startDay: today))
        store.markReadingPlanRead(record, throughSection: 3)
        let original = BibleReadingPlanBackup(record)
        let writer = storeFailingFirstSave()
        let later = today.adding(days: 7, calendar: calendar)
        let model = BibleReadingPlanSetupModel(editing: record, store: writer, today: later, calendar: calendar)
        model.unit = .verses
        model.verseAmount = 20
        model.apply(.workweek)
        let count = model.sectionCount
        var changes = 0
        writer.onBibleStudyChanged = { [weak model] in
            changes += 1
            if changes == 1 { #expect(model?.save() == nil) }
        }

        #expect(model.save() == nil)
        #expect(writer.revision == 0 && changes == 0)
        #expect(BibleReadingPlanBackup(record) == original)
        #expect(model.canSave && model.unit == .verses && model.verseAmount == 20)
        #expect(model.weekdayPreset == .workweek && model.sectionCount == count)

        #expect(model.save() == record.id)
        #expect(!model.canSave && model.save() == nil)
        #expect(writer.revision == 1 && changes == 1)
        let reader = ModelContext(container)
        let plans = try reader.fetch(FetchDescriptor<BibleReadingPlanRecord>())
        #expect(plans.map(\.id) == [original.id])
        let saved = try #require(plans.first)
        #expect(saved.unit == .verses && saved.amount == 20 && saved.weekdays == Set(2...6))
        #expect(saved.anchorDayKey == later.dayKey && saved.anchorSection == 4)
        #expect(saved.readChapter == original.readChapter && saved.readVerse == original.readVerse)
    }

    @Test func edit_startsWithStoredPaceAndSavesIt() throws {
        let record = try #require(store.createReadingPlan(book: romans, fromChapter: 1, toChapter: 16, unit: .chapters, amount: 2,
                                                          weekdays: [2, 4], startDay: today))
        let model = BibleReadingPlanSetupModel(editing: record, store: store, today: today, calendar: calendar, locale: locale)
        #expect(model.isEditing && model.unit == .chapters && model.chapterAmount == 2 && model.weekdays == [2, 4])
        #expect(model.scopeText == "Römer 1–16")
        model.unit = .verses
        model.weekdays = Set(1...7)
        #expect(model.save() == record.id)
        #expect(record.unit == .verses && record.amount == 15 && record.weekdays == Set(1...7))
    }

    @Test func edit_summaryCountsOnlyTheRest() throws {
        let record = try #require(store.createReadingPlan(book: romans, fromChapter: 1, toChapter: 16, unit: .chapters, amount: 1,
                                                          weekdays: [], startDay: today))
        store.markReadingPlanRead(record, throughSection: 7)
        let model = BibleReadingPlanSetupModel(editing: record, store: store, today: today, calendar: calendar, locale: locale)
        #expect(model.sectionCount == 8)
        #expect(model.summary == "Noch 8 Abschnitte · bis Mi., 16.12.2026")
        #expect(model.detail == "Erster Abschnitt: 9,1–33 · letzter Abschnitt: 16,1–27")
    }
}
