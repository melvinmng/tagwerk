import Foundation
import TagwerkCore

/// Limit the synchronous per-day read without letting a distant imported date block nearer goals.
struct StudyReadWindow {
    let range: ClosedRange<PlanDay>
    let excluded: Set<UUID>

    init(archives: [StudyGoalArchive], today: PlanDay, calendar: Calendar) {
        let start = today.startDate(in: calendar)
        let end = calendar.date(byAdding: .year, value: 4, to: start) ?? start
        let limit = PlanDay(date: end, calendar: calendar).adding(days: -1, calendar: calendar)
        var last = today
        var omitted = Set<UUID>()
        for archive in archives {
            let exam: PlanDay
            let margin: Int
            switch archive.goal.exam {
            case .manual(let day):
                exam = day
                margin = 0
            case .event(let reference):
                exam = PlanDay(date: reference.start, calendar: calendar)
                margin = eventReferenceTitleWindowDays
            }
            guard exam <= limit else {
                omitted.insert(archive.id)
                continue
            }
            last = max(last, min(limit, exam.adding(days: margin, calendar: calendar)))
        }
        range = today...last
        excluded = omitted
    }
}

/// One read for the entire collection. Only the local study screen needs the unit names.
struct StudySchedule {
    let today: PlanDay
    let hasCalendarAccess: Bool
    let excludedGoalIDs: Set<UUID>
    let plan: StudyPlan
    let tasks: StudyTaskBudget
    let recurringOverflowMinutes: Int
    let sessions: [StudySession]
    let booked: Set<String>
    private let focusSessions: [String: (event: CalendarEvent, session: StudySession)]

    /// Capture this value at focus start. Rating the session later must use its original archive.
    func session(for event: CalendarEvent) -> StudySession? {
        guard hasCalendarAccess, let key = StudyBlock.key(of: event), let match = focusSessions[key],
              match.event.id == event.id, match.event.start == event.start, match.event.end == event.end else { return nil }
        return match.session
    }

    init(archives: [StudyGoalArchive], snapshot: DeadlineCapacitySnapshot, excluded: Set<UUID> = []) throws {
        let calendar = snapshot.calendar
        let first = snapshot.today
        today = first
        hasCalendarAccess = snapshot.hasCalendarAccess
        excludedGoalIDs = excluded
        let goals = archives.filter { !excluded.contains($0.id) }.map(\.goal)
        let occurrences = snapshot.deadlineOccurrences
        let calendars = Set(occurrences.map(\.calendarID))
        let end = (snapshot.days.last?.id ?? first).adding(days: 1, calendar: calendar)
        let window = DateInterval(start: first.startDate(in: calendar), end: end.startDate(in: calendar))
        func resolve(_ reference: EventReference) -> EventReferenceMatch {
            guard snapshot.hasCalendarAccess else { return .unknown }
            return resolveEventReference(reference, in: occurrences, readCalendarIDs: calendars, window: window)
        }

        let last = try StudyPlan.lastStudyDay(for: goals, today: first, calendar: calendar, resolveEvent: resolve)
        let days = snapshot.days.filter { day in last.map { day.id <= $0 } ?? false }
        let capacities = days.map(\.capacity)
        tasks = try StudyTaskBudget(capacities: capacities, commitments: snapshot.studyCommitments(in: capacities))
        recurringOverflowMinutes = Int(clamping: capacities.reduce(Int128.zero) { $0 + Int128($1.recurringOverflowMinutes) })
        let bookings = snapshot.studyBookings(for: goals)
        let tomorrow = first.adding(days: 1, calendar: calendar).startDate(in: calendar)
        let todayInput = days.first(where: { $0.id == first })?.input
        let remaining = bookings.mapValues { event in
            todayInput?.uncontestedMinutes(of: event, asOf: snapshot.asOf, calendar: calendar) ?? 0
        }
        plan = try StudyPlan(goals: goals, today: first, capacities: capacities, calendar: calendar,
                             taskBudget: tasks, bookedToday: remaining, resolveEvent: resolve)
        let originals = Dictionary(uniqueKeysWithValues: archives.map { ($0.id, $0) })
        // Focus needs the scheduled activity even if the person starts partway through the block.
        // Only the remaining portion above can count toward the net budget.
        var focus: [String: (CalendarEvent, StudySession)] = [:]
        for load in plan.goals where load.lastStudyDay != nil {
            guard let original = originals[load.goalID] else { continue }
            for unit in original.goal.units {
                guard let event = bookings[unit.id] else { continue }
                let duration = Int(min(tomorrow, event.end).timeIntervalSince(event.start) / 60)
                guard let allocation = StudyPlan.Allocation.booked(goalID: load.goalID, unit: unit, today: first,
                                                                   minutes: duration) else { continue }
                let session = StudySession(day: first, allocation: allocation, original: original)
                focus[session.id] = (event, session)
            }
        }
        focusSessions = focus
        booked = Set(snapshot.studyBlocks.compactMap(StudyBlock.key))
        sessions = plan.days.first(where: { $0.day == first })?.allocations.compactMap { allocation in
            guard let original = originals[allocation.goalID] else { return nil }
            return StudySession(day: first, allocation: allocation, original: original)
        } ?? []
    }
}

