import Foundation
import Testing
@testable import TagwerkCore

struct NotificationPlanFollowUpTests {
    let calendar = makeCalendar()
    /// Wednesday, 18 Nov 2026, 08:00 in Berlin.
    var now: Date { instant(2026, 11, 18, 8, 0, in: calendar) }
    let german = Locale(identifier: "de_DE")
    let english = Locale(identifier: "en_US")

    private func day(_ dayOfMonth: Int, month: Int = 11) -> PlanDay { PlanDay(year: 2026, month: month, day: dayOfMonth) }

    private func followUp(_ title: String = "Angebot prüfen", source: TaskSource = .local, on followUpDay: PlanDay,
                          since: PlanDay? = nil, person: String = "Anna Weber") -> FollowUpReminder {
        FollowUpReminder(taskID: TaskID(source: source, rawValue: title), title: title, day: followUpDay,
                         since: since ?? followUpDay, personName: person)
    }

    private func rules(defaults: ReminderDefaults? = nil, quiet: QuietHours? = nil, hold: FocusHold? = nil,
                       limit: Int = NotificationBudget.tasksAndDeadlines) -> NotificationRules {
        NotificationRules(leadTimeMinutes: 120, includesDeadlineCalendars: true, limit: limit, quietHours: quiet, focusHold: hold,
                          defaults: defaults)
    }

    private func plan(_ followUps: [FollowUpReminder], tasks: [TaskItem] = [], rules: NotificationRules? = nil, at: Date? = nil,
                      locale: Locale? = nil) -> [PlannedNotification] {
        notificationPlan(tasks: tasks, deadlineEvents: [], followUps: followUps, rules: rules ?? self.rules(), now: at ?? now,
                         calendar: calendar, locale: locale ?? german)
    }

    private func dueTask(_ title: String, on dueDay: Int, source: TaskSource = .local) -> TaskItem {
        makeItem(title, due: DueDate(year: 2026, month: 11, day: dueDay), source: source)
    }

    @Test func followUp_inTheFuture_plansExactlyOne() {
        let item = followUp(on: day(20), since: day(15))
        let result = plan([item])
        #expect(result.count == 1)
        let note = result[0]
        #expect(note.id == PlannedNotification.identifier(forFollowUpOf: item.taskID))
        #expect(note.fireDate == instant(2026, 11, 20, 9, 0, in: calendar))
        #expect(note.title == "Nachfassen: Angebot prüfen")
        #expect(note.body == "Wartet seit 5 Tagen auf Anna Weber.")
        #expect(note.target == .task(item.taskID))
        #expect(note.source == .local)
    }

    @Test func followUp_firesAtTheAllDayDefaultOfItsSource() {
        var defaults = ReminderDefaults()
        defaults.set([.at(daysBefore: 0, hour: 8, minute: 30)], for: .localTask, isAllDay: true)
        defaults.set([.at(daysBefore: 0, hour: 7, minute: 15)], for: .githubIssue, isAllDay: true)
        let local = followUp("Lokal", on: day(20))
        let github = followUp("Issue", source: .github, on: day(20))
        let result = plan([local, github], rules: rules(defaults: defaults))
        let byID = Dictionary(uniqueKeysWithValues: result.map { ($0.id, $0.fireDate) })
        #expect(byID[PlannedNotification.identifier(forFollowUpOf: local.taskID)] == instant(2026, 11, 20, 8, 30, in: calendar))
        #expect(byID[PlannedNotification.identifier(forFollowUpOf: github.taskID)] == instant(2026, 11, 20, 7, 15, in: calendar))
    }

    @Test func followUp_withoutSuchDefault_firesAtNine() {
        let item = followUp(on: day(20))
        let nine = instant(2026, 11, 20, 9, 0, in: calendar)
        #expect(plan([item], rules: rules(defaults: ReminderDefaults())).map(\.fireDate) == [nine])
        var dayBefore = ReminderDefaults()
        dayBefore.set([.at(daysBefore: 1, hour: 18, minute: 0)], for: .localTask, isAllDay: true)
        #expect(plan([item], rules: rules(defaults: dayBefore)).map(\.fireDate) == [nine])
    }

