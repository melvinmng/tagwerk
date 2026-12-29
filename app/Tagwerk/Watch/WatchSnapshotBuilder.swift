import Foundation
import TagwerkCore

/// Collects the data of the watch snapshot from the app's models. Notes, journal and every other private content stay
/// out: `WatchSnapshot` has no field for them.
@MainActor
enum WatchSnapshotBuilder {
    /// A background launch can read local progress before the task sources have answered.
    /// Never replace a missing plan with an empty list or present yesterday's plan as today's.
    static func make(environment: AppEnvironment, appliedActionIDs: [UUID], directory: URL?, now: Date = .now) -> WatchSnapshot? {
        guard environment.settings.setupCompleted else { return nil }
        if environment.taskList.allSourcesSettled {
            return build(environment: environment, appliedActionIDs: appliedActionIDs, now: now)
        }
        guard let cached = WatchSnapshot.load(from: directory),
              !cached.isStale(at: now, calendar: environment.planning.calendar) else { return nil }
        let habits = environment.habits
        habits.refreshLocal(notify: false)
        return cached.replacingToday(habits: rows(habits), habitCounter: habits.todayCounter,
                                     water: water(environment: environment, on: cached.day),
                                     appliedActionIDs: appliedActionIDs, createdAt: now)
    }

    /// The snapshot of the data the phone has now, without the check that every source has answered (the tests build it directly).
    static func build(environment: AppEnvironment, appliedActionIDs: [UUID], now: Date = .now) -> WatchSnapshot {
        let calendar = environment.planning.calendar
        let widget = environment.makeSnapshot(now: now)
        // makeSnapshot already refreshed the local habit facts for its counter.
        let today = PlanDay(date: now, calendar: calendar)
        let deadlineKeys = Set(environment.planning.days.filter { $0.day == today }.flatMap(\.deadlines).compactMap { $0.taskID?.key })
        return WatchSnapshot.make(widget: widget, tasks: environment.taskList.activeItems, habits: rows(environment.habits),
                                  water: water(environment: environment, on: today),
                                  deadlineTaskKeys: deadlineKeys, appliedActionIDs: appliedActionIDs, now: now, calendar: calendar)
    }

    private static func rows(_ habits: HabitsModel) -> [WatchHabit] {
        habits.rows(for: habits.today).map {
            WatchHabit(habit: $0.habit, done: $0.isFulfilled, isAutomatic: $0.isAutomatic)
        }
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
