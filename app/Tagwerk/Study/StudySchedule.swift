import Foundation
import os
import RemindersKit
import TagwerkCore

/// Calendar reads are paged by year, but their plans, inputs and capacities coexist in memory.
struct StudyReadWindow {
    let range: ClosedRange<PlanDay>
    let excluded: Set<UUID>

    private static var availableMemory: Int {
        let bytes = os_proc_available_memory()
        #if targetEnvironment(simulator)
        // The simulator can lack a process limit. Reserve the rest of the host for other apps and simulators.
        if bytes == 0 { return Int(clamping: ProcessInfo.processInfo.physicalMemory / 16) }
        #endif
        return bytes
    }

    /// Estimate storage before expanding a date into daily records. Allow for array growth,
    /// variable-size contents and a concurrent refresh of the same snapshot.
    private static let bytesPerDay = (MemoryLayout<DayPlan>.stride + MemoryLayout<DeadlineDayInput>.stride
        + MemoryLayout<DeadlineCapacity>.stride + MemoryLayout<DeadlineCapacitySnapshot.Day>.stride
        + MemoryLayout<StudyPlan.Day>.stride) * 2 * 2 * 2

    static func supports(_ start: Date, calendar: Calendar) -> Bool {
        // Check the instant before asking Foundation to decompose a decoded floating-point value.
        start >= PlanDay(year: 1, month: 1, day: 1).startDate(in: calendar)
            && start < PlanDay(year: 10000, month: 1, day: 1).startDate(in: calendar)
    }

