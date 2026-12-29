import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The state of the sheet "Warte auf …".
@MainActor
struct WaitingSheetModelTests {
    let calendar = testCalendar()
    let german = Locale(identifier: "de_DE")
    /// Wednesday, 18 November 2026.
    let today = PlanDay(year: 2026, month: 11, day: 18)

    private func day(_ offset: Int) -> PlanDay { today.adding(days: offset, calendar: calendar) }

    private func make(_ tasks: [TaskItem], defaultDays: Int = 3, existing: WaitingMarkValue? = nil, skipped: Int = 0,
                      planned: [TaskID: PlanDay] = [:], blocks: [TaskID: Int] = [:]) -> WaitingSheetModel {
        WaitingSheetModel(tasks: tasks, skippedRecurring: skipped, existing: existing, defaultDays: defaultDays, today: today,
                          calendar: calendar, locale: german, plannedDayOf: { planned[$0] }, blockCountOf: { blocks[$0] ?? 0 })
    }

    private func task(_ title: String = "Angebot", source: TaskSource = .local, due: Int? = nil) -> TaskItem {
        makeTask(title, source: source, due: due.map { DueDate(year: day($0).year, month: day($0).month, day: day($0).day) })
    }

    @Test func default_followUpIsInThreeDays() {
        let model = make([task()])
        #expect(model.choice == .days(3))
        #expect(model.followUp == day(3))
        // The setting 0 means "Ohne"; a distance that is not a quick choice becomes a date.
        #expect(make([task()], defaultDays: 0).choice == .none)
        #expect(make([task()], defaultDays: 0).followUp == nil)
        #expect(make([task()], defaultDays: 5).choice == .date(day(5)))
        #expect(make([task()], defaultDays: 14).choice == .days(14))
    }

    @Test func dueDateAnchorsTheDefaultUntilAnExplicitChoice() {
        let model = make([task(due: 10)])
        #expect(model.choice == .beforeDue(3))
        #expect(model.followUp == day(7))
        #expect(model.quickChoices.prefix(4).map(\.title) == ["1 Tag vorher", "3 Tage vorher", "7 Tage vorher", "14 Tage vorher"])
        #expect(model.quickChoices.filter { model.isSelected($0) }.map(\.key) == ["before-3"])
        model.choice = .beforeDue(7)
        #expect(model.followUp == day(3) && model.draft.leadDays == 7)
        model.choice = .beforeDue(3)
        model.updateEditorDue(task(due: 5).due)
        #expect(model.followUp == day(2))
        model.choice = .days(3)
        model.updateEditorDue(task(due: 15).due)
        #expect(model.followUp == day(3))
        #expect(model.draft.leadDays == nil)
        #expect(make([task(due: 2)]).followUp == day(-1))
        #expect(make([task(due: -1)]).followUp == day(-4))
        #expect(make([task(due: 15)], defaultDays: 7).followUp == day(8))
        #expect(make([task(due: 15)], defaultDays: 0).followUp == nil)
    }

    @Test func deadlineOffsetsShowTheActualDayEvenBeforeTheMarkWasCreated() {
        let now = PlanDay(year: 2026, month: 12, day: 28)
        let item = makeTask("Review", source: .local, due: DueDate(year: 2026, month: 12, day: 25))
        let model = WaitingSheetModel(tasks: [item], defaultDays: 3, today: now, calendar: calendar, locale: german)
        for (lead, expectedDay) in [(1, 24), (3, 22), (7, 18)] {
            model.choice = .beforeDue(lead)
            let expected = PlanDay(year: 2026, month: 12, day: expectedDay)
            #expect(model.draft.followUp == expected)
            #expect(model.draft.leadDays == lead)
            #expect(model.chosenDayText == "überfällig seit \(WaitingText.dayText(expected, calendar: calendar, locale: german))")
            #expect(!model.rests(withDue: item.due))
        }
    }

