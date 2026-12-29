import Foundation
import TagwerkCore

extension AppEnvironment {
    // MARK: Widget snapshot (phase 4 design §4.1)

    /// The snapshot for today and the next two days; reads EventKit and SwiftData, never the network.
    func makeSnapshot(now: Date = .now) -> WidgetSnapshot {
        let today = PlanDay(date: now, calendar: planning.calendar)
        return WidgetSnapshot.make(createdAt: now, days: planning.snapshotInput(from: today, days: 3),
                                   todayIntake: snapshotIntake(on: today),
                                   todayHabits: snapshotHabits(existing: snapshotWriter.current(), now: now),
                                   unplanned: planning.snapshotUnplanned(today: today),
                                   showsNutrition: settings.widgetShowsNutrition, calendar: planning.calendar)
    }

    /// Today's habit counter. While Health values are not current (a cold start, a background run, a failed read) a
    /// counter calculated without them could be lower than the real one; then the last written counter of the same day
    /// is kept when it is higher (design §10: "last known values").
    private func snapshotHabits(existing: WidgetSnapshot?, now: Date) -> SnapshotHabits? {
        habits.refreshLocal(notify: false)
        let calendar = planning.calendar
        guard habits.today == PlanDay(date: now, calendar: calendar), let counter = habits.todayCounter else { return nil }
        if !habits.hasCurrentHealthFacts, let old = existing?.habits(at: now, calendar: calendar), old.total == counter.total {
            return SnapshotHabits(done: max(old.done, counter.done), total: counter.total)
        }
        return counter
    }

    /// The day's figures straight from the stores: correct after midnight and on a background launch without a reload. The budget
    /// comes from the same place as the head of "Erfassen" (`DayBudgets`), so the widget shows the same number. Steps come from the
    /// last Health read of the capture model and only while they belong to today; like calories and water they stay out of the
    /// file when the nutrition switch is off.
    private func snapshotIntake(on day: PlanDay) -> SnapshotIntake? {
        guard settings.widgetShowsNutrition else { return nil }
        let figures = budgets.figures(on: day)
        let steps = day == capture.today ? capture.todaySteps : nil
        return SnapshotIntake(kcal: figures.totals.kcal, hasEstimate: figures.totals.hasEstimate, goalKcal: figures.plan.kcal,
                              waterMilliliters: figures.totals.waterMilliliters, goalWaterMilliliters: figures.plan.waterMilliliters,
                              steps: steps, goalSteps: figures.plan.stepsPerDay, creditedKcal: figures.budget.credited)
    }

    /// Writes the snapshot. The plan part is only written from loaded task sources; otherwise (Siri in the
    /// background, a refresh that ran out of time) only today's intake of the existing file is replaced.
    func writeSnapshot(now: Date = .now) {
        guard settings.setupCompleted else {
            snapshotWriter.write(WidgetSnapshot(createdAt: now, days: []))
            return
        }
        if taskList.allSourcesSettled {
            snapshotWriter.write(makeSnapshot(now: now))
        } else if let existing = snapshotWriter.current() {
            let today = PlanDay(date: now, calendar: planning.calendar)
            snapshotWriter.write(existing.replacingToday(intake: snapshotIntake(on: today),
                                                         habits: snapshotHabits(existing: existing, now: now),
                                                         on: today, createdAt: now))
        }
    }

    /// Writes the snapshot one second after the last change (several changes arrive together).
    func scheduleSnapshot() {
        pendingSnapshot?.cancel()
        pendingSnapshot = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.writeSnapshot()
        }
    }

    /// The habits active today, as names and symbols only, for the configuration dialog of the habit control (#167).
    func writeControlHabits() {
        guard let controlState else { return }
        let today = habits.today
        controlState.writeHabits(habits.habits.filter { HabitRules.isActive($0, on: today, today: today) }
            .map { ControlHabit(id: $0.id, name: $0.name, symbol: $0.symbol) })
    }

    /// Keeps the advice widget in line with the main switch of the daily advice: stores it in the App Group at the start and
    /// after every change, and reloads the widget only when the stored value changed. The widget needs nothing else from the app.
    func startAdviceWidgetSync() {
        guard adviceSwitchUpdates == nil else { return }
        advice.syncWidgetSwitch()
        let changes = Observations { @MainActor [weak self] () -> Bool in
            self?.settings.adviceEnabled ?? true
        }
        adviceSwitchUpdates = Task { [weak self] in
            for await _ in changes { self?.advice.syncWidgetSwitch() }
        }
    }

    /// Rewrites the snapshot whenever the plan, tasks, today's intake or the widget-relevant settings change.
    func startSnapshotUpdates() {
        guard snapshotUpdates == nil else { return }
        capture.onTodayChanged = { [weak self] in
            self?.habits.refreshLocal()
            self?.scheduleSnapshot()
        }
        habits.onChanged = { [weak self] in self?.scheduleSnapshot() }
        habits.onListChanged = { [weak self] in
            TagwerkShortcuts.updateAppShortcutParameters()
            self?.writeControlHabits()
        }
        writeControlHabits()
        // Refreshes the speakable article names once at start; later changes are reported by the hook that
        // `TagwerkApp` installs at launch (it must also exist when an intent launches the app in the background).
        TagwerkShortcuts.updateAppShortcutParameters()
        let changes = Observations { @MainActor [weak self] () -> Int in
            guard let self else { return 0 }
            var hasher = Hasher()
            for day in planning.days {
                for event in day.events + day.blocks {
                    hasher.combine(event.id)
                    hasher.combine(event.title)
                    hasher.combine(event.start)
                    hasher.combine(event.end)
                }
                hasher.combine(day.deadlines)
            }
            hasher.combine(taskList.items)
            // A waiting mark makes a task rest or return, which changes the counts of the widgets and the watch.
            hasher.combine(taskList.waitingMarks)
            // Planning, moving back to the drawer or leaving a task on a past day changes the widget "Ungeplant"
            // without touching the events above.
            hasher.combine(planning.unplanned.map(\.id))
            hasher.combine(taskList.sourceStates.mapValues { String(describing: $0) })
            hasher.combine(settings.setupCompleted)
            hasher.combine(settings.widgetShowsNutrition)
            hasher.combine(settings.goalKilocalories)
            hasher.combine(settings.goalWaterMilliliters)
            // The budget follows the plan, the Health values of today and the switches; a change there rewrites the file.
            hasher.combine(capture.todayFigures)
            hasher.combine(settings.selectedCalendarIDs)
            hasher.combine(settings.planCalendarID)
            hasher.combine(settings.deadlineCalendarIDs)
            hasher.combine(capture.todayIntake)
            hasher.combine(capture.todaySteps)
            hasher.combine(settings.goalStepsPerDay)
            hasher.combine(habits.todayCounter)
            return hasher.finalize()
        }
        snapshotUpdates = Task { [weak self] in
            var last: Int?
            for await value in changes where value != last {
                last = value
                self?.scheduleSnapshot()
            }
        }
    }
}
