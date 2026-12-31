import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The sections of the task list with waiting marks: "Nachfassen" at the top, the date sections, "Warte auf" at the end.
@MainActor
struct WaitingSectionsTests {
    let calendar = testCalendar()
    /// Wednesday, 18 November 2026.
    let today = PlanDay(year: 2026, month: 11, day: 18)

    private func later(_ days: Int) -> PlanDay { today.adding(days: days, calendar: calendar) }

    private func due(_ days: Int) -> DueDate {
        let day = later(days)
        return DueDate(year: day.year, month: day.month, day: day.day)
    }

    private func mark(_ task: TaskItem, followUp: PlanDay? = nil, person: String = "Anna Weber", detachedSince: Date? = nil,
                      reason: WaitingDetachedReason? = nil) -> WaitingMarkValue {
        WaitingMarkValue(taskKey: task.id.key, personName: person, friendID: nil, note: "", followUp: followUp,
                         createdAt: testNow(), updatedAt: testNow(), title: task.title, containerName: "Liste", urlString: nil,
                         detachedSince: detachedSince, detachedReason: reason, detachedDetail: "", since: later(-3))
    }

    private func makeModel(_ providers: [FakeTaskProvider], marks: [WaitingMarkValue]) -> TaskListModel {
        let model = TaskListModel(providers: providers, now: { testNow() }, calendar: testCalendar())
        model.waitingInputs = { marks }
        return model
    }

    private func titles(_ sections: [(TaskSection, [TaskItem])]) -> [String] { sections.flatMap { $0.1 }.map(\.title) }

    @Test func dormantTask_isInNoDateSection_andOnceInWaiting() async {
        let dormant = makeTask("Kaution zurück?", source: .local)
        let plain = makeTask("Einkaufen", source: .local)
        let model = makeModel([FakeTaskProvider(source: .local, tasks: [dormant, plain])], marks: [mark(dormant, followUp: later(7))])
        await model.reload()
        #expect(titles(model.sections) == ["Einkaufen"])
        #expect(model.waitingItems.map(\.title) == ["Kaution zurück?"])
        #expect(model.followUpItems.isEmpty)
    }

    @Test func sourceFilterLocal_showsOnlyLocalInWaiting() async {
        let local = makeTask("Lokal ruht", source: .local)
        let reminder = makeTask("Erinnerung ruht", source: .reminders)
        let model = makeModel([FakeTaskProvider(source: .local, tasks: [local]), FakeTaskProvider(source: .reminders, tasks: [reminder])],
                              marks: [mark(local, followUp: later(3)), mark(reminder, followUp: later(3))])
        await model.reload()
        #expect(Set(model.waitingItems.map(\.title)) == ["Lokal ruht", "Erinnerung ruht"])
        model.filter = .local
        #expect(model.waitingItems.map(\.title) == ["Lokal ruht"])
        model.filter = .reminders
        #expect(model.waitingItems.map(\.title) == ["Erinnerung ruht"])
    }

    @Test func followUpDue_isOnceInFollowUp_notInWaiting() async {
        let offer = makeTask("Angebot prüfen", source: .local, due: due(4))
        let overdue = makeTask("Überfällig mit Vermerk", source: .local, due: due(-2))
        let model = makeModel([FakeTaskProvider(source: .local, tasks: [offer, overdue])],
                              marks: [mark(offer, followUp: today), mark(overdue, followUp: later(-1))])
        await model.reload()
        // Criterion 6: a follow-up that is due always stands in "Nachfassen", whatever the due date says.
        #expect(Set(model.followUpItems.map(\.title)) == ["Angebot prüfen", "Überfällig mit Vermerk"])
        #expect(titles(model.sections).isEmpty)
        #expect(model.waitingItems.isEmpty)
    }

    @Test func dueReached_staysInTodayWithBadge() async {
        let task = makeTask("Vertrag zurückschicken", source: .local, due: due(0))
        let model = makeModel([FakeTaskProvider(source: .local, tasks: [task])], marks: [mark(task, followUp: later(2), person: "Kanzlei Brandt")])
        await model.reload()
        #expect(model.sections.first?.0 == .today)
        #expect(titles(model.sections) == ["Vertrag zurückschicken"])
        #expect(model.followUpItems.isEmpty && model.waitingItems.isEmpty)
        #expect(model.waitingBadge(for: task, locale: Locale(identifier: "de_DE"))?.text == "wartet auf Kanzlei Brandt")
    }