    @Test func followUp_todayAfterTheHour_plansNothing() {
        let item = followUp(on: day(18))
        #expect(plan([item], at: instant(2026, 11, 18, 10, 0, in: calendar)).isEmpty)
        #expect(plan([item], at: instant(2026, 11, 18, 8, 0, in: calendar)).map(\.fireDate) == [instant(2026, 11, 18, 9, 0, in: calendar)])
        // A follow-up day in the past plans nothing either.
        #expect(plan([followUp("Alt", on: day(10))]).isEmpty)
    }

    @Test func followUp_movesOutOfQuietHoursAndFocus() {
        let item = followUp(on: day(20))
        let quiet = QuietHours(startMinutes: 8 * 60, endMinutes: 10 * 60)
        #expect(plan([item], rules: rules(quiet: quiet)).map(\.fireDate) == [instant(2026, 11, 20, 10, 0, in: calendar)])
        let hold = FocusHold(from: instant(2026, 11, 20, 8, 0, in: calendar), until: instant(2026, 11, 20, 12, 0, in: calendar))
        #expect(plan([item], rules: rules(hold: hold)).map(\.fireDate) == [instant(2026, 11, 20, 12, 0, in: calendar)])
    }

    @Test func overnightQuietHoursExpireOnlyTheFollowUpEvenWhenPlannedInAdvance() {
        var defaults = ReminderDefaults()
        defaults.set([.at(daysBefore: 0, hour: 23, minute: 0)], for: .localTask, isAllDay: true)
        let quiet = QuietHours(startMinutes: 22 * 60, endMinutes: 7 * 60)
        let config = rules(defaults: defaults, quiet: quiet)
        let item = followUp(on: day(17))
        let task = dueTask("Review", on: 17)
        for clock in [instant(2026, 11, 17, 21, 0, in: calendar), instant(2026, 11, 18, 6, 0, in: calendar)] {
            let result = plan([item], tasks: [task], rules: config, at: clock)
            #expect(result.map(\.id) == [PlannedNotification.identifier(for: task.id)])
            #expect(result.map(\.fireDate) == [instant(2026, 11, 18, 7, 0, in: calendar)])
        }
    }

    @Test func focusCannotReviveYesterdaysFollowUp() {
        var defaults = ReminderDefaults()
        defaults.set([.at(daysBefore: 0, hour: 23, minute: 0)], for: .localTask, isAllDay: true)
        let from = instant(2026, 11, 17, 22, 0, in: calendar)
        let until = instant(2026, 11, 18, 2, 0, in: calendar)
        let clock = instant(2026, 11, 18, 1, 59, in: calendar)
        let held = rules(defaults: defaults, hold: FocusHold(from: from, until: until))
        var ended = rules(defaults: defaults)
        ended.focusCatchUp = FocusCatchUp(from: from, at: until)
        for config in [held, ended] {
            #expect(plan([followUp(on: day(17))], rules: config, at: clock).isEmpty)
        }
    }

    @Test func followUp_identifierIsBudgetedAndCarriesTheSourcePrefix() {
        let item = followUp(source: .reminders, on: day(20))
        let id = PlannedNotification.identifier(forFollowUpOf: item.taskID)
        #expect(id.hasSuffix("#wait"))
        #expect(PlannedNotification.isBudgeted(id))
        #expect(id.hasPrefix(PlannedNotification.identifierPrefix(for: .reminders)))
        #expect(!id.hasPrefix(PlannedNotification.identifierPrefix(for: .github)))
    }

    @Test func followUp_andDueReminderOfTheSameTask_haveDifferentIdentifiers() {
        let task = dueTask("Angebot prüfen", on: 24)
        let item = followUp("Angebot prüfen", on: day(20))
        let result = plan([item], tasks: [task])
        #expect(result.count == 2)
        #expect(Set(result.map(\.id)).count == 2)
        #expect(result.map(\.id).contains(PlannedNotification.identifier(for: task.id)))
        #expect(result.map(\.id).contains(PlannedNotification.identifier(forFollowUpOf: task.id)))
    }

