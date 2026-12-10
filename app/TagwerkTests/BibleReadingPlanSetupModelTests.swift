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
