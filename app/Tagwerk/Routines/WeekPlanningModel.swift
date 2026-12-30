import Foundation
import Observation
import TagwerkCore

/// State of the guided weekly planning (#164): five steps, each of them optional. The sheet looks back on the reviewed
/// week (on Sunday the running week, else the previous one) and plans the week after it. Nothing here is sent anywhere;
/// the AI weekly plan is started by its own button in "Planen".
@MainActor
@Observable
final class WeekPlanningModel {
    /// A deadline event (deadline calendar or marked event) of the planned week.
    struct DeadlineEvent: Equatable, Identifiable {
        let title: String
        let day: PlanDay
        var id: String { "\(day.dayKey)|\(title)" }
    }

    let reviewedWeek: PlanDay
    let plannedWeek: PlanDay
    /// The weekly review, moved to the reviewed week: it carries the numbers and the reflection of that week.
    let weekReview: WeekReviewModel
    private(set) var step: WeekPlanningStep = .review
    private(set) var deadlineTasks: [TaskItem] = []
    private(set) var deadlineEvents: [DeadlineEvent] = []
    /// The reflection of the reviewed week is in `weekReview`. Before that, nothing is saved: a model that was never
    /// loaded holds an empty reflection and would overwrite the stored one of the week it starts on.
    private(set) var isLoaded = false

    let calendar: Calendar
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let tasks: () -> [TaskItem]
    @ObservationIgnored private let loadDeadlineEvents: (ClosedRange<PlanDay>) async -> [DeadlineEvent]

    init(weekReview: WeekReviewModel, calendar: Calendar = .tagwerk, now: @escaping () -> Date = Date.init,
         tasks: @escaping () -> [TaskItem], deadlineEvents: @escaping (ClosedRange<PlanDay>) async -> [DeadlineEvent]) {
        let today = PlanDay(date: now(), calendar: calendar)
        self.weekReview = weekReview
        self.calendar = calendar
        self.now = now
        self.tasks = tasks
        self.loadDeadlineEvents = deadlineEvents
        reviewedWeek = WeekPlanningRules.reviewedWeekStart(today: today, calendar: calendar)
        plannedWeek = WeekPlanningRules.plannedWeekStart(today: today, calendar: calendar)
    }

    // MARK: Steps

    var stepNumber: Int { step.rawValue + 1 }
    var stepCount: Int { WeekPlanningRules.steps.count }
    var isFirstStep: Bool { step == WeekPlanningRules.steps.first }
    var isLastStep: Bool { step == WeekPlanningRules.steps.last }

    /// "Überspringen": to the next step without saving what this step asked for. What was typed stays in the model and is saved
    /// when the sheet closes. On the last step nothing happens.
    func skip() {
        guard let index = WeekPlanningRules.steps.firstIndex(of: step), index + 1 < WeekPlanningRules.steps.count else { return }
        step = WeekPlanningRules.steps[index + 1]
    }

    /// The title of a step, shown large above its content.
    static func title(of step: WeekPlanningStep) -> String {
        switch step {
        case .review: String(localized: "Rückblick")
        case .reflection: String(localized: "Reflexion")
        case .deadlines: String(localized: "Fälligkeiten der neuen Woche")
        case .plan: String(localized: "Woche planen")
        case .habits: String(localized: "Neue Woche planen")
        }
    }

    var stepTitle: String { Self.title(of: step) }

    /// The title of the step after this one; `nil` on the last step.
    var nextStepTitle: String? {
        guard let index = WeekPlanningRules.steps.firstIndex(of: step), index + 1 < WeekPlanningRules.steps.count else { return nil }
        return Self.title(of: WeekPlanningRules.steps[index + 1])
    }

    /// To the next step; the reflection is saved first. On the last step nothing happens.
    func next() {
        saveReflection()
        guard let index = WeekPlanningRules.steps.firstIndex(of: step), index + 1 < WeekPlanningRules.steps.count else { return }
        step = WeekPlanningRules.steps[index + 1]
    }

    func back() {
        saveReflection()
        guard let index = WeekPlanningRules.steps.firstIndex(of: step), index > 0 else { return }
        step = WeekPlanningRules.steps[index - 1]
    }

    /// Saves the reflection of the reviewed week. Called when the sheet closes, with "Fertig" or by swiping it away.
    func close() {
        saveReflection()
    }

    private func saveReflection() {
        guard isLoaded else { return }
        weekReview.saveReflection()
    }

    // MARK: Loading

    /// The numbers and the reflection of the reviewed week, and the deadlines of the planned week.
    func load() async {
        await weekReview.go(toWeekOf: reviewedWeek)
        isLoaded = true
        await reloadDeadlines()
    }

    func reloadDeadlines() async {
        deadlineTasks = WeekPlanningRules.deadlineTasks(tasks(), plannedWeek: plannedWeek, calendar: calendar)
        let range = plannedWeek...plannedWeek.adding(days: 6, calendar: calendar)
        deadlineEvents = await loadDeadlineEvents(range).sorted { ($0.day, $0.title) < ($1.day, $1.title) }
    }

    struct Deadline {
        enum Status: Equatable {
            case overdue, overdueToday, upcoming
        }

        let title: String
        let day: PlanDay
        let time: Date?
        let isEvent: Bool
        let status: Status

        init(title: String, day: PlanDay, time: Date? = nil, isEvent: Bool, today: PlanDay, now: Date) {
            self.title = title
            self.day = day
            self.time = time
            self.isEvent = isEvent
            if day < today {
                status = .overdue
            } else if day == today, let time, time < now {
                status = .overdueToday
            } else {
                status = .upcoming
            }
        }
    }

    var deadlines: [Deadline] {
        let now = self.now()
        let today = PlanDay(date: now, calendar: calendar)
        let tasks = deadlineTasks.compactMap { task -> Deadline? in
            guard let due = task.due else { return nil }
            let time = due.hasTime ? due.startDate(in: calendar) : nil
            return Deadline(title: task.title, day: PlanDay(due), time: time, isEvent: false, today: today, now: now)
        }
        let events = deadlineEvents.map { Deadline(title: $0.title, day: $0.day, isEvent: true, today: today, now: now) }
        // The sort is stable: tasks with a time keep their chronological order from deadlineTasks.
        return (tasks + events).sorted { ($0.day, $0.time == nil ? 1 : 0) < ($1.day, $1.time == nil ? 1 : 0) }
    }

    /// Opens the calendar for the planned week.
    func openPlanWeek() {
        saveReflection()
        weekReview.planNextWeek()
    }
}
