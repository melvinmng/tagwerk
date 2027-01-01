import Foundation
import HealthBridge
import Observation
import TagwerkCore

/// State of the weekly review (phase 4 design §5.6, mockup R1a, ST1). Reads Health workouts only when access was asked
/// before and steps only after the step sheet; nothing here reaches an AI feature or the network.
@MainActor
@Observable
final class WeekReviewModel {
    private(set) var weekStart: PlanDay
    private(set) var review: WeekReview?
    /// The "Schritte" section appears only after the step sheet was shown.
    private(set) var showsSteps = false
    private(set) var stepsReadFailed = false
    private(set) var workoutsReadFailed = false
    /// Phase 7: the habits active in the shown week and the written reflection (empty without a routine store).
    private(set) var habitSummaries: [HabitWeekSummary] = []
    var reflection = WeekReflection() {
        didSet {
            if reflection == savedReflection { lastSaveFailed = false }
        }
    }
    private var savedReflection = WeekReflection()
    private var loadedReflectionWeekStart: PlanDay?
    private(set) var reflectionLoadFailed = false
    private var lastSaveFailed = false
    var canEditReflection: Bool { loadedReflectionWeekStart == weekStart && routineStore != nil }
    var hasUnsavedReflection: Bool { canEditReflection && reflection != savedReflection }
    var reflectionSaveFailed: Bool { lastSaveFailed && hasUnsavedReflection }
    /// Whether the GitHub issues closed in the shown week are part of "Erledigt" (D6): the local numbers show first.
    private(set) var gitHub: RemoteClosed = .notConnected
    private(set) var jira: RemoteClosed = .notConnected
    @ObservationIgnored private var reloadID = 0
    /// The weight figures of a week and the target weight that held then.
    struct WeekWeight: Equatable {
        var weekStart: PlanDay
        var figures: WeightTrend.WeekFigures
        var targetKg: Double?
    }
    private var loadedWeight: WeekWeight?
    /// Age of a plan already in effect during the selected week. A fallback has no start date to display.
    private(set) var goalAge: GoalAge?
    /// The weight of the shown week; `nil` without a weight store and until Health answered. Figures of another week than the one
    /// on screen are never returned, so a page change does not flash the figures of the week that was left.
    var weekWeight: WeekWeight? { loadedWeight?.weekStart == review?.weekStart ? loadedWeight : nil }
    private let sleepReview: SleepWeekReview?
    private var showsSleep: Bool { settings.alarmModuleEnabled != false && settings.captureModuleEnabled != false }
    var weekSleep: SleepWeekReview? {
        guard showsSleep, sleepReview?.weekStart == weekStart.startDate(in: calendar) else { return nil }
        return sleepReview
    }
    var isWeekEmpty: Bool {
        (review?.isEmpty ?? false) && (weekWeight?.figures.measurementCount ?? 0) == 0 && weekSleep?.figures?.isEmpty != false
    }

    func refreshSleep() async {
        guard showsSleep, let sleepReview else { return }
        let start = weekStart.startDate(in: calendar)
        let end = weekStart.adding(days: 7, calendar: calendar).startDate(in: calendar)
        await sleepReview.load(in: DateInterval(start: start, end: end), calendar: calendar, now: now())
    }

    func clearSleepHealth() { sleepReview?.clearHealth() }

    private let store: IntakeStore
    private let health: any HealthStoring
    let settings: AppSettings
    /// Goal plan, Health values and budget of each day (shared with "Erfassen", "Planen" and the widget).
    private let budgets: DayBudgets
    /// Own and, once the body group was asked, other apps' weights; `nil` leaves the weight out of the review.
    private let weights: WeightStore?
    let calendar: Calendar
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let completedReminders: (DateInterval) async -> [Date]
    @ObservationIgnored private let completedLocalTasks: (DateInterval) -> [Date]
    @ObservationIgnored private let habits: HabitsModel?
    @ObservationIgnored private let routineStore: RoutineStore?
    @ObservationIgnored private let openPlanWeek: ((PlanDay) -> Void)?
    /// Closing moments of the issues assigned to the user that count as completed within an interval; `nil` while GitHub
    /// is not connected.
    @ObservationIgnored private let jiraClosedDates: (@MainActor (DateInterval) async throws -> [Date])?
    @ObservationIgnored private let closedIssueDates: (@MainActor (DateInterval) async throws -> [Date])?

