import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// Which entries of "Warte auf · nur in Tagwerk" a menu offers.
@MainActor
struct WaitingMenuTests {
    @Test func noMark_offersWaitFor() {
        #expect(WaitingMenu.entries(state: .none, isRecurring: false, isCompleted: false) == [.waitFor])
    }

    @Test func withMark_offersFourActions() {
        for state in [WaitingState.dormant, .followUpDue, .dueReached] {
            #expect(WaitingMenu.entries(state: state, isRecurring: false, isCompleted: false)
                    == [.answered, .moveFollowUp, .backToFlow, .edit])
        }
    }

    @Test func recurringOrCompleted_offersNothing() {
        #expect(WaitingMenu.entries(state: .none, isRecurring: true, isCompleted: false).isEmpty)
        #expect(WaitingMenu.entries(state: .dormant, isRecurring: true, isCompleted: false).isEmpty)
        #expect(WaitingMenu.entries(state: .none, isRecurring: false, isCompleted: true).isEmpty)
    }

    @Test func offline_stillOffersEverything() {
        // The entries depend only on the mark: a read-only source (GitHub offline) changes nothing.
        #expect(WaitingMenu.entries(state: .none, isRecurring: false, isCompleted: false) == [.waitFor])
        #expect(WaitingMenu.entries(state: .followUpDue, isRecurring: false, isCompleted: false).count == 4)
    }

    @Test func dormant_hidesPlanning() async throws {
        // The "Einplanen" section is missing while the task rests: it follows `waitingState(of:) == .dormant`.
        let task = makeTask("Ruht", source: .local)
        let model = TaskListModel(providers: [FakeTaskProvider(source: .local, tasks: [task])], now: testNow, calendar: testCalendar())
        let today = PlanDay(year: 2026, month: 11, day: 18)
        let mark = WaitingMarkValue(taskKey: task.id.key, personName: "Anna", friendID: nil, note: "", followUp: today.adding(days: 3, calendar: testCalendar()),
                                    createdAt: testNow(), updatedAt: testNow(), title: "Ruht", containerName: "local", urlString: nil,
                                    detachedSince: nil, detachedReason: nil, detachedDetail: "", since: today)
        model.waitingInputs = { [mark] }
        await model.reload()
        #expect(model.waitingState(of: task) == .dormant)
    }
}