    @Test func unsavedDeadlineChangesOnlyAffectRelativeChoices() {
        let model = make([task(due: 0)])
        for lead in [1, 3, 7] {
            model.choice = .beforeDue(lead)
            for offset in [0, 1, lead, lead + 1] {
                let due = task(due: offset).due
                model.updateEditorDue(due)
                #expect(model.followUp == day(offset - lead))
                #expect(model.chosenDayText.hasPrefix("überfällig seit ") == (offset < lead))
                #expect(model.rests(withDue: due) == (offset > lead))
            }
        }
        model.choice = .date(day(5))
        model.updateEditorDue(task(due: -1).due)
        #expect(model.draft.followUp == day(5) && model.draft.leadDays == nil)
        #expect(model.chosenDayText == WaitingText.dayText(day(5), calendar: calendar, locale: german))
        model.choice = .none
        model.updateEditorDue(task(due: 9).due)
        #expect(model.draft.followUp == nil && model.draft.leadDays == nil)
        #expect(model.chosenDayText.isEmpty)
    }

    @Test func existingMark_fillsTheFields() {
        let item = task()
        let mark = WaitingMarkValue(taskKey: item.id.key, personName: "Anna", friendID: UUID(), note: "Angebot", followUp: day(7),
                                    createdAt: testNow(), updatedAt: testNow(), title: "Angebot", containerName: "local", urlString: nil,
                                    detachedSince: nil, detachedReason: nil, detachedDetail: "", since: today)
        let model = make([item], existing: mark)
        #expect(model.personName == "Anna" && model.note == "Angebot" && model.choice == .days(7) && model.friendID == mark.friendID)
        model.note = "Antwort"
        #expect(model.draft.friendID == mark.friendID)
        // Typing another name drops the link to the friend.
        model.personName = "Anna W."
        model.personTextChanged()
        #expect(model.friendID == nil)
    }

    @Test func quickChoices_nameTheWeekday() {
        let titles = make([task()]).quickChoices.map(\.title)
        #expect(titles == ["Morgen · Do.", "In 3 Tagen · Sa.", "In 1 Woche · Mi.", "In 2 Wochen · Mi.", "Datum …", "Ohne"])
        #expect(make([task()]).quickChoices.map(\.key) == ["1", "3", "7", "14", "date", "none"])
    }

    @Test func pickingASuggestion_setsNameAndFriend() {
        let model = make([task()])
        let friend = UUID()
        model.pick(WaitingPersonSuggestions.Suggestion(name: "Lea", friendID: friend, accountLabel: "GitHub · @lea"))
        #expect(model.draft.personName == "Lea" && model.draft.friendID == friend)
        model.personTextChanged()
        #expect(model.friendID == friend)
    }

