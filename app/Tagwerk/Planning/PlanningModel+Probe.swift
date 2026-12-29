import Foundation
import RemindersKit
import TagwerkCore

/// How the travel time of a draft event was treated in a probe (design TP-E7a: only known ways are counted).
enum ProbeTravelNote: Equatable {
    /// The way is in the memory of known ways; its time is counted.
    case known(minutes: Int)
    /// The way is not known (or only estimated for lack of a network): no travel time is counted.
    case unknown
    /// The person gave the time by hand.
    case manual(minutes: Int)
    /// The person switched the travel time of the draft off.
    case none
    /// "Fahrzeit berücksichtigen" is off, or the draft has no physical place: there is nothing to say about travel.
    case off
}

/// The result of running the day plans of a probe: without and with the draft.
struct ProbeDays {
    /// The plans of `coverage.range` without the draft: what the planning views show.
    var beforePlans: [DayPlan]
    /// The plans of the same days with the draft as a stored event would be seen.
    var afterPlans: [DayPlan]
    var before: [ProbeDay]
    var after: [ProbeDay]
    var context: ProbeContext
    var travel: ProbeTravelNote
}

/// The pipeline side of the event probe (strand S2): the draft as an event in memory, the day plans without and with it,
/// and the mapping to the types of `EventProbe.swift`. Everything here reads; nothing is stored, nothing is fetched from
/// Apple Maps and nothing that is shown changes.
extension PlanningModel {
    /// The ID prefix of an event that exists in memory only (assumption A1): it parses as no occurrence of a series and
    /// matches no stored mark, link or travel decision.
    static let probeEventIDPrefix = "tagwerk-probe:"

    /// The days a draft needs (design section 6, cases A to C).
    func probeCoverage(for draft: EventDraft) -> ProbeCoverage {
        let first = PlanDay(date: draft.start, calendar: calendar)
        // An end at midnight belongs to the day before; an event without length stays on its day.
        let last = PlanDay(date: max(draft.start, draft.end.addingTimeInterval(-1)), calendar: calendar)
        return TagwerkCore.probeCoverage(today: today, firstDay: first, lastDay: max(first, last), calendar: calendar)
    }

    /// The event a draft would become; it lives in memory only (assumption A1).
    func probeEvent(for draft: EventDraft, id: String) -> CalendarEvent {
        var event = CalendarEvent(id: id, externalID: nil, calendarID: draft.calendarID, title: draft.title, start: draft.start,
                                  end: draft.end, isAllDay: draft.isAllDay, url: draft.url, isBusy: true, version: "probe")
        event.notes = draft.notes
        event.location = draft.location
        event.alarms = draft.alarms ?? []
        return event
    }