    @Test func noMarks_noExtraSections() async {
        let tasks = [makeTask("A", source: .local), makeTask("B", source: .local, due: due(1))]
        let model = makeModel([FakeTaskProvider(source: .local, tasks: tasks)], marks: [])
        await model.reload()
        #expect(model.followUpItems.isEmpty && model.waitingItems.isEmpty)
        #expect(model.followUpDetached.isEmpty && model.waitingDetached.isEmpty)
        #expect(Set(titles(model.sections)) == ["A", "B"])
        #expect(model.waitingBadge(for: tasks[0]) == nil)
    }

    @Test func everyTaskIsInExactlyOneSection() async {
        // Every combination of follow-up day and due date.
        let followUps: [PlanDay?] = [nil, later(-2), today, later(3)]
        let dues: [DueDate?] = [nil, due(-1), due(0), due(5)]
        var tasks: [TaskItem] = []
        var marks: [WaitingMarkValue] = []
        for (fIndex, followUp) in followUps.enumerated() {
            for (dIndex, dueDate) in dues.enumerated() {
                let task = makeTask("Aufgabe \(fIndex)\(dIndex)", source: .local, due: dueDate)
                tasks.append(task)
                marks.append(mark(task, followUp: followUp))
            }
        }
        let unmarked = makeTask("Ohne Vermerk", source: .local)
        tasks.append(unmarked)
        let model = makeModel([FakeTaskProvider(source: .local, tasks: tasks)], marks: marks)
        await model.reload()
        let all = titles(model.sections) + model.followUpItems.map(\.title) + model.waitingItems.map(\.title)
        #expect(all.count == tasks.count)
        #expect(Set(all) == Set(tasks.map(\.title)))
    }

    @Test func dormantOrder_andFollowUpOrder() async {
        let late = makeTask("Lange fällig", source: .local)
        let recent = makeTask("Gerade fällig", source: .local)
        let soon = makeTask("Bald", source: .local)
        let distant = makeTask("Später", source: .local)
        let noDate = makeTask("Ohne Datum", source: .local)
        let model = makeModel([FakeTaskProvider(source: .local, tasks: [noDate, distant, recent, soon, late])],
                              marks: [mark(late, followUp: later(-5)), mark(recent, followUp: today), mark(soon, followUp: later(2)),
                                      mark(distant, followUp: later(9)), mark(noDate)])
        await model.reload()
        #expect(model.followUpItems.map(\.title) == ["Lange fällig", "Gerade fällig"])
        #expect(model.waitingItems.map(\.title) == ["Bald", "Später", "Ohne Datum"])
    }

    @Test func detachedRows_followTheirFollowUpDay() async {
        let gone1 = makeTask("Weg fällig", source: .reminders)
        let gone2 = makeTask("Weg ruhend", source: .reminders)
        let gone3 = makeTask("Weg ohne Datum", source: .reminders)
        let marks = [mark(gone1, followUp: later(-1), detachedSince: testNow()), mark(gone2, followUp: later(4), detachedSince: testNow()),
                     mark(gone3, detachedSince: testNow())]
        let model = makeModel([FakeTaskProvider(source: .reminders, tasks: [])], marks: marks)
        await model.reload()
        #expect(model.followUpDetached.map(\.title) == ["Weg fällig"])
        #expect(model.waitingDetached.map(\.title) == ["Weg ruhend", "Weg ohne Datum"])
        // The source filter applies to them as well.
        model.filter = .local
        #expect(model.followUpDetached.isEmpty && model.waitingDetached.isEmpty)
    }

    @Test func selectedTaskTitles_followVisibleSectionsAndSkipHiddenRows() async {
        let followUp = makeTask("Follow up", source: .local)
        let dormant = makeTask("Waiting", source: .local)
        let tomorrow = makeTask("Tomorrow", source: .local, due: due(1))
        let current = makeTask("Today", source: .local, due: due(0))
        let other = makeTask("Unselected", source: .local)
        let local = FakeTaskProvider(source: .local, tasks: [dormant, tomorrow, other, current, followUp])
        let model = makeModel([local], marks: [mark(dormant), mark(followUp, followUp: today)])
        await model.reload()

        let selection: Set<TaskID> = [dormant.id, tomorrow.id, current.id, followUp.id]
        #expect(model.selectedTaskTitles(in: selection, waitingExpanded: true) == "Follow up\nToday\nTomorrow\nWaiting")
        #expect(model.selectedTaskTitles(in: selection, waitingExpanded: false) == "Follow up\nToday\nTomorrow")
        #expect(model.selectedTaskTitles(in: [dormant.id], waitingExpanded: false) == nil)
        #expect(model.selectedTaskTitles(in: [], waitingExpanded: true) == nil)
    }

