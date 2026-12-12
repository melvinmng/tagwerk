import Foundation
import TagwerkCore

/// Collects the data of the watch snapshot from the app's models. Notes, journal and every other private content stay
/// out: `WatchSnapshot` has no field for them.
@MainActor
enum WatchSnapshotBuilder {
    /// `nil` while nothing reliable can be said: setup is not done or the tasks are not loaded (a background start).
    /// The phone then sends nothing, and the watch keeps showing its last snapshot.
    static func make(environment: AppEnvironment, appliedActionIDs: [UUID], now: Date = .now) -> WatchSnapshot? {
        guard environment.settings.setupCompleted, environment.taskList.allSourcesSettled else { return nil }
        return build(environment: environment, appliedActionIDs: appliedActionIDs, now: now)
    }

    /// The snapshot of the data the phone has now, without the check that every source has answered (the tests build it directly).
    static func build(environment: AppEnvironment, appliedActionIDs: [UUID], now: Date = .now) -> WatchSnapshot {
        let calendar = environment.planning.calendar
        let widget = environment.makeSnapshot(now: now)
        let habits = environment.habits
        habits.refreshLocal(notify: false)
        let habitRows = habits.rows(for: habits.today).map {
            WatchHabit(habit: $0.habit, done: $0.isFulfilled, isAutomatic: $0.isAutomatic)
        }
        let today = PlanDay(date: now, calendar: calendar)
        let deadlineKeys = Set(environment.planning.days.filter { $0.day == today }.flatMap(\.deadlines).compactMap { $0.taskID?.key })
        return WatchSnapshot.make(widget: widget, tasks: environment.taskList.activeItems, habits: habitRows,
                                  water: water(environment: environment, on: today),
                                  deadlineTaskKeys: deadlineKeys, appliedActionIDs: appliedActionIDs, now: now, calendar: calendar)
    }

    /// Today's water straight from the stores (correct after midnight and without a loaded capture tab). Amount and goal come from
    /// the same figures as the widget (`DayBudgets`: the plan of the day, other apps' water when the user counts it), so the
    /// watch never shows a different number than the phone.
    private static func water(environment: AppEnvironment, on day: PlanDay) -> WatchWater {
        let figures = environment.budgets.figures(on: day)
        return WatchWater(milliliters: figures.totals.waterMilliliters, goalMilliliters: figures.plan.waterMilliliters,
                          showsInComplication: environment.settings.widgetShowsNutrition)
    }
}
