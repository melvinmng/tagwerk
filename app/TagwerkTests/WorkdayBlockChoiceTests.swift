import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct WorkdayBlockChoiceTests {
    private let today = PlanDay(year: 2026, month: 11, day: 18)
    private let tomorrow = PlanDay(year: 2026, month: 11, day: 19)
    private let now = testNow()

    private func block(_ id: String, start: Date) -> PlannedEdit.Block {
        let event = CalendarEvent(id: id, externalID: nil, calendarID: "plan", title: "Task",
                                  start: start, end: start.addingTimeInterval(1800), isAllDay: false,
                                  url: nil, isBusy: true, version: "1")
        return PlannedEdit.Block(event: event, start: start, minutes: 30)
    }

    @Test func choiceRequiresANewDayAndAnExistingFutureBlock() {
        var edit = PlannedEdit(day: today, blocks: [block("existing", start: now)],
                               originalDay: today, originalRecurringMinutes: nil)
        #expect(!edit.offersWorkdayBlockChoice(at: now))
        edit.changeWorkday(to: nil)
        #expect(!edit.offersWorkdayBlockChoice(at: now))
        edit.changeWorkday(to: tomorrow)
        #expect(edit.offersWorkdayBlockChoice(at: now))
        edit.newBlocks.append(.init(start: now.addingTimeInterval(3600), minutes: 30))
        edit.blocks[0].isDeleted = true
        #expect(!edit.offersWorkdayBlockChoice(at: now))
        edit.blocks[0].isDeleted = false
        edit.blocks[0].start = now.addingTimeInterval(-60)
        #expect(!edit.offersWorkdayBlockChoice(at: now))
    }

    @Test func cancellingDeletionRestoresTheDraftIncludingIndependentBlockEdits() {
        var edit = PlannedEdit(day: today, blocks: [block("started", start: now.addingTimeInterval(-60)),
                                                    block("future", start: now.addingTimeInterval(3600))],
                               originalDay: today, originalRecurringMinutes: nil)
        edit.blocks[1].minutes = 45
        edit.newBlocks.append(.init(start: now.addingTimeInterval(7200), minutes: 60))
        let original = edit
        edit.changeWorkday(to: tomorrow)
        #expect(edit.workdayBlockChoice == .move)
        edit.workdayBlockChoice = .delete
        #expect(!edit.moveBlocks)
        #expect(!edit.deletesWithWorkdayChange(edit.blocks[0], at: now))
        #expect(edit.deletesWithWorkdayChange(edit.blocks[1], at: now))
        #expect(edit.blocks == original.blocks)
        edit.changeWorkday(to: edit.originalDay)
        #expect(edit == original)
    }

    @Test func deletionNeverCarriesOverToAnotherDestination() {
        var edit = PlannedEdit(day: nil, blocks: [block("existing", start: now)],
                               originalDay: nil, originalRecurringMinutes: nil)
        edit.changeWorkday(to: today)
        edit.workdayBlockChoice = .delete
        edit.changeWorkday(to: today)
        #expect(edit.workdayBlockChoice == .delete)
        edit.changeWorkday(to: tomorrow)
        #expect(edit.moveBlocks)
        edit.workdayBlockChoice = .delete
        edit.changeWorkday(to: nil)
        #expect(edit.moveBlocks)
        #expect(!edit.hasWorkdayChange)
    }
}
