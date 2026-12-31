import Foundation
import Testing
@testable import TagwerkCore

struct NotificationPlanDecisionTests {
    let calendar = makeCalendar()
    let day = PlanDay(year: 2026, month: 11, day: 18)
    var now: Date { instant(2026, 11, 18, 8, 0, in: calendar) }

    @Test func oneNeutralNotificationPerDayInEitherLanguage() throws {
        let rules = NotificationRules(leadTimeMinutes: 120, includesDeadlineCalendars: false, taskSources: [])
        for (locale, body) in [("de_DE", "Eine Wiedervorlage ist fällig."), ("en_GB", "A review is due.")] {
            let notes = notificationPlan(tasks: [], deadlineEvents: [], decisionReviewDays: [day, day],
                                         rules: rules, now: now, calendar: calendar, locale: Locale(identifier: locale))
            #expect(notes.count == 1)
            let note = try #require(notes.first)
            #expect(note.id == "tagwerk.review.2026-11-18")
            #expect(PlannedNotification.isBudgeted(note.id))
            #expect(note.title == "Tagwerk")
            #expect(note.body == body)
            #expect(note.target == .decisionReviews)
            #expect(note.source == nil)
            #expect(note.fireDate == instant(2026, 11, 18, 9, 0, in: calendar))
        }
    }

    @Test func earliestWinsSharedBudgetAfterQuietHoursAndFocus() {
        let task = makeItem("Task", due: DueDate(year: 2026, month: 11, day: 19), source: .local)
        let noon = instant(2026, 11, 18, 12, 0, in: calendar)
        let tomorrow = day.adding(days: 1, calendar: calendar)
        var rules = NotificationRules(leadTimeMinutes: 120, includesDeadlineCalendars: true, limit: 1,
                                      quietHours: QuietHours(startMinutes: 8 * 60, endMinutes: 12 * 60),
                                      focusHold: FocusHold(from: now, until: instant(2026, 11, 18, 10, 0, in: calendar)))
        let result = notificationPlanResult(tasks: [task], deadlineEvents: [], decisionReviewDays: [day, day],
                                            rules: rules, now: now, calendar: calendar)
        #expect(result.notifications.map(\.fireDate) == [noon])
        #expect(result.notifications.first?.target == .decisionReviews)
        #expect(result.omittedCount == 1)
        rules.focusHold = FocusHold(from: now, until: tomorrow.startDate(in: calendar))
        let after = notificationPlanResult(tasks: [task], deadlineEvents: [], decisionReviewDays: [day],
                                           rules: rules, now: now, calendar: calendar)
        #expect(after.notifications.first?.target == .task(task.id))
        #expect(after.omittedCount == 0)
    }
}