    init(store: IntakeStore, health: any HealthStoring, settings: AppSettings, budgets: DayBudgets? = nil,
         calendar: Calendar = .tagwerk, now: @escaping () -> Date = Date.init, weights: WeightStore? = nil,
         sleep: SleepSession? = nil,
         completedReminders: @escaping (DateInterval) async -> [Date],
         completedLocalTasks: @escaping (DateInterval) -> [Date],
         habits: HabitsModel? = nil, routineStore: RoutineStore? = nil, openPlanWeek: ((PlanDay) -> Void)? = nil,
         closedIssueDates: (@MainActor (DateInterval) async throws -> [Date])? = nil,
         jiraClosedDates: (@MainActor (DateInterval) async throws -> [Date])? = nil) {
        self.jiraClosedDates = jiraClosedDates
        self.closedIssueDates = closedIssueDates
        self.weights = weights
        self.sleepReview = sleep.map { SleepWeekReview(session: $0) }
        self.habits = habits
        self.routineStore = routineStore
        self.openPlanWeek = openPlanWeek
        self.store = store
        self.health = health
        self.settings = settings
        self.budgets = budgets ?? DayBudgets(intake: store, goals: nil, dayHealth: nil, health: health, settings: settings,
                                             calendar: calendar, now: now)
        self.calendar = calendar
        self.now = now
        self.completedReminders = completedReminders
        self.completedLocalTasks = completedLocalTasks
        self.weekStart = PlanDay(date: IntakeRules.weekStart(containing: now(), calendar: calendar), calendar: calendar)
    }

    var today: PlanDay { PlanDay(date: now(), calendar: calendar) }
    var currentWeekStart: PlanDay { PlanDay(date: IntakeRules.weekStart(containing: now(), calendar: calendar), calendar: calendar) }
    /// Only back in time (design §9.8).
    var canGoForward: Bool { weekStart < currentWeekStart }
    var title: String { WeekReview.title(weekStart: weekStart, calendar: calendar) }

    func goBack() async {
        guard saveReflection() else { return }
        weekStart = weekStart.adding(days: -7, calendar: calendar)
        await reload()
    }

    func goForward() async {
        guard canGoForward else { return }
        guard saveReflection() else { return }
        weekStart = weekStart.adding(days: 7, calendar: calendar)
        await reload()
    }

    /// Jumps to the week containing a chosen day; later weeks show the current week (only back in time).
    func go(toWeekOf target: PlanDay) async {
        guard saveReflection() else { return }
        let start = PlanDay(date: IntakeRules.weekStart(containing: target.startDate(in: calendar), calendar: calendar),
                            calendar: calendar)
        weekStart = min(start, currentWeekStart)
        await reload()
    }

    private func loadReflectionSynchronously(for week: PlanDay) {
        guard !hasUnsavedReflection else { return }
        lastSaveFailed = false
        do {
            savedReflection = try routineStore?.loadReflection(weekStart: week) ?? WeekReflection()
            loadedReflectionWeekStart = week
            reflectionLoadFailed = false
        } catch {
            savedReflection = WeekReflection()
            loadedReflectionWeekStart = nil
            reflectionLoadFailed = true
        }
        reflection = savedReflection
    }

    func retryReflection() {
        if reflectionLoadFailed {
            loadReflectionSynchronously(for: weekStart)
        } else {
            saveReflection()
        }
    }

    func discardReflection() {
        reflection = savedReflection
        lastSaveFailed = false
    }

    private func loadHabitSummaries(for week: PlanDay) {
        if let habits {
            habitSummaries = HabitRules.weekSummaries(habits.habits, weekStart: week, today: today, facts: habits.facts, calendar: calendar)
        }
    }

