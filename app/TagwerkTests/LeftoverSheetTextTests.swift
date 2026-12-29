import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct LeftoverSheetTextTests {
    let calendar = testCalendar()
    let today = PlanDay(year: 2026, month: 11, day: 19)  // Thursday

    @Test func outcomeText_namesMovedLateAndUnplaced() {
        #expect(LeftoverSheetText.outcome(moved: 3, late: 0, unplaced: 1) == "3 verschoben · 1 ohne freien Platz")
        #expect(LeftoverSheetText.outcome(moved: 4, late: 2, unplaced: 0) == "4 verschoben · 2 nach Fälligkeit")
        #expect(LeftoverSheetText.outcome(moved: 2, late: 1, unplaced: 3) == "2 verschoben · 1 nach Fälligkeit · 3 ohne freien Platz")
        #expect(LeftoverSheetText.outcome(moved: 0, late: 0, unplaced: 2) == "2 ohne freien Platz")
        #expect(LeftoverSheetText.outcome(moved: 0, late: 0, unplaced: 0) == "0 verschoben")
    }

    @Test func titles_followTheNextWorkingDay() {
        let tomorrow = today.adding(days: 1, calendar: calendar)
        let monday = today.adding(days: 4, calendar: calendar)
        #expect(LeftoverSheetText.moveAllTitle(day: tomorrow, today: today, calendar: calendar) == "Alles auf morgen")
        #expect(LeftoverSheetText.moveAllTitle(day: monday, today: today, calendar: calendar) == "Alles auf Montag")
        #expect(LeftoverSheetText.forceMoveTitle(day: tomorrow, today: today, calendar: calendar) == "Trotzdem auf morgen")
        #expect(LeftoverSheetText.forceMoveTitle(day: monday, today: today, calendar: calendar) == "Trotzdem auf Montag")
        #expect(LeftoverSheetText.singleMoveTitle(day: tomorrow, today: today, calendar: calendar) == "Morgen")
        #expect(LeftoverSheetText.freeBlockSubtitle(day: monday, today: today, calendar: calendar)
                == "Ab Montag, vor der Fälligkeit, ohne Überschneidung")
        #expect(LeftoverSheetText.freeBlockSubtitle(day: nil, today: today, calendar: calendar) == nil)
    }

    @Test func lineTitle_countsTheTasks() {
        #expect(LeftoverSheetText.lineTitle(count: 1) == "Unerledigtes verschieben · 1 Aufgabe")
        #expect(LeftoverSheetText.lineTitle(count: 3) == "Unerledigtes verschieben · 3 Aufgaben")
    }

    @Test func dueLabel_distinguishesMissingDateDateOnlyAndTime() {
        let german = Locale(identifier: "de_DE")
        let dateOnly = DueDate(year: 2026, month: 11, day: 19)
        let midnight = DueDate(year: 2026, month: 11, day: 19, hour: 0, minute: 0)
        let timed = DueDate(year: 2026, month: 11, day: 21, hour: 14, minute: 30)

        #expect(LeftoverSheetText.dueLabel(nil, today: today, calendar: calendar, locale: german) == "Ohne Fälligkeit")
        #expect(LeftoverSheetText.dueLabel(dateOnly, today: today, calendar: calendar, locale: german) == "Fälligkeit: heute")
        #expect(LeftoverSheetText.dueLabel(midnight, today: today, calendar: calendar, locale: german) == "Fälligkeit: heute, 00:00")
        #expect(LeftoverSheetText.dueLabel(timed, today: today, calendar: calendar, locale: german) == "Fälligkeit: 21.11., 14:30")
    }

    @Test func durationLabel_marksTheConfiguredDefault() {
        #expect(LeftoverSheetText.durationLabel(estimate: 90, defaultMinutes: 25) == "Geschätzte Dauer: 1 h 30")
        #expect(LeftoverSheetText.durationLabel(estimate: nil, defaultMinutes: 25) == "Standarddauer: 25 min")
    }

    @Test func singleMoveWarning_onlyMarksTargetsAfterTheDueDay() {
        let monday = PlanDay(year: 2026, month: 11, day: 23)
        let saturdayDue = DueDate(year: 2026, month: 11, day: 21)
        let mondayDue = DueDate(year: 2026, month: 11, day: 23, hour: 8)
        let tuesdayDue = DueDate(year: 2026, month: 11, day: 24)
        let target = LeftoverSheetText.singleMoveTitle(day: monday, today: today, calendar: calendar)

        #expect(LeftoverSheetText.singleMoveWarning(due: saturdayDue, day: monday, today: today, calendar: calendar)
                == "\(target) · nach Fälligkeit")
        #expect(LeftoverSheetText.singleMoveWarning(due: mondayDue, day: monday, today: today, calendar: calendar) == nil)
        #expect(LeftoverSheetText.singleMoveWarning(due: tuesdayDue, day: monday, today: today, calendar: calendar) == nil)
        #expect(LeftoverSheetText.singleMoveWarning(due: nil, day: monday, today: today, calendar: calendar) == nil)
        #expect(LeftoverSheetText.singleMoveWarning(due: saturdayDue, day: nil, today: today, calendar: calendar) == nil)
    }

    @Test func header_sumsMinutes() {
        #expect(LeftoverSheetText.header(count: 3, minutes: 150) == "3 Aufgaben · 2 h 30")
        #expect(LeftoverSheetText.header(count: 1, minutes: 45) == "1 Aufgabe · 45 min")
    }

    @Test func moveAllSubtitle_namesDayAndFit() {
        let saturday = PlanDay(year: 2026, month: 11, day: 21)
        let tomorrow = PlanDay(year: 2026, month: 11, day: 20)
        #expect(LeftoverSheetText.moveAllSubtitle(fit: .fits(freeMinutes: 240), day: saturday, today: today, calendar: calendar)
                == "Samstag hat 4 h frei · passt")
        #expect(LeftoverSheetText.moveAllSubtitle(fit: .tight(freeMinutes: 90, neededMinutes: 150), day: tomorrow, today: today, calendar: calendar)
                == "Morgen: knapp, 1 h 30 frei, 2 h 30 nötig")
        #expect(LeftoverSheetText.moveAllSubtitle(fit: .dayOff, day: saturday, today: today, calendar: calendar) == "Samstag ist kein Arbeitstag")
        #expect(LeftoverSheetText.moveAllSubtitle(fit: .unknown, day: saturday, today: today, calendar: calendar) == nil)
    }

    @Test func moveAllSubtitle_warnsWithOrWithoutCapacity() {
        let monday = today.adding(days: 4, calendar: calendar)
        #expect(LeftoverSheetText.moveAllSubtitle(fit: nil, day: monday, today: today, calendar: calendar) == nil)
        #expect(LeftoverSheetText.moveAllSubtitle(fit: nil, day: monday, today: today, calendar: calendar, lateCount: 1)
                == "1 Aufgabe würde nach ihrem Fälligkeitstag eingeplant.")
        #expect(LeftoverSheetText.moveAllSubtitle(fit: .fits(freeMinutes: 240), day: monday, today: today, calendar: calendar, lateCount: 2)
                == "Montag hat 4 h frei · passt\n2 Aufgaben würden nach ihrem Fälligkeitstag eingeplant.")
    }

    @Test func taskList_joinsAndTruncatesAfterThree() {
        #expect(LeftoverSheetText.taskList(["Exposé Kapitel 2", "Mail an Vermieter", "Wäsche"]) == "Exposé Kapitel 2 · Mail an Vermieter · Wäsche")
        #expect(LeftoverSheetText.taskList(["A", "B", "C", "D", "E"]) == "A · B · C und 2 weitere")
        #expect(LeftoverSheetText.taskList(["A"]) == "A")
    }

    @Test func unplacedReason_withAndWithoutDue() {
        #expect(LeftoverSheetText.unplacedReason(due: PlanDay(year: 2026, month: 11, day: 23), calendar: calendar)
                == "Kein freier Platz vor der Fälligkeit (Mo.)")
        #expect(LeftoverSheetText.unplacedReason(due: nil, calendar: calendar) == "Kein freier Platz in den nächsten Tagen")
    }

    @Test func report_carriesUnplacedTasks() {
        let id = TaskID(source: .local, rawValue: "1")
        let due = PlanDay(year: 2026, month: 11, day: 23)
        let report = LeftoverSheet.Report(moved: 2, late: 0, unplaced: 1, moves: [],
                                          unplacedTasks: [.init(id: id, title: "Wäsche", due: due)])
        #expect(report.unplacedTasks.map(\.title) == ["Wäsche"] && report.unplacedTasks.first?.due == due)
        // The default keeps the reports of the other callers as they were.
        #expect(LeftoverSheet.Report(moved: 1, late: 0, unplaced: 0, moves: []).unplacedTasks.isEmpty)
    }
}
