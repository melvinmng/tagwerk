import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// Which entries of "Warte auf · nur in Tagwerk" a menu offers.
@MainActor
struct WaitingMenuTests {
    @Test func moveTitlesKeepDistinctPastDatesAcrossLeapDay() {
        let today = PlanDay(year: 2028, month: 3, day: 2)
        let due = DueDate(year: 2028, month: 3, day: 1, hour: 9)
        let titles = WaitingRule.quickFollowUpDays.map {
            WaitingMenu.moveTitle(days: $0, due: due, today: today, calendar: testCalendar(), locale: Locale(identifier: "de_DE"))
        }
        #expect(titles == [
            "1 Tag vorher · 29.02. · überfällig",
            "3 Tage vorher · 27.02. · überfällig",
            "7 Tage vorher · 23.02. · überfällig",
            "14 Tage vorher · 16.02. · überfällig"
        ])
    }

    @Test func moveTitlesRespectTodayAndTheLocaleAcrossNewYear() {
        let today = PlanDay(year: 2026, month: 12, day: 31)
        let due = DueDate(year: 2027, month: 1, day: 3)
        let calendar = testCalendar()
        let current = WaitingMenu.moveTitle(days: 3, due: due, today: today, calendar: calendar, locale: Locale(identifier: "de_DE"))
        #expect(current == "3 Tage vorher · 31.12.")
        let future = WaitingMenu.moveTitle(days: 1, due: due, today: today, calendar: calendar, locale: Locale(identifier: "en_US"))
        #expect(future == WaitingDefaultFollowUp.title(days: 1) + " · 01/02/2027")
    }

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