    @Test func selectedTaskTitles_includeOfflineDuplicatesWithoutNotesOrLinks() async {
        var cached = makeTask("Review\r\nplan", source: .github)
        cached.notes = "Private notes"
        cached.url = URL(string: "https://example.org/issue/1")
        let github = FakeTaskProvider(source: .github, tasks: [cached])
        github.offlineSince = testNow()
        let local = makeTask("Review plan", source: .local)
        let model = makeModel([github, FakeTaskProvider(source: .local, tasks: [local])], marks: [])
        await model.reload()

        let selection: Set<TaskID> = [cached.id, local.id, TaskID(source: .local, rawValue: "Removed")]
        #expect(model.sourceStates[.github]?.isOffline == true)
        #expect(model.selectedTaskTitles(in: selection, waitingExpanded: false) == "Review plan\nReview plan")
        model.filter = .local
        #expect(model.selectedTaskTitles(in: selection, waitingExpanded: false) == "Review plan")
    }

    @Test func visibleTaskIDs_skipCollapsedWaiting() async {
        let dormant = makeTask("Ruht", source: .local)
        let followUp = makeTask("Nachfassen", source: .local)
        let plain = makeTask("Normal", source: .local)
        let model = makeModel([FakeTaskProvider(source: .local, tasks: [dormant, followUp, plain])],
                              marks: [mark(dormant, followUp: later(5)), mark(followUp, followUp: today)])
        await model.reload()
        #expect(model.visibleTaskIDs(waitingExpanded: false) == [followUp.id, plain.id])
        #expect(model.visibleTaskIDs(waitingExpanded: true) == [dormant.id, followUp.id, plain.id])
    }

    @Test func bulkActions_skipCollapsedTasksAndRespectOfflineSources() async {
        let resting = makeTask("Waiting", source: .local)
        let followUp = makeTask("Follow up", source: .local)
        let cached = makeTask("Offline", source: .github)
        let local = FakeTaskProvider(source: .local, tasks: [resting, followUp, makeTask("Unselected", source: .local)])
        let github = FakeTaskProvider(source: .github, tasks: [cached])
        github.offlineSince = testNow()
        let model = makeModel([local, github], marks: [mark(resting), mark(followUp, followUp: today)])
        await model.reload()
        let selection: Set<TaskID> = [resting.id, followUp.id, cached.id]
        #expect(Set(model.bulkTaskIDs(in: selection, waitingExpanded: true, for: .planOrWait)) == selection)
        #expect(Set(model.bulkTaskIDs(in: selection, waitingExpanded: false, for: .planOrWait)) == [followUp.id, cached.id])
        #expect(model.bulkTaskIDs(in: selection, waitingExpanded: false, for: .due) == [followUp.id])
        let writable = model.bulkTaskIDs(in: selection, waitingExpanded: false, for: .completeOrDelete)
        #expect(writable == [followUp.id])
        await model.delete(writable)
        #expect(local.deleted.map { $0.0 } == [followUp.id])
        #expect(github.deleted.isEmpty)
    }

    @Test func bulkActions_recheckVisibilityAfterReload() async {
        var waiting = makeTask("Due today", source: .local, due: due(0))
        let removed = makeTask("Removed", source: .local)
        let kept = makeTask("Still visible", source: .local)
        let local = FakeTaskProvider(source: .local, tasks: [waiting, removed, kept])
        let model = makeModel([local], marks: [mark(waiting, followUp: later(5))])
        await model.reload()
        let selection = model.visibleTaskIDs(waitingExpanded: false)
        #expect(selection == [waiting.id, removed.id, kept.id])

        // The same task now rests in the closed section. Another disappears and a new one arrives.
        waiting.due = due(3)
        local.tasks = [waiting, kept, makeTask("New", source: .local)]
        await model.reload()
        for target in [TaskListModel.BulkTarget.planOrWait, .completeOrDelete, .due] {
            #expect(model.bulkTaskIDs(in: selection, waitingExpanded: false, for: target) == [kept.id])
            #expect(model.bulkTaskIDs(in: [waiting.id, removed.id], waitingExpanded: false, for: target).isEmpty)
        }
    }

    @Test func headerToggle_writesTheSetting() {
        // The head of "Warte auf" reads and writes this setting (no view state), so the section keeps its state over a restart.
        let settings = AppSettings()
        #expect(settings.waitingSectionExpanded == false)
        settings.waitingSectionExpanded.toggle()
        #expect(settings.waitingSectionExpanded == true)
    }
}
