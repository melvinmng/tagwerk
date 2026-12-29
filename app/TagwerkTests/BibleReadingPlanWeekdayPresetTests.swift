import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct BibleReadingPlanWeekdayPresetTests {
    private let container: ModelContainer
    private let store: NoteStore
    private let calendar = testCalendar()
    private let friday = PlanDay(year: 2026, month: 12, day: 11)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        store = NoteStore(context: container.mainContext, now: { testNow() })
    }

    @Test func presetsReplaceDaysAndImmediatelyUpdatePreview() {
        let model = BibleReadingPlanSetupModel(store: store, today: friday, calendar: calendar, locale: Locale(identifier: "de_DE"))
        model.usesWholeBook = false
        model.setToChapter(3)
        let dailySummary = model.summary
        #expect(model.weekdayPreset == .daily)

        model.apply(.workweek)
        #expect(model.weekdays == [2, 3, 4, 5, 6])
        #expect(model.endDay == PlanDay(year: 2026, month: 12, day: 15))
        #expect(model.summary == "3 Abschnitte · bis Di., 15.12.2026")

        model.apply(.weekend)
        #expect(model.weekdays == [7, 1])
        #expect(model.endDay == PlanDay(year: 2026, month: 12, day: 19))
        #expect(model.summary == "3 Abschnitte · bis Sa., 19.12.2026")

        model.apply(.daily)
        #expect(model.weekdays == Set(1...7))
        #expect(model.endDay == PlanDay(year: 2026, month: 12, day: 13))
        #expect(model.summary == dailySummary)
    }

    @Test func manualChangesClearAndRestoreSelectionAndAllowSavingCustomDays() throws {
        let model = BibleReadingPlanSetupModel(store: store, today: friday, calendar: calendar)
        model.apply(.weekend)
        model.toggle(weekday: 1)
        #expect(model.weekdayPreset == nil)
        model.toggle(weekday: 7)
        #expect(!model.canSave && model.endDay == nil)
        model.apply(.weekend)
        #expect(model.canSave && model.weekdayPreset == .weekend)
        model.toggle(weekday: 6)
        #expect(model.weekdayPreset == nil)
        model.toggle(weekday: 6)
        #expect(model.weekdayPreset == .weekend)
        model.toggle(weekday: 6)
        let id = try #require(model.save())
        #expect(store.activeReadingPlan?.id == id)
        #expect(store.activeReadingPlan?.weekdays == [1, 6, 7])
    }

    @Test func editingPreservesProgressAndOnlySavesOnConfirmation() throws {
        let book = try #require(BibleBooks.book(number: 45))
        let record = try #require(store.createReadingPlan(book: book, fromChapter: 1, toChapter: 5, unit: .chapters,
                                                        amount: 1, weekdays: [2, 3, 4, 5, 6], startDay: friday))
        store.markReadingPlanRead(record, throughSection: 1)
        let original = try #require(record.plan)
        let model = BibleReadingPlanSetupModel(editing: record, store: store, today: friday, calendar: calendar)
        #expect(model.weekdayPreset == .workweek)
        model.apply(.weekend)
        #expect(model.sectionCount == 3)
        #expect(model.endDay == PlanDay(year: 2026, month: 12, day: 19))
        #expect(record.plan == original)

        #expect(model.save() == record.id)
        let saved = try #require(record.plan)
        #expect(saved.weekdays == [7, 1])
        #expect(saved.readThrough == original.readThrough)
        #expect(saved.next == original.next)
        #expect(saved.sections == original.sections)
        #expect(saved.projectedEnd(today: friday, calendar: calendar) == model.endDay)
    }
}