private extension DeadlineCapacitySnapshot {
    /// A confirmed block is still only a reservation. Ignore elapsed time and ambiguous copies.
    func studyBookings(for goals: [StudyGoal]) -> [UUID: CalendarEvent] {
        let pending = studyBlocks.filter {
            !$0.isCancelled && !$0.isAllDay && $0.isBusy && $0.end > asOf
                && PlanDay(date: $0.start, calendar: calendar) == today
        }
        guard !pending.isEmpty else { return [:] }
        let byKey = Dictionary(grouping: pending, by: { $0.url?.absoluteString })
        var result: [UUID: CalendarEvent] = [:]
        for goal in goals {
            for unit in goal.units {
                let key = StudyBlock.key(day: today, goalID: goal.id, unitID: unit.id)
                guard let matches = byKey[key], matches.count == 1, let event = matches.first,
                      !pending.contains(where: { $0.id != event.id && $0.end > event.start && $0.start < event.end })
                else { continue }
                result[unit.id] = event
            }
        }
        return result
    }

    func studyCommitments(in capacities: [DeadlineCapacity]) -> [StudyTaskBudget.Commitment] {
        guard let last = capacities.last?.day else { return [] }
        let recurring = recurringTaskIDs
        return tasks.compactMap { task in
            guard !task.isCompleted, task.recurrence == nil, !recurring.contains(task.id) else { return nil }
            let due = deadline(for: task)
            let assigned = assignments[task.id].flatMap { $0 >= today ? $0 : nil }
            guard let target = [assigned, due.map(PlanDay.init)].compactMap({ $0 }).min(), target <= last else { return nil }
            var cutoff: Int?
            if let due, PlanDay(due) == target, let hour = due.hour {
                cutoff = target.elapsedMinutes(forWallMinutes: hour * 60 + (due.minute ?? 0), calendar: calendar)
            }
            var credited = workedMinutes[task.id] ?? 0
            var later = 0
            for day in capacities {
                let total = day.creditedMinutes(for: task.id)
                if day.day > target {
                    later += total
                } else if day.day == target, let cutoff {
                    let before = day.creditedMinutes(for: task.id, before: cutoff)
                    credited += before
                    later += total - before
                } else {
                    credited += total
                }
            }
            let effort = PlanningEffort(estimateMinutes: task.estimateMinutes.flatMap { $0 > 0 ? $0 : nil },
                                        expectedMinutes: expectedMinutes[task.id.key], blockedMinutes: credited)
            return .init(id: task.id, target: target, earliest: task.earliestStartDay, cutoff: cutoff,
                         remainingMinutes: effort.remainingMinutes, laterCreditMinutes: later)
        }
    }
}

extension StudyGoalStore {
    func schedule(using service: DeadlineCapacityService) async throws -> StudySchedule {
        func activeGoals() throws -> [StudyGoalArchive] {
            try load().filter { !$0.goal.units.isEmpty }.sorted { $0.id < $1.id }
        }
        let values = try activeGoals()
        let calendar = service.planning.calendar
        let now = service.planning.now()
        let first = PlanDay(date: now, calendar: calendar)
        let window = StudyReadWindow(archives: values, today: first, calendar: calendar)
        let snapshot = try await service.snapshot(in: window.range, asOf: now, includeStudyEvents: true)
        try Task.checkCancellation()
        guard snapshot.today == first, service.planning.today == first,
              try activeGoals() == values else {
            throw Failure.changed
        }
        return try StudySchedule(archives: values, snapshot: snapshot, excluded: window.excluded)
    }
}
