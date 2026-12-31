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
        var time: Date?
        var eventID: String?
        var id: String { eventID ?? "\(day.dayKey)|\(title)" }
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

    private(set) var overview: WeekCapacityOverview?
    private(set) var capacityFailed = false
    private(set) var isAssigning = false
    var assignmentError: String?
    @ObservationIgnored private var loadVersion = 0
    @ObservationIgnored private let capacityService: DeadlineCapacityService?

    init(weekReview: WeekReviewModel, calendar: Calendar = .tagwerk, now: @escaping () -> Date = Date.init,
         tasks: @escaping () -> [TaskItem] = { [] }, deadlineEvents: @escaping (ClosedRange<PlanDay>) async -> [DeadlineEvent] = { _ in [] },
         capacityService: DeadlineCapacityService? = nil, resumeWeek: PlanDay? = nil) {
        let today = PlanDay(date: now(), calendar: calendar)
        self.weekReview = weekReview
        self.calendar = calendar
        self.now = now
        self.tasks = tasks
        self.loadDeadlineEvents = deadlineEvents
        self.capacityService = capacityService
        plannedWeek = resumeWeek ?? WeekPlanningRules.plannedWeekStart(today: today, calendar: calendar)
        reviewedWeek = plannedWeek.adding(days: -7, calendar: calendar)
        if resumeWeek != nil { step = .plan }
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
        loadVersion += 1
        let version = loadVersion
        if let capacityService {
            let loaded: WeekCapacityOverview
            do {
                loaded = try await capacityService.weekOverview(start: plannedWeek)
            } catch {
                guard version == loadVersion else { return }
                capacityFailed = true
                overview = nil
                deadlineTasks = WeekPlanningRules.deadlineTasks(capacityService.planning.taskList.items,
                                                               plannedWeek: plannedWeek, calendar: calendar)
                deadlineEvents = []
                return
            }
            guard version == loadVersion else { return }
            capacityFailed = false
            overview = loaded
            deadlineTasks = loaded.deadlines
            deadlineEvents = loaded.days.flatMap(\.events).map {
                DeadlineEvent(title: $0.title, day: $0.day, time: $0.time, eventID: $0.eventID)
            }
            return
        }
        deadlineTasks = WeekPlanningRules.deadlineTasks(tasks(), plannedWeek: plannedWeek, calendar: calendar)
        let range = plannedWeek...plannedWeek.adding(days: 6, calendar: calendar)
        deadlineEvents = await loadDeadlineEvents(range).sorted { ($0.day, $0.title) < ($1.day, $1.title) }
    }

    @discardableResult
    func assign(_ task: TaskItem, to day: PlanDay) async -> Bool {
        guard let capacityService, !isAssigning, let row = overview?.row(for: task.id),
              row.task == task, row.choices.contains(day) else { return false }
        isAssigning = true
        assignmentError = nil
        defer { isAssigning = false }
        let errorMessage: String?
        do {
            let saved = try await capacityService.assign(task, to: day, week: plannedWeek, replacing: row.assigned)
            errorMessage = saved ? nil : String(localized: "Die Planung hat sich geändert. Prüfe die Aufgabe und ihre Zeitblöcke.")
        } catch {
            errorMessage = String(localized: "Die Zuordnung konnte nicht gesichert werden. Versuche es erneut.")
        }
        await reloadDeadlines()
        assignmentError = errorMessage
        return errorMessage == nil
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
        let events = deadlineEvents.map { Deadline(title: $0.title, day: $0.day, time: $0.time, isEvent: true, today: today, now: now) }
        return (tasks + events).sorted { ($0.day, $0.time ?? .distantFuture) < ($1.day, $1.time ?? .distantFuture) }
    }

    /// Opens the calendar for the planned week.
    func openPlanWeek() {
        saveReflection()
        weekReview.planNextWeek()
    }
}