    /// The day plans of `coverage.range` without and with `event`, mapped for `probeImpact`. With `reusing` (the plans
    /// without the draft of an earlier run over the same days) they are not computed again. The plans with the draft are
    /// computed for the days the event touches and one neighbour on each side only; every other day is the one without
    /// it (assumption A11, held by the tests of AK6). `travelOverride` is a decision about the travel time of the draft
    /// that exists in memory only. Reads only; changes nothing that is shown.
    func probeDays(coverage: ProbeCoverage, adding event: CalendarEvent, travelOverride: TravelOverride?,
                   reusing before: [DayPlan]? = nil) async -> ProbeDays {
        let range = coverage.range
        let dayList = probeDayList(range)
        var reused: [DayPlan] = []
        if let before {
            // Plans of an earlier run over other days are cut to these days; days they lack are computed.
            reused = await probeWidenedPlans(before, to: range).filter { range.contains($0.day) }
        }
        let beforePlans: [DayPlan]
        if reused.map(\.day) == dayList {
            beforePlans = reused
        } else {
            beforePlans = await dayPlans(in: range)
        }
        let touched = probeTouchedRange(of: event, within: range)
        func plansAfter(_ override: TravelOverride?) async -> [DayPlan] {
            guard let touched else { return beforePlans }
            let part = await dayPlans(in: touched, hypothetical: [event], extraTravelOverrides: override.map { [$0] } ?? [])
            let byDay = Dictionary(part.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
            return beforePlans.map { byDay[$0.day] ?? $0 }
        }
        // Keep the user's choice for switching back to a timed draft, but never apply it to an all-day event.
        let effectiveOverride = event.isAllDay ? nil : travelOverride
        var afterPlans = await plansAfter(effectiveOverride)
        let estimate = probeTravelNote(for: event, override: effectiveOverride, in: afterPlans)
        var travel = estimate.note
        if estimate.isEstimated {
            // An estimate made for lack of a network is no known way: count no travel time for the draft (TP-E7a).
            afterPlans = await plansAfter(TravelOverride(eventKey: event.id, seriesFrom: nil, mode: .none))
            travel = .unknown
        }

        let open = taskList.items.filter { !$0.isCompleted }
        let interval = DateInterval(start: range.lowerBound.startDate(in: calendar),
                                    end: range.upperBound.adding(days: 1, calendar: calendar).startDate(in: calendar))
        let links = resolvedTaskLinks(in: interval, open: open, hypothetical: [event])
        let deadlines = afterPlans.flatMap(\.deadlines)
        let anchors = deadlineAnchors(for: deadlines) { links[$0] }
        let nowMinutes = minutes(now(), from: today.startDate(in: calendar))
        let earliestWorkDay = isTodayOver ? (nextPlanDay ?? today) : today
        let planInput = makePlanInput(
            scope: .week, days: [], tasks: taskList.items, assignments: [:], anchors: anchors, today: today,
            nowMinutes: nowMinutes, timeZoneID: calendar.timeZone.identifier, defaultTaskMinutes: settings.defaultTaskMinutes,
            only: Set(open.map(\.id)), blockedMinutes: blockedMinutesByTask, earliestWorkDay: earliestWorkDay, calendar: calendar)
        let tasks = Dictionary(open.map { ($0.id.key, $0) }, uniquingKeysWith: { first, _ in first })
        let limits = probeLimits(planInput.tasks, tasks: tasks, anchors: anchors, deadlines: deadlines, links: links)
        let demands = probeDemands(planInput.tasks, tasks: tasks, limits: limits, beforePlans: beforePlans)
        let context = ProbeContext(today: today, nowMinutes: nowMinutes, earliestWorkDay: earliestWorkDay, deadlines: deadlines,
                                   demands: demands, coverage: coverage, calendar: calendar)
        return ProbeDays(beforePlans: beforePlans, afterPlans: afterPlans,
                         before: beforePlans.compactMap { probeDay($0, draft: nil, limits: limits) },
                         after: afterPlans.compactMap { probeDay($0, draft: event, limits: limits) },
                         context: context, travel: travel)
    }

    /// `plans` (consecutive days without the draft) widened to cover `range`: the days before and after them that `range` needs
    /// are computed, the plans of the given days stay as they are (assumption A11: a day's plan does not depend on the range it
    /// was computed in). Used when the plans of one run are reused for another period, as the search for alternatives does.
    func probeWidenedPlans(_ plans: [DayPlan], to range: ClosedRange<PlanDay>) async -> [DayPlan] {
        guard let first = plans.first?.day, let last = plans.last?.day else { return await dayPlans(in: range) }
        var result = plans
        if range.lowerBound < first {
            let dayBefore = first.adding(days: -1, calendar: calendar)
            result = await dayPlans(in: range.lowerBound...dayBefore) + result
        }
        if range.upperBound > last {
            let dayAfter = last.adding(days: 1, calendar: calendar)
            result += await dayPlans(in: dayAfter...range.upperBound)
        }
        return result
    }

    // MARK: Days

    private func probeDayList(_ range: ClosedRange<PlanDay>) -> [PlanDay] {
        var result: [PlanDay] = []
        var day = range.lowerBound
        while day <= range.upperBound {
            result.append(day)
            day = day.adding(days: 1, calendar: calendar)
        }
        return result
    }

    /// The days of `range` that the event touches, with one neighbour on each side; `nil` when it touches none.
    private func probeTouchedRange(of event: CalendarEvent, within range: ClosedRange<PlanDay>) -> ClosedRange<PlanDay>? {
        let first = PlanDay(date: event.start, calendar: calendar).adding(days: -1, calendar: calendar)
        let last = PlanDay(date: max(event.start, event.end.addingTimeInterval(-1)), calendar: calendar)
            .adding(days: 1, calendar: calendar)
        let lower = max(first, range.lowerBound), upper = min(last, range.upperBound)
        return lower <= upper ? lower...upper : nil
    }

    // MARK: Travel

    /// What the plans with the draft say about its travel time. `isEstimated` is set when the plans counted an estimate
    /// (made for lack of a network) for the draft's own trips; that is no known way.
    private func probeTravelNote(for event: CalendarEvent, override: TravelOverride?,
                                 in plans: [DayPlan]) -> (note: ProbeTravelNote, isEstimated: Bool) {
        guard settings.travelTimeEnabled else { return (.off, false) }
        switch override?.mode ?? .automatic {
        case .none:
            return (.none, false)
        case .fixed(let minutes):
            return (.manual(minutes: TravelOverrideRules.clampedFixedMinutes(minutes)), false)
        case .automatic:
            break
        }
        guard !event.isAllDay, event.location.map(TravelRules.isPhysicalLocation) == true else { return (.off, false) }
        let own = plans.flatMap(\.travel).filter { $0.eventID == event.id }
        if own.contains(where: { $0.source == .provisional }) { return (.unknown, true) }
        guard let trip = own.first(where: { $0.direction == .toEvent }) ?? own.first else { return (.unknown, false) }
        return (.known(minutes: trip.minutes), false)
    }

    // MARK: Mapping

    /// The earlier of due date and anchor of a task, and the deadline that limit belongs to (assumption A8).
    private struct ProbeLimit {
        var limit: DueDate?
        var deadlineID: String?
    }

    private func probeLimits(_ items: [PlanInputTask], tasks: [String: TaskItem], anchors: [TaskID: DueDate],
                             deadlines: [ImportantDeadline], links: [String: TaskID]) -> [String: ProbeLimit] {
        var result: [String: ProbeLimit] = [:]
        for item in items {
            let limit = earlierLimit(item.due, item.anchor)
            guard let task = tasks[item.id] else {
                result[item.id] = ProbeLimit(limit: limit, deadlineID: nil)
                continue
            }
            result[item.id] = ProbeLimit(limit: limit, deadlineID: probeDeadlineID(of: task, limit: limit, anchors: anchors,
                                                                                   deadlines: deadlines, links: links))
        }
        return result
    }

    /// The deadline a task belongs to, in this order: the deadline of the task itself, the deadline event its anchor comes
    /// from, the deadline of its epic, the deadline at the same moment as its limit. `nil` when none of them lies in the
    /// days of the probe.
    private func probeDeadlineID(of task: TaskItem, limit: DueDate?, anchors: [TaskID: DueDate], deadlines: [ImportantDeadline],
                                 links: [String: TaskID]) -> String? {
        if let own = deadlines.first(where: { $0.taskID == task.id }) { return own.id }
        if anchors[task.id] != nil {
            let events = deadlines.filter { deadline in
                (deadline.kind == .deadlineCalendar || deadline.kind == .markedEvent)
                    && deadline.eventID.flatMap { links[$0] } == task.id
            }
            let earliest = events.min { lhs, rhs in
                (lhs.day, lhs.time ?? lhs.day.startDate(in: calendar)) < (rhs.day, rhs.time ?? rhs.day.startDate(in: calendar))
            }
            if let earliest { return earliest.id }
        }
        if let epic = task.epic, epic.isEpic {
            let key = TaskID(source: task.id.source, rawValue: epic.id).epicPreparationKey
            if let match = deadlines.first(where: { $0.kind == .epic && $0.preparationKey == key }) { return match.id }
        }
        if let limit {
            let day = PlanDay(limit)
            let moment = limit.hasTime ? limit.startDate(in: calendar) : nil
            return deadlines.first { $0.day == day && $0.time == moment }?.id
        }
        return nil
    }

    /// Open effort that has to be done before a limit: open, not repeating tasks that count as important for the planner
    /// (assumption A7). The effort is net of the time blocks that are already planned for the task, because the probe adds
    /// the minutes of a block the draft displaces back on top of it; a block counted in both places would count twice.
    /// Blocks of Tagwerk come from `blockedMinutesByTask` (the effort the planner reads). Appointments that are linked
    /// to the task by title or by hand are time blocks in the plan, but the planner's effort does not know them; their
    /// minutes inside the days of the probe are taken from the plans. A task without an estimate counts with the default
    /// duration, less the same blocks.
    private func probeDemands(_ items: [PlanInputTask], tasks: [String: TaskItem], limits: [String: ProbeLimit],
                              beforePlans: [DayPlan]) -> [ProbeDemand] {
        var linkedAppointments: [String: Int] = [:]
        for plan in beforePlans {
            for event in plan.blocks {
                guard let taskID = plan.links[event.id] else { continue }
                let isTagwerkBlock = event.url.flatMap(TaskLinkURL.parse) == taskID && event.calendarID == settings.planCalendarID
                if isTagwerkBlock { continue }
                linkedAppointments[taskID.key, default: 0] += probeRange(of: event, on: plan.day)?.count ?? 0
            }
        }
        var result: [ProbeDemand] = []
        for item in items where item.important {
            guard let task = tasks[item.id], !recurringTaskIDs.contains(task.id),
                  let limit = limits[item.id]?.limit else { continue }
            let planned = (blockedMinutesByTask[task.id] ?? 0) + (linkedAppointments[item.id] ?? 0)
            let open = max(0, (item.minutes ?? settings.defaultTaskMinutes) - planned)
            guard open > 0 else { continue }
            result.append(ProbeDemand(taskKey: item.id, title: item.title, minutes: open, limit: limit,
                                      deadlineID: limits[item.id]?.deadlineID))
        }
        return result
    }

    /// The minutes of `event` that lie on `day`, counted in elapsed minutes from the start of the day.
    private func probeRange(of event: CalendarEvent, on day: PlanDay) -> Range<Int>? {
        let start = day.startDate(in: calendar)
        let end = day.adding(days: 1, calendar: calendar).startDate(in: calendar)
        let from = max(0, minutes(event.start, from: start))
        let to = min(minutes(end, from: start), minutes(event.end, from: start))
        return from < to ? from..<to : nil
    }

    /// One day of a plan as `probeImpact` reads it. `draft` is the event of the draft: it is not part of the events or
    /// blocks but the placement of the day. `nil` for a day without an input for the planner.
    private func probeDay(_ plan: DayPlan, draft: CalendarEvent?, limits: [String: ProbeLimit]) -> ProbeDay? {
        guard let input = plan.planInput else { return nil }
        let probeID = draft?.id
        let blocks = plan.blocks.compactMap { event -> ProbeBlock? in
            guard event.id != probeID, let taskID = plan.links[event.id], let range = probeRange(of: event, on: plan.day) else { return nil }
            let info = limits[taskID.key]
            return ProbeBlock(id: event.id, taskKey: taskID.key, title: event.title, range: range, limit: info?.limit,
                              deadlineID: info?.deadlineID)
        }
        // The events that count as busy and are no time blocks: the set the capacity is made of (without the copies of
        // linked events, whose time is counted as the task's).
        let copies = copiesOfLinked(plan.events + plan.blocks, links: plan.links)
        let events = plan.events.compactMap { event -> ProbeEvent? in
            guard event.id != probeID, event.isBusy, !event.isAllDay, !copies.contains(event.id),
                  let range = probeRange(of: event, on: plan.day) else { return nil }
            return ProbeEvent(id: event.id, title: event.title, range: range)
        }
        let untimed = (plan.assigned + plan.openToday).compactMap { task -> ProbeUntimedTask? in
            guard let minutes = input.countedTaskMinutes[task.id.key] else { return nil }
            return ProbeUntimedTask(taskKey: task.id.key, title: task.title, minutes: minutes,
                                    usesDefaultDuration: task.estimateMinutes == nil)
        }
        return ProbeDay(day: plan.day, capacityInput: plan.capacityInput, planInput: input, blocks: blocks, events: events,
                        untimed: untimed, draft: draft.flatMap { probePlacement(of: $0, in: plan, input: input) })
    }

    /// Where the draft sits on the day after the pipeline ran; `nil` when the day does not hold it (it does not reach the
    /// day, or it was hidden as the copy of another event).
    private func probePlacement(of draft: CalendarEvent, in plan: DayPlan, input: PlanInputDay) -> ProbePlacement? {
        let isDeadline = Set(settings.deadlineCalendarIDs ?? []).contains(draft.calendarID)
        let trips = plan.travel.filter { $0.eventID == draft.id }.map(\.range)
        if let event = (plan.events + plan.blocks).first(where: { $0.id == draft.id }) {
            return ProbePlacement(range: event.isAllDay ? nil : probeRange(of: event, on: plan.day), travel: trips,
                                  isAllDay: event.isAllDay, linkedTaskKey: plan.links[draft.id]?.key, isDeadline: isDeadline)
        }
        // An all-day event with the title of a task is neither an event nor a block of the plan, but the planner sees it.
        let reachesDay = draft.start < plan.day.adding(days: 1, calendar: calendar).startDate(in: calendar)
            && draft.end > plan.day.startDate(in: calendar)
        if draft.isAllDay, reachesDay,
           input.events.contains(where: { $0.allDay && $0.linkedToTask && $0.title == draft.title }) {
            return ProbePlacement(range: nil, travel: [], isAllDay: true, linkedTaskKey: nil, isDeadline: isDeadline)
        }
        return nil
    }
}