    /// Writes the reflection of the shown week.
    @discardableResult
    func saveReflection() -> Bool {
        guard hasUnsavedReflection else { return true }
        guard routineStore?.saveReflection(reflection, weekStart: weekStart, at: now()) == true else {
            lastSaveFailed = true
            return false
        }
        savedReflection = reflection
        lastSaveFailed = false
        return true
    }

    /// "Woche planen": opens "Planen" in the week view of the following week.
    @discardableResult
    func planNextWeek() -> Bool {
        guard saveReflection() else { return false }
        openPlanWeek?(weekStart.adding(days: 7, calendar: calendar))
        return true
    }

    func retryHealthReads(for week: PlanDay) async {
        guard week == weekStart, stepsReadFailed || workoutsReadFailed else { return }
        await reload(keepingReflection: true)
    }

    func reload() async {
        await reload(keepingReflection: false)
    }

    private func reload(keepingReflection: Bool) async {
        let requested = weekStart
        reloadID &+= 1
        let currentReloadID = reloadID
        if review?.weekStart != requested {
            stepsReadFailed = false
            workoutsReadFailed = false
        }
        // A retry can precede the editor's debounced save.
        if !keepingReflection { loadReflectionSynchronously(for: requested) }
        let start = requested.startDate(in: calendar)
        let interval = DateInterval(start: start, end: requested.adding(days: 7, calendar: calendar).startDate(in: calendar))
        let days = (0..<7).map { requested.adding(days: $0, calendar: calendar) }
        let meals = store.meals(in: interval)
        let drinks = store.drinks(in: interval)
        var workouts = store.workouts(in: interval)
        var failedWorkouts = false
        if await health.access().wasAsked {
            guard currentReloadID == reloadID, !Task.isCancelled, weekStart == requested else { return }
            do {
                let foreign = try await health.foreignWorkouts(in: interval)
                workouts += foreign.map { workout in
                    WorkoutValue(id: workout.id.uuidString, activity: workout.activity ?? .other, start: workout.start,
                                 minutes: max(0, Int(workout.end.timeIntervalSince(workout.start) / 60)),
                                 kilocalories: workout.kilocalories, sourceName: workout.sourceName, isOwn: false)
                }
            } catch {
                failedWorkouts = true
            }
        }
        guard currentReloadID == reloadID, !Task.isCancelled, weekStart == requested else { return }
        let stepsAsked = await health.stepsAccess() == .asked
        guard currentReloadID == reloadID, !Task.isCancelled, weekStart == requested else { return }
        var steps: [PlanDay: Int] = [:]
        var failedSteps = false
        if stepsAsked {
            do {
                let sums = try await health.dailySteps(in: interval, calendar: calendar)
                for sum in sums { steps[PlanDay(date: sum.start, calendar: calendar)] = sum.count }
            } catch {
                failedSteps = true
            }
        }
        guard currentReloadID == reloadID, !Task.isCancelled, weekStart == requested else { return }
        // Active energy and other apps' nutrition of the week go into the store; each day then reads its own figures from there, so a
        // past day keeps the plan that held on it and the Health values it had.
        await budgets.refreshHealth(in: interval)
        guard currentReloadID == reloadID, !Task.isCancelled, weekStart == requested else { return }
        let completed = await completedReminders(interval) + completedLocalTasks(interval)
        // A later navigation already moved on.
        guard currentReloadID == reloadID, !Task.isCancelled, weekStart == requested else { return }
        let mealsByDay = Dictionary(grouping: meals) { PlanDay(date: $0.date, calendar: calendar) }
        let drinksByDay = Dictionary(grouping: drinks) { PlanDay(date: $0.date, calendar: calendar) }
        var totals: [PlanDay: IntakeTotals] = [:], dayBudgets: [PlanDay: EnergyBudget] = [:], plans: [PlanDay: GoalPlan] = [:]
        for day in days {
            let own = IntakeRules.dayIntake(meals: mealsByDay[day] ?? [], drinks: drinksByDay[day] ?? [])
            let figures = budgets.figures(on: day, own: own)
            totals[day] = figures.totals
            dayBudgets[day] = figures.budget
            plans[day] = figures.plan
        }
        // The week's goals are those of its last day up to today: the training and protein goal of the plan that holds now.
        let goalDay = min(requested.adding(days: 6, calendar: calendar), today)
        let goalPlan = plans[goalDay] ?? budgets.plan(on: goalDay)
        let goals = WeekReview.Goals(kcal: goalPlan.kcal, waterMilliliters: goalPlan.waterMilliliters,
                                     workoutMinutesPerWeek: goalPlan.workoutMinutesPerWeek, stepsPerDay: goalPlan.stepsPerDay,
                                     proteinGrams: goalPlan.proteinGrams, fiberGrams: goalPlan.fiberGrams,
                                     sugarLimitGrams: goalPlan.sugarLimitGrams)
        // The budget uses the earliest plan for dates before it started. Its start date would be in the future here.
        if let plan = budgets.storedPlan(on: goalDay), plan.validFrom <= goalDay {
            goalAge = GoalAge.make(validFrom: plan.validFrom, on: goalDay, calendar: calendar)
        } else {
            goalAge = nil
        }
        stepsReadFailed = failedSteps
        workoutsReadFailed = failedWorkouts
        showsSteps = stepsAsked
        loadHabitSummaries(for: requested)
        /// `completedDates` are the completions of reminders, local tasks and (once they arrived) closed GitHub issues.
        func makeReview(completedDates: [Date]) -> WeekReview {
            WeekReview.make(weekStart: requested, now: now(), meals: meals, drinks: drinks, workouts: workouts,
                            steps: steps, completedDates: completedDates, goals: goals, totals: totals, budgets: dayBudgets,
                            plans: plans, calendar: calendar)
        }
        review = makeReview(completedDates: completed)
        await refreshSleep()
        guard currentReloadID == reloadID, !Task.isCancelled, weekStart == requested else { return }
        // The weight comes after the local numbers: Health may answer late, and the review should not wait for it.
        if let weights {
            // The mean, the mean of the week before and the trend's earlier mean reach back 34 days from the reference day.
            let reference = min(requested.adding(days: 6, calendar: calendar), today)
            let first = reference.adding(days: -(WeightTrend.trendSpanDays + WeightTrend.averageDays), calendar: calendar)
            let end = reference.adding(days: 1, calendar: calendar)
            let dayValues = await weights.dayValues(in: DateInterval(start: first.startDate(in: calendar), end: end.startDate(in: calendar)))
            guard currentReloadID == reloadID, !Task.isCancelled, weekStart == requested else { return }
            let figures = WeightTrend.weekFigures(dayValues, weekStart: requested, today: today, targetKg: goalPlan.targetWeightKg,
                                                  calendar: calendar)
            loadedWeight = WeekWeight(weekStart: requested, figures: figures, targetKg: goalPlan.targetWeightKg)
        }
        gitHub = closedIssueDates == nil ? .notConnected : .loading
        jira = jiraClosedDates == nil ? .notConnected : .loading
        let sources = [(\WeekReviewModel.gitHub, closedIssueDates), (\WeekReviewModel.jira, jiraClosedDates)]
        var all = completed
        for (key, load) in sources {
            guard let load else { continue }
            do {
                let closed = try await load(interval)
                guard currentReloadID == reloadID, !Task.isCancelled, weekStart == requested else { return }
                all += closed
                review = makeReview(completedDates: all)
                self[keyPath: key] = .counted(closed.count)
            } catch {
                guard currentReloadID == reloadID, !Task.isCancelled, weekStart == requested else { return }
                self[keyPath: key] = .unavailable
            }
        }
    }

    /// The footer under "Erledigt".
    static func completedFooter(_ state: RemoteClosed) -> String {
        switch state {
        case .notConnected: String(localized: "Erinnerungen und lokale Aufgaben")
        case .loading: String(localized: "Erinnerungen und lokale Aufgaben. GitHub wird geladen …")
        case .counted: String(localized: "Erinnerungen, lokale Aufgaben und geschlossene GitHub-Issues")
        case .unavailable: String(localized: "Erinnerungen und lokale Aufgaben. GitHub ist gerade nicht erreichbar.")
        }
    }
}