    @Test func dueReminders_areTheSameWithAndWithoutAMark() {
        let tasks = [dueTask("A", on: 19), dueTask("B", on: 22), dueTask("C", on: 25, source: .github)]
        let without = plan([], tasks: tasks)
        let with = plan([followUp("A", on: day(20)), followUp("Z", on: day(21))], tasks: tasks)
        #expect(with.filter { !$0.id.hasSuffix("#wait") } == without)
        #expect(with.count == without.count + 2)
    }

    @Test func limit_coversTasksDeadlinesAndFollowUps() {
        let tasks = (0..<50).map { dueTask("Aufgabe \($0)", on: 19 + $0 % 10) }
        let followUps = (0..<20).map { followUp("Wiedervorlage \($0)", on: day(19 + $0 % 10)) }
        let result = notificationPlanResult(tasks: tasks, deadlineEvents: [], followUps: followUps, rules: rules(), now: now,
                                            calendar: calendar, locale: german)
        #expect(result.notifications.count == NotificationBudget.tasksAndDeadlines)
        #expect(result.omittedCount == 70 - NotificationBudget.tasksAndDeadlines)
        #expect(Set(result.notifications.map(\.id)).count == result.notifications.count)
    }

    @Test func sameTaskTwice_isPlannedOnce() {
        let item = followUp(on: day(20))
        #expect(plan([item, item]).count == 1)
    }

    @Test func texts_withAndWithoutPerson_inGermanAndEnglish() {
        let withPerson = followUp("Angebot prüfen", on: day(20), since: day(15))
        let withoutPerson = followUp("Rückruf", on: day(20), since: day(15), person: "  ")
        let untitled = followUp(" ", on: day(20), since: day(15), person: "")
        let de = plan([withPerson, withoutPerson, untitled], locale: german)
        let en = plan([withPerson, withoutPerson, untitled], locale: english)
        func note(_ list: [PlannedNotification], _ item: FollowUpReminder) -> PlannedNotification {
            list.first { $0.id == PlannedNotification.identifier(forFollowUpOf: item.taskID) }!
        }
        #expect(note(de, withPerson).title == "Nachfassen: Angebot prüfen")
        #expect(note(de, withPerson).body == "Wartet seit 5 Tagen auf Anna Weber.")
        #expect(note(de, withoutPerson).body == "Wartet seit 5 Tagen.")
        #expect(note(de, untitled).title == "Nachfassen: Ohne Titel")
        #expect(note(en, withPerson).title == "Follow up: Angebot prüfen")
        #expect(note(en, withPerson).body == "Waiting for Anna Weber for 5 days.")
        #expect(note(en, withoutPerson).body == "Waiting for 5 days.")
        #expect(note(en, untitled).title == "Follow up: Untitled")
    }

    @Test func texts_sinceToday_yesterday_days_weeks() {
        func body(since: PlanDay, locale: Locale) -> String {
            plan([followUp(on: day(20), since: since)], locale: locale).first?.body ?? ""
        }
        #expect(body(since: day(20), locale: german) == "Wartet seit heute auf Anna Weber.")
        #expect(body(since: day(19), locale: german) == "Wartet seit gestern auf Anna Weber.")
        #expect(body(since: day(18), locale: german) == "Wartet seit 2 Tagen auf Anna Weber.")
        #expect(body(since: day(7), locale: german) == "Wartet seit 13 Tagen auf Anna Weber.")
        #expect(body(since: day(6), locale: german) == "Wartet seit 2 Wochen auf Anna Weber.")
        #expect(body(since: day(30, month: 10), locale: german) == "Wartet seit 3 Wochen auf Anna Weber.")
        // A mark dated after the follow-up day never reads as negative.
        #expect(body(since: day(25), locale: german) == "Wartet seit heute auf Anna Weber.")
        #expect(body(since: day(20), locale: english) == "Waiting for Anna Weber since today.")
        #expect(body(since: day(19), locale: english) == "Waiting for Anna Weber since yesterday.")
        #expect(body(since: day(6), locale: english) == "Waiting for Anna Weber for 2 weeks.")
    }
}