    init(archives: [StudyGoalArchive], today: PlanDay, calendar: Calendar,
         canReadCalendar: Bool = true, availableBytes: Int = availableMemory) throws {
        // The range includes today. Overlapping goals share the same daily records.
        let dayBudget = availableBytes / Self.bytesPerDay
        var last = today
        var omitted = Set<UUID>()
        for archive in archives {
            try Task.checkCancellation()
            let end: PlanDay
            switch archive.goal.exam {
            case .manual(let day):
                // Archives validate civil dates in UTC. A local date may have been skipped.
                guard PlanDay(date: day.startDate(in: calendar), calendar: calendar) == day else {
                    omitted.insert(archive.id)
                    continue
                }
                end = day
            case .event(let reference):
                guard Self.supports(reference.start, calendar: calendar) else {
                    omitted.insert(archive.id)
                    continue
                }
                // Without access the resolver will report an unconfirmed exam. It needs no extra days.
                guard canReadCalendar else { continue }
                let exam = PlanDay(date: reference.start, calendar: calendar)
                end = exam.adding(days: eventReferenceTitleWindowDays, calendar: calendar)
            }
            guard end.year <= 9999, end <= today || today.days(to: end, calendar: calendar) < dayBudget else {
                omitted.insert(archive.id)
                continue
            }
            last = max(last, end)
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
    private let scopes: Set<StudyGoalScope>
    private let cardSnapshot: StudyPlan.VisibleCards
    private let focusSessions: [String: (event: CalendarEvent, session: StudySession)]

    /// Access can change while the detail list is open, including after a note relocks.
    @MainActor
    func cardsAreCurrent(in planning: PlanningModel) -> Bool {
        guard !scopes.isEmpty else { return true }
        let current = try? planning.studyCandidates.visibleCards(for: scopes, settings: planning.settings)
        return current == cardSnapshot
    }

    /// Reuse the planner's local week boundaries. Every day belongs to exactly one slice,
    /// including partial weeks and weeks in which the local clock changes.
    var weeklyLoads: [(week: StudyPlan.Week, days: ArraySlice<StudyPlan.Day>)] {
        var start = plan.days.startIndex
        return plan.weeks.indices.map { index in
            let next = index + 1
            let end = next < plan.weeks.count
                ? plan.days[start...].firstIndex { $0.day >= plan.weeks[next].start } ?? plan.days.endIndex
                : plan.days.endIndex
            defer { start = end }
            return (plan.weeks[index], plan.days[start..<end])
        }
    }

    /// The immutable snapshot can be projected off the main actor in the caller's task.
    static func calculate(archives: [StudyGoalArchive], snapshot: DeadlineCapacitySnapshot,
                          excluded: Set<UUID>, visibleCards: StudyPlan.VisibleCards = [:]) async throws -> StudySchedule {
        try Task.checkCancellation()
        return try StudySchedule(archives: archives, snapshot: snapshot, excluded: excluded, visibleCards: visibleCards)
    }

    /// Capture this value at focus start. Rating the session later must use its original archive.
    func session(for event: CalendarEvent) -> StudySession? {
        guard hasCalendarAccess, let key = StudyBlock.key(of: event), let match = focusSessions[key],
              StudyBlock.sameOccurrence(event, match.event) else { return nil }
        return match.session
    }

    init(archives: [StudyGoalArchive], snapshot: DeadlineCapacitySnapshot, excluded: Set<UUID> = [],
         visibleCards: StudyPlan.VisibleCards = [:]) throws {
        let calendar = snapshot.calendar
        let first = snapshot.today
        today = first
        hasCalendarAccess = snapshot.hasCalendarAccess
        excludedGoalIDs = excluded
        scopes = Set(archives.flatMap { $0.goal.scopes ?? [] })
        cardSnapshot = visibleCards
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
        let capacities = snapshot.days.prefix { day in last.map { day.id <= $0 } ?? false }.map(\.capacity)
        tasks = try StudyTaskBudget(capacities: capacities, commitments: snapshot.studyCommitments(in: capacities))
        recurringOverflowMinutes = Int(clamping: capacities.reduce(Int128.zero) { $0 + Int128($1.recurringOverflowMinutes) })
        let bookings = snapshot.studyBookings(for: goals)
        let tomorrow = first.adding(days: 1, calendar: calendar).startDate(in: calendar)
        let todayInput = snapshot.days.first(where: { $0.id == first })?.input
        func remaining(_ event: CalendarEvent) -> Int {
            todayInput?.uncontestedMinutes(of: event, asOf: snapshot.asOf, calendar: calendar) ?? 0
        }
        plan = try StudyPlan(goals: goals, today: first, capacities: capacities, calendar: calendar,
                             taskBudget: tasks, bookedToday: bookings.units.mapValues(remaining), visibleCards: visibleCards,
                             bookedCardMinutes: bookings.cards.mapValues(remaining), resolveEvent: resolve)
        let originals = Dictionary(uniqueKeysWithValues: archives.map { ($0.id, $0) })
        // Focus needs the scheduled activity even if the person starts partway through the block.
        // Only the remaining portion above can count toward the net budget.
        var focus: [String: (CalendarEvent, StudySession)] = [:]
        for load in plan.goals where load.lastStudyDay != nil {
            guard let original = originals[load.goalID] else { continue }
            for unit in original.goal.units {
                guard let event = bookings.units[unit.id] else { continue }
                let duration = Int(min(tomorrow, event.end).timeIntervalSince(event.start) / 60)
                guard let allocation = StudyPlan.Allocation.booked(goalID: load.goalID, unit: unit, today: first,
                                                                   minutes: duration) else { continue }
                let session = StudySession(day: first, allocation: allocation, original: original)
                focus[session.id] = (event, session)
            }
        }
        booked = Set(snapshot.studyBlocks.compactMap(StudyBlock.key))
        sessions = plan.days.first(where: { $0.day == first })?.allocations.compactMap { allocation in
            guard let original = originals[allocation.goalID] else { return nil }
            return StudySession(day: first, allocation: allocation, original: original)
        } ?? []
        for session in sessions where session.allocation.activity == .cards {
            guard let event = bookings.cards[session.allocation.goalID] else { continue }
            focus[session.id] = (event, session)
        }
        focusSessions = focus
    }
}

private extension DeadlineCapacitySnapshot {
    /// A confirmed block is still only a reservation. Ignore elapsed time and ambiguous copies.
    func studyBookings(for goals: [StudyGoal]) -> (units: [UUID: CalendarEvent], cards: [UUID: CalendarEvent]) {
        let pending = studyBlocks.filter {
            !$0.isCancelled && !$0.isAllDay && $0.isBusy && $0.end > asOf
                && PlanDay(date: $0.start, calendar: calendar) == today
        }
        guard !pending.isEmpty else { return ([:], [:]) }
        let byKey = Dictionary(grouping: pending, by: { $0.url?.absoluteString })
        func unique(_ key: String) -> CalendarEvent? {
            guard let matches = byKey[key], matches.count == 1, let event = matches.first,
                  !pending.contains(where: { $0.id != event.id && $0.end > event.start && $0.start < event.end })
            else { return nil }
            return event
        }
        var units: [UUID: CalendarEvent] = [:]
        var cards: [UUID: CalendarEvent] = [:]
        for goal in goals {
            for unit in goal.units {
                units[unit.id] = unique(StudyBlock.key(day: today, goalID: goal.id, unitID: unit.id))
            }
            if goal.scopes?.isEmpty == false {
                cards[goal.id] = unique(StudyBlock.cardKey(day: today, goalID: goal.id))
            }
        }
        return (units, cards)
    }

    func studyCommitments(in capacities: [DeadlineCapacity]) throws -> [StudyTaskBudget.Commitment] {
        guard let last = capacities.last?.day else { return [] }
        let recurring = recurringTaskIDs
        return try tasks.compactMap { task in
            try Task.checkCancellation()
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
            try load().filter { $0.goal.hasStudyMaterial }.sorted { $0.id < $1.id }
        }
        try Task.checkCancellation()
        let values = try activeGoals()
        let revision = service.planning.pendingClearToken
        let access = service.planning.pageAccess
        let calendar = service.planning.calendar
        let now = service.planning.now()
        let first = PlanDay(date: now, calendar: calendar)
        let window = try StudyReadWindow(archives: values, today: first, calendar: calendar,
                                         canReadCalendar: access.calendarAccess == .fullAccess)
        let snapshot = try await service.snapshot(in: window.range, asOf: now, includeStudyEvents: true)
        let scopes = Set(values.flatMap { $0.goal.scopes ?? [] })
        let candidates = service.planning.studyCandidates
        let cards = try candidates.visibleCards(for: scopes, settings: settings)
        let schedule = try await StudySchedule.calculate(archives: values, snapshot: snapshot,
                                                         excluded: window.excluded, visibleCards: cards)
        try Task.checkCancellation()
        guard snapshot.today == first, service.planning.today == first, service.planning.calendar == calendar,
              service.planning.pendingClearToken == revision, service.planning.pageAccess == access,
              try activeGoals() == values, try candidates.visibleCards(for: scopes, settings: settings) == cards else {
            throw Failure.changed
        }
        return schedule
    }
}
