import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct EveningChecklistUndoTests {
    private let container: ModelContainer
    private let store: RoutineStore
    private let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
    private let items = (0..<4).map { ChecklistItem(title: "Item \($0)", order: $0, offsetMinutes: $0 * 15) }
    private let replacement = ChecklistItem(title: "Replacement", order: 5, offsetMinutes: 90)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        store = RoutineStore(context: container.mainContext)
        for item in items { try #require(store.saveItem(item)) }
    }

    @Test func occupiedSlotRestoresCheckedItemWithoutDisplacingReplacement() throws {
        let day = PlanDay(year: 2026, month: 12, day: 31)
        var restored = items[1]
        store.update(day) { $0.checkedItemIDs = [restored.id] }
        store.deleteItems([restored], undo: undo)
        #expect(RoutineSchedule.checkedCount(store.day(day), items: store.checklist()) == 0)
        try #require(store.saveItem(replacement))

        undo.perform()

        restored.offsetMinutes = nil
        let reloaded = RoutineStore(context: ModelContext(container))
        #expect(reloaded.checklist() == [items[0], restored, items[2], items[3], replacement])
        #expect(RoutineSchedule.checkedCount(reloaded.day(day), items: reloaded.checklist()) == 1)
        let notice = try #require(undo.notice)
        #expect(notice.caption.key == "Ohne Erinnerung wiederhergestellt – alle vier Plätze sind belegt")
        #expect(notice.title == restored.title)
        #expect(!notice.showsAction)
    }

    @Test func availableSlotsKeepOriginalOffsetsIncludingBedtime() {
        store.deleteItems([items[0], items[3]], undo: undo)
        undo.perform()
        #expect(store.checklist() == items)
        #expect(undo.notice == nil)
    }

    @Test func partialCapacityGoesToFirstReminderAndOnlyLostRemindersAreReported() throws {
        let silent = ChecklistItem(title: "Silent", order: 4, offsetMinutes: nil)
        try #require(store.saveItem(silent))
        store.deleteItems([items[0], items[2], silent], undo: undo)
        try #require(store.saveItem(replacement))

        undo.perform()

        var expected = items
        expected[2].offsetMinutes = nil
        #expect(store.checklist() == expected + [silent, replacement])
        #expect(undo.notice?.title == items[2].title)
    }

    @Test func fullCapacityReportsBothRestoredItemsInOneNotice() throws {
        let other = ChecklistItem(title: "Other", order: 6, offsetMinutes: 60)
        store.deleteItems([items[1], items[3]], undo: undo)
        try #require(store.saveItem(replacement))
        try #require(store.saveItem(other))

        undo.perform()

        var expected = items
        expected[1].offsetMinutes = nil
        expected[3].offsetMinutes = nil
        #expect(store.checklist() == expected + [replacement, other])
        let notice = try #require(undo.notice)
        #expect(notice.title == "Item 1, Item 3")
        #expect(notice.titleLineLimit == nil)
    }

    @Test func silentItemAtCapacityNeedsNoWarning() throws {
        let silent = ChecklistItem(title: "Silent", order: 4, offsetMinutes: nil)
        try #require(store.saveItem(silent))
        store.deleteItems([silent], undo: undo)
        undo.perform()
        #expect(store.checklist() == items + [silent])
        #expect(undo.notice == nil)
    }
}