    @Test func pickingASharedName_savesOnlyTheName() throws {
        let model = make([task()])
        let friends = [(UUID(), "Lea"), (UUID(), "Lea")]
        let suggestions = WaitingPersonSuggestions.make(recent: ["Lea"], friends: friends, assignees: [], viewer: nil, query: "")
        model.pick(try #require(suggestions.first))
        #expect(model.draft.personName == "Lea" && model.draft.friendID == nil)
    }

    @Test func hint_dueBeforeFollowUp_namesTheDueDay() {
        let model = make([task(due: 2)])
        model.choice = .days(7)
        #expect(model.hint.hasPrefix("Fällig Fr."))
        #expect(model.hint.hasSuffix("Die Aufgabe kommt spätestens dann zurück."))
    }

    @Test func hint_restsUntilFollowUp() {
        #expect(make([task()]).hint == "Bis dahin ruht die Aufgabe.")
        #expect(make([task(due: 10)]).hint == "Bis dahin ruht die Aufgabe.")
        #expect(make([task()], defaultDays: 0).hint == "Ohne Nachfassdatum ruht die Aufgabe, bis du sie zurückholst.")
    }

    @Test func hint_doesNotPromiseToHideTasksAlreadyDue() {
        for offset in [-1, 0] {
            let model = make([task(due: offset)])
            #expect(model.hint == "Die Aufgabe ist bereits fällig und bleibt sichtbar.")
            model.choice = .none
            #expect(model.hint == "Die Aufgabe ist bereits fällig und bleibt sichtbar.")
            model.choice = .date(today)
            #expect(model.hint.contains("Nachfassen"))
        }
    }

    @Test func planning_mixedSelectionCountsOnlyDaysAndBlocksThatCanBeRemoved() {
        let active = task("Heute", due: 0)
        let resting = task("Später", due: 5)
        let tasks = [active, resting]
        let model = make(tasks, planned: [active.id: today], blocks: [active.id: 3, resting.id: 1])
        #expect(model.showsPlanning && !model.deletesBlocks)
        model.deleteFutureBlocks = true
        #expect(model.deletesBlocks)
        #expect(model.plannedDaysText == nil)
        #expect(model.futureBlocksText == "1 künftigen Zeitblock löschen")
        #expect(model.hint.contains("Bereits fällige Aufgaben bleiben sichtbar"))
        let untouched = make(tasks, planned: [active.id: today], blocks: [active.id: 3])
        #expect(!untouched.showsPlanning && !untouched.deletesBlocks)
        model.choice = .date(today)
        #expect(!model.showsPlanning && model.futureBlocksText == nil)
        #expect(!model.deletesBlocks)
    }

    @Test func planning_editorUsesTheUnsavedDeadline() {
        let item = task(due: 0)
        let model = make([item], planned: [item.id: today], blocks: [item.id: 2])
        #expect(!model.showsPlanning && !model.deletesBlocks)
        model.updateEditorDue(nil)
        #expect(model.showsPlanning && !model.deletesBlocks)
        model.deleteFutureBlocks = true
        #expect(model.deletesBlocks)
        #expect(model.hint == "Bis dahin ruht die Aufgabe.")
        #expect(model.plannedDaysText == "Geplant für heute wird entfernt")
        #expect(model.futureBlocksText == "2 künftige Zeitblöcke löschen")
        model.updateEditorDue(item.due)
        #expect(!model.showsPlanning && !model.deletesBlocks)
        #expect(model.plannedDaysText == nil && model.futureBlocksText == nil)
    }

    @Test func planning_hiddenDeletionDoesNotReturnWithTheSameFollowUp() {
        let item = task(due: 5)
        let model = make([item], blocks: [item.id: 1])
        model.deleteFutureBlocks = true
        #expect(model.deletesBlocks)

        model.choice = .beforeDue(7)
        #expect(model.futureBlocksText == nil && !model.deleteFutureBlocks)
        model.choice = .beforeDue(3)
        #expect(model.futureBlocksText != nil && !model.deletesBlocks)
        model.deleteFutureBlocks = true
        #expect(model.deletesBlocks)
    }

    @Test func planning_changingWhichTasksLoseBlocksRequiresANewChoiceInBothDirections() {
        let soon = task("Soon", due: 2)
        let later = task("Later", due: 10)
        let model = make([soon, later], blocks: [soon.id: 1, later.id: 1])
        #expect(model.futureBlocksText == "1 künftigen Zeitblock löschen")
        model.deleteFutureBlocks = true

        model.choice = .days(3)
        #expect(model.futureBlocksText == "2 künftige Zeitblöcke löschen")
        #expect(!model.deleteFutureBlocks && !model.deletesBlocks)
        model.deleteFutureBlocks = true
        model.choice = .beforeDue(3)
        #expect(model.futureBlocksText == "1 künftigen Zeitblock löschen")
        #expect(!model.deleteFutureBlocks && !model.deletesBlocks)
    }

    @Test func planning_changesToTasksWithoutBlocksPreserveTheDeletionChoice() {
        let planned = task("Planned", due: 2)
        let blocked = task("With blocks", due: 10)
        let model = make([planned, blocked], planned: [planned.id: today], blocks: [blocked.id: 1])
        model.deleteFutureBlocks = true
        #expect(model.plannedDaysText == nil)
        model.choice = .none
        #expect(model.plannedDaysText != nil && model.deletesBlocks)
        model.choice = .date(day(7))
        #expect(model.deletesBlocks)
        model.deleteFutureBlocks = false
        model.choice = .beforeDue(3)
        #expect(!model.deleteFutureBlocks)
    }

    @Test func planning_editorResetsDeletionOnlyWhenTheUnsavedDeadlineChangesTheAffectedTasks() {
        let item = task()
        let model = make([item], blocks: [item.id: 1])
        model.deleteFutureBlocks = true
        model.updateEditorDue(task(due: 10).due)
        #expect(model.choice == .beforeDue(3) && model.deletesBlocks)
        model.updateEditorDue(task(due: 5).due)
        #expect(model.deletesBlocks)

        model.updateEditorDue(task(due: 3).due)
        #expect(!model.showsPlanning && !model.deleteFutureBlocks)
        model.updateEditorDue(nil)
        #expect(model.choice == .days(3) && model.showsPlanning && !model.deletesBlocks)
    }

    @Test func overdueMark_isPreservedUntilANewDayIsChosen() throws {
        let model = make([task()])
        model.choice = .date(day(-2))
        #expect(model.pickedDate == day(1))
        #expect(model.draft.followUp == day(-2))
        let dateChoice = try #require(model.quickChoices.first { $0.key == "date" })
        #expect(!model.isSelected(dateChoice))
    }

    @Test func planning_shownOnlyWhenTheResultIsDormant() {
        let item = task()
        let model = make([item], planned: [item.id: today])
        #expect(model.showsPlanning && model.plannedDaysText == "Geplant für heute wird entfernt")
        // A follow-up for today does not rest.
        model.choice = .days(0)
        #expect(!model.showsPlanning)
        // Without a planned day or blocks there is nothing to say.
        #expect(!make([task()]).showsPlanning)
        // A task that is due today does not rest either.
        let dueToday = task("Heute", due: 0)
        #expect(!make([dueToday], planned: [dueToday.id: today]).showsPlanning)
    }

    @Test func planning_keepsFutureBlocksUntilDeletionIsEnabled() {
        let item = task()
        let model = make([item], blocks: [item.id: 2])
        #expect(model.showsPlanning && model.plannedDaysText == nil)
        #expect(model.futureBlocksText == "2 künftige Zeitblöcke löschen")
        #expect(!model.deleteFutureBlocks && !model.deletesBlocks)
        model.deleteFutureBlocks = true
        #expect(model.deletesBlocks)
        model.deleteFutureBlocks = false
        #expect(!model.deletesBlocks)
        #expect(make([item], blocks: [item.id: 1]).futureBlocksText == "1 künftigen Zeitblock löschen")
    }

    @Test func footer_perSource() {
        let base = "Nur in Tagwerk. Es wird nichts gesendet."
        #expect(make([task()]).footer == base)
        #expect(make([task(source: .reminders)]).footer == base + " Die Erinnerungen-App zeigt die Aufgabe unverändert.")
        #expect(make([task(source: .github)]).footer == base + " GitHub zeigt das Issue unverändert.")
        #expect(make([task("A"), task("B", source: .github)]).footer == base + " Die Quellen zeigen die Aufgaben unverändert.")
    }

    @Test func several_skipRecurring_andSayHowMany() {
        #expect(make([task("A"), task("B")], skipped: 1).skippedText == "1 wiederkehrende Aufgabe wird übersprungen")
        #expect(make([task("A"), task("B")], skipped: 3).skippedText == "3 wiederkehrende Aufgaben werden übersprungen")
        #expect(make([task("A"), task("B")]).skippedText == nil)
        #expect(make([task("A"), task("B")]).headTitle == "2 Aufgaben")
        #expect(make([task("A")]).headTitle == "A")
    }

    @Test func editorDraft_dormant_hidesPlannedSection() {
        let item = task()
        let model = make([item])
        // Three days out and no due date: the task rests, so the editor hides its plan.
        #expect(model.rests(withDue: nil))
        // A due date in the future does not end the rest yet (the task comes back on that day).
        #expect(model.rests(withDue: DueDate(year: day(1).year, month: day(1).month, day: day(1).day)))
        // A due date of today ends the rest.
        #expect(!model.rests(withDue: DueDate(year: today.year, month: today.month, day: today.day)))
        // A follow-up today does not rest either.
        model.choice = .days(0)
        #expect(!model.rests(withDue: nil))
    }
}
