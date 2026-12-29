import Foundation
import RemindersKit
import TagwerkCore

extension PlanningModel {
    // MARK: Lunch per day (design §13.15 L1)

    /// The lunch break of a day: a day's own value, else the setting; `nil` without a break.
    func lunch(on day: PlanDay) -> Range<Int>? {
        let value = marks.lunch(on: day) ?? (settings.lunchStartMinutes, settings.lunchDurationMinutes)
        return value.minutes > 0 ? value.startMinutes..<(value.startMinutes + value.minutes) : nil
    }

    /// Moves or resizes the break on this day only (snapped to 15 min, kept inside the day).
    func setLunch(startMinutes: Int, minutes: Int, on day: PlanDay) async {
        let range = clampedBlock(startMinutes: snapped(minutes: startMinutes), duration: snapped(minutes: minutes),
                                 dayLength: dayLength(day))
        marks.setLunch(startMinutes: range.lowerBound, minutes: range.count, on: day)
        await reload()
    }

    /// No break on this day.
    func removeLunch(on day: PlanDay) async {
        marks.setLunch(startMinutes: settings.lunchStartMinutes, minutes: 0, on: day)
        await reload()
    }

    /// "Widerrufen": back to the setting for this day.
    func resetLunch(on day: PlanDay) async {
        marks.clearLunch(on: day)
        await reload()
    }

    /// "Für alle Tage": the day's break becomes the setting.
    func applyLunchToAllDays(from day: PlanDay) async {
        if let value = marks.lunch(on: day) {
            settings.lunchStartMinutes = value.startMinutes
            settings.lunchDurationMinutes = value.minutes
            marks.clearLunch(on: day)
        }
        await reload()
    }

    /// The day has its own break that differs from the setting.
    func hasOwnLunch(on day: PlanDay) -> Bool { marks.lunch(on: day) != nil }

    // MARK: Free marks and merge suggestions (design §13.15 F1, M1)

    /// Marks events as "Frei" (`free`) or "Belegt" in Tagwerk only; `series` applies to all later occurrences.
    func setFree(_ events: [CalendarEvent], free: Bool, series: Bool) async {
        for event in events { marks.mark(event, isFree: free, series: series && event.isRecurring) }
        await reload()
    }

    /// Time the selection gives back to the capacity of its day (shown before "Auf Frei setzen"). Overlaps, events
    /// outside the working hours and events inside the lunch break free nothing; the trips of freed events go too, so
    /// the text matches the card afterwards.
    func freedMinutes(of events: [CalendarEvent], in plan: DayPlan) -> Int {
        let selected = busyIntervals(events: events, on: plan.day, calendar: calendar, excluding: Set(plan.links.keys))
        // A free event has no trip: the trips of the day are worked out again without the selected events.
        let chosen = Set(events.map(\.id))
        let remaining = (plan.events + plan.blocks).map { event -> CalendarEvent in
            var copy = event
            if chosen.contains(event.id) { copy.isBusy = false }
            return copy
        }.sorted { $0.start < $1.start }
        let travel = travelSegments(for: plan.day, events: remaining).map(\.range)
        return TagwerkCore.freedMinutes(plan.capacityInput, removing: selected, travelIntervals: travel)
    }

    /// Stored merge rules ("künftig immer"): title, calendar name and whether they merge or keep apart.
    func mergeRules() -> [(key: String, title: String, calendar: String, merges: Bool)] {
        marks.mergeDecisions().compactMap { decision in
            guard let title = decision.ruleTitle, let calendarID = decision.ruleCalendarID else { return nil }
            return (decision.key, title, calendarTitle(calendarID) ?? "Kalender", decision.isMerged)
        }
        .sorted { $0.title < $1.title }
    }

    func deleteMergeRule(key: String, undo: UndoCenter? = nil, onRestore: @escaping @MainActor () -> Void = {}) async {
        guard let decision = marks.mergeDecisions().first(where: { $0.key == key }) else { return }
        let copy = EventMergeDecision(key: key, placeholderEventID: decision.placeholderEventID, ruleTitle: decision.ruleTitle,
                                      ruleCalendarID: decision.ruleCalendarID, isMerged: decision.isMerged)
        marks.deleteMergeDecision(key: key)
        undo?.showDeletion(copy.ruleTitle ?? key) { [self] in
            marks.restoreDecision(copy)
            onRestore()
            Task { await self.reload() }
        }
        await reload()
    }

    /// Forgets every "Zusammenfassen / Getrennt lassen" decision, including "künftig immer" rules.
    func resetMergeDecisions() async {
        marks.clearMergeDecisions()
        await reload()
    }

    /// Per calendar over the next 7 days: whether Tagwerk reads it, how many events it has, how many the
    /// day views show and why the others are hidden (settings › "Kalender-Diagnose").
    func calendarDiagnostics() -> [CalendarDiagnostic] {
        let start = today.startDate(in: calendar)
        let interval = DateInterval(start: start, end: today.adding(days: 7, calendar: calendar).startDate(in: calendar))
        let all = calendarStore.events(in: interval, calendarIDs: nil)
        let readable = readableCalendarIDs()
        let read = all.filter { readable?.contains($0.calendarID) ?? true }
        let deadlineMarked = deadlineMarks.markedIDs(in: read)
        let (marked, _) = markedEvents(read, keeping: deadlineMarked)
        let markedIDs = Set(marked.map(\.id))
        let deadlineCalendars = Set(settings.deadlineCalendarIDs ?? [])
        let isAllDayDeadline = { (event: CalendarEvent) in
            event.isAllDay && (deadlineCalendars.contains(event.calendarID) || deadlineMarked.contains(event.id))
        }
        var shownIDs = Set<String>()
        var day = today
        while day < today.adding(days: 7, calendar: calendar) {
            let dayStart = day.startDate(in: calendar), dayEnd = day.adding(days: 1, calendar: calendar).startDate(in: calendar)
            let dayEvents = marked.filter { $0.end > dayStart && $0.start < dayEnd }
            let merged = dayEvents
            shownIDs.formUnion(merged.filter { !isAllDayDeadline($0) }.map(\.id))
            day = day.adding(days: 1, calendar: calendar)
        }
        return calendarStore.eventCalendars().map { info in
            let own = all.filter { $0.calendarID == info.id }
            let isRead = readable?.contains(info.id) ?? true
            let hiddenByPlaceholder = isRead ? own.filter { !markedIDs.contains($0.id) }.count : 0
            let shown = isRead ? own.filter { shownIDs.contains($0.id) }.count : 0
            let asDeadline = isRead ? own.filter(isAllDayDeadline).count : 0
            return CalendarDiagnostic(calendarID: info.id, title: info.title, kind: info.kind, isRead: isRead,
                                      isDeadlineCalendar: deadlineCalendars.contains(info.id), events: own.count, shown: shown,
                                      hiddenByMerge: isRead ? max(0, own.count - shown - asDeadline - hiddenByPlaceholder) : 0,
                                      hiddenByPlaceholderDecision: hiddenByPlaceholder, shownAsDeadline: asDeadline)
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    #if DEBUG
    /// Local and server identifiers of a few events of one calendar (Kalender-Diagnose, debug builds only).
    struct IdentifierSample: Equatable {
        struct Entry: Equatable, Identifiable {
            let id: String
            let externalID: String?
            let start: Date
        }

        let calendarID: String
        let calendarTitle: String
        let events: [Entry]
    }

    /// Up to five events per calendar over the next 14 days, for checking whether a subscription keeps its identifiers
    /// after a refresh (plan deadline-marking, Task 1). Titles stay out on purpose.
    func eventIdentifierSamples(limit: Int = 5) -> [IdentifierSample] {
        let interval = DateInterval(start: today.startDate(in: calendar),
                                    end: today.adding(days: 14, calendar: calendar).startDate(in: calendar))
        let events = calendarStore.events(in: interval, calendarIDs: nil)
        return calendarStore.eventCalendars().compactMap { info in
            let own = events.filter { $0.calendarID == info.id }.sorted { $0.start < $1.start }.prefix(limit)
            guard !own.isEmpty else { return nil }
            return IdentifierSample(calendarID: info.id, calendarTitle: info.title,
                                    events: own.map { IdentifierSample.Entry(id: $0.id, externalID: $0.externalID, start: $0.start) })
        }
    }
    #endif

    func decideMerge(_ suggestion: MergeSuggestion, merge: Bool, always: Bool) async {
        marks.decide(suggestion, merge: merge, always: always)
        await reload()
    }

    /// Applies Tagwerk's free marks and accepted merges; returns the undecided merge suggestions. Events in
    /// `keeping` (marked as deadlines) never take part in merging, so a deadline is never hidden.
    /// `recordsMerges: false` leaves the memory of the applied merges alone (events that exist in memory only).
    func markedEvents(_ raw: [CalendarEvent], keeping: Set<String> = [],
                              recordsMerges: Bool = true) -> ([CalendarEvent], [MergeSuggestion]) {
        let freeMarks = marks.allMarks()
        var events = raw.map { event in
            var event = event
            if let free = marks.isFree(event, marks: freeMarks) { event.isBusy = !free }
            return event
        }
        // Switching merging off ("Termine zusammenfassen") shows every event and asks nothing.
        guard settings.mergeDuplicateEvents else {
            if recordsMerges { appliedMerges = [:] }
            return (events, [])
        }
        let decisions = marks.mergeDecisions()
        var hidden = [String: MergeSuggestion]()
        var open: [MergeSuggestion] = []
        let deadlineCalendars = Set(settings.deadlineCalendarIDs ?? [])
        for suggestion in TagwerkCore.mergeSuggestions(events, excluding: deadlineCalendars, excludingEventIDs: keeping) {
            switch marks.decision(for: suggestion, in: decisions) {
            case true?: hidden[suggestion.placeholderID] = suggestion
            case false?: break
            case nil: open.append(suggestion)
            }
        }
        // The kept event names the calendars of its hidden copies ("2 Kalender").
        var merges: [String: [MergeSuggestion]] = [:]
        for suggestion in hidden.values { merges[suggestion.keptID, default: []].append(suggestion) }
        if recordsMerges { appliedMerges.merge(merges) { _, new in new } }
        events = events.filter { hidden[$0.id] == nil }.map { event in
            var event = event
            event.mergedCalendarIDs = (merges[event.id] ?? []).map(\.placeholderCalendarID)
            return event
        }
        return (events, open)
    }

    // MARK: Deadline marks and preparation (plan deadline-marking, DL2 + DV1 + DL3)

    /// From a deadline calendar or marked in Tagwerk.
    func isDeadlineEvent(_ event: CalendarEvent) -> Bool {
        deadlineEventIDs.contains(event.id) || isInDeadlineCalendar(event) || deadlineMarks.isMarked(event)
    }

    /// The deadline events (deadline calendars and marked) among `events`.
    func deadlineEventIDs(among events: [CalendarEvent]) -> Set<String> {
        deadlineIDs(in: events, marked: deadlineMarks.markedIDs(in: events))
    }

    func isInDeadlineCalendar(_ event: CalendarEvent) -> Bool {
        (settings.deadlineCalendarIDs ?? []).contains(event.calendarID)
    }

    func isMarkedDeadline(_ event: CalendarEvent) -> Bool { deadlineMarks.isMarked(event) }

    /// Marks an event as a deadline in Tagwerk only; `series` marks every occurrence of a recurring event.
    func markDeadline(_ event: CalendarEvent, series: Bool) async {
        deadlineMarks.mark(event, series: series && event.isRecurring)
        await deadlinesChanged()
    }

    /// Removes the mark of the event (or its series) and dissolves the preparation links to it.
    func unmarkDeadline(_ event: CalendarEvent, undo: UndoCenter? = nil,
                        onRestore: @escaping @MainActor () async -> Void = {}) async {
        let removed = deadlineMarks.unmark(event)
        offerMarkUndo(removed, undo: undo, onRestore: onRestore)
        await deadlinesChanged()
    }

    /// "Entfernen" on a mark whose event is gone.
    func removeOrphanedMark(_ orphan: OrphanedMark, undo: UndoCenter? = nil) async {
        let removed = deadlineMarks.unmark(key: orphan.eventKey)
        offerMarkUndo(removed, undo: undo)
        await deadlinesChanged()
    }

    func offerMarkUndo(_ removed: DeadlineMarkStore.RemovedMark?, undo: UndoCenter?,
                               onRestore: @escaping @MainActor () async -> Void = {}) {
        guard let removed, let undo else { return }
        var notice = UndoCenter.Notice(title: removed.mark.title) { [self] in
            deadlineMarks.restore(removed)
            Task {
                await self.deadlinesChanged()
                await onRestore()
            }
        }
        notice.caption = "Deadline-Markierung entfernt"
        notice.actionHint = "Markierung und Zuordnungen wiederherstellen"
        notice.symbol = "flag.slash"
        undo.show(notice)
    }

    /// "übernehmen": the mark moves to the suggested event.
    func adoptCandidate(_ orphan: OrphanedMark) async {
        guard let candidate = orphan.candidate else { return }
        deadlineMarks.adopt(orphan, candidate: candidate)
        await deadlinesChanged()
    }

    /// Events within 14 days around a vanished mark's date, to carry the mark from now on ("Termin zuordnen …").
    func reassignCandidates(for orphan: OrphanedMark) -> [CalendarEvent] {
        let margin = TimeInterval(eventReferenceTitleWindowDays * 86_400)
        let interval = DateInterval(start: max(now(), orphan.start.addingTimeInterval(-margin)),
                                    end: max(now(), orphan.start.addingTimeInterval(margin)))
        let calendars = readableCalendarIDs().map { $0.union([orphan.calendarID]) }
        return calendarStore.events(in: interval, calendarIDs: calendars).sorted { $0.start < $1.start }
    }

    /// Moves a vanished mark to an event the user picked.
    func reassignMark(_ orphan: OrphanedMark, to event: CalendarEvent) async {
        deadlineMarks.adopt(orphan, candidate: event)
        await deadlinesChanged()
    }

    /// Shows the day of `event` in "Tag" (a tap on a preparation row).
    func showDay(of event: CalendarEvent) {
        scope = .day
        jump(to: PlanDay(date: event.start, calendar: calendar))
    }

    /// The event is a deadline through a mark on its whole series.
    func isSeriesMark(_ event: CalendarEvent) -> Bool {
        deadlineMarks.mark(for: event)?.isSeries ?? false
    }

    /// Removing the mark asks first when it dissolves preparation links or covers a whole series (never silently).
    func needsUnmarkConfirmation(_ event: CalendarEvent) -> Bool {
        isSeriesMark(event) || preparationLinkCount(forDeadlineEvent: event) > 0
    }

    /// Preparation links that removing the mark of `event` would dissolve (asked before removing).
    func preparationLinkCount(forDeadlineEvent event: CalendarEvent) -> Int {
        deadlineMarks.linkCount(forMarkOf: event)
    }

    func deadlinesChanged() async {
        await reload()
        onDeadlinesChanged?()
    }

    /// The deadline an event is, for the event sheet ("⚑ Klausur Statistik · in 9 Tagen"); `nil` for other events.
    func importantDeadline(for event: CalendarEvent) -> ImportantDeadline? {
        let day = PlanDay(date: event.start, calendar: calendar)
        return importantDeadlines(tasks: [], events: [event], deadlineCalendarIDs: Set(settings.deadlineCalendarIDs ?? []),
                                  markedEventIDs: deadlineMarks.markedIDs(in: [event]), in: day...day, calendar: calendar).first
    }

    /// Events between now and the deadline that can be linked as preparation (the deadline event itself excluded).
    func preparationCandidates(for deadline: ImportantDeadline) -> [CalendarEvent] {
        let current = now(), end = deadlineMoment(deadline)
        guard end > current else { return [] }
        // Read-only (called from view bodies): no merge pass, which would write `appliedMerges`.
        let events = calendarStore.events(in: DateInterval(start: current, end: end), calendarIDs: readableCalendarIDs())
        var seen = Set<String>()
        return events.filter { $0.id != deadline.eventID && $0.end > current && $0.start < end && seen.insert($0.id).inserted }
            .sorted { $0.start < $1.start }
    }

    /// Linked preparation events of a deadline, earlier ones included, ordered by start.
    func preparationEvents(for deadline: ImportantDeadline) -> [CalendarEvent] {
        let links = deadlineMarks.links(forDeadline: deadline.preparationKey)
        guard let first = links.map(\.start).min() else { return [] }
        let start = min(first, now()), end = deadlineMoment(deadline)
        guard end > start else { return [] }
        let events = calendarStore.events(in: DateInterval(start: start, end: end), calendarIDs: preparationCalendarIDs())
        return deadlineMarks.linkedEvents(forDeadline: deadline.preparationKey, among: events)
    }

    /// Links `event` (or, with `series`, its occurrences until the deadline) as preparation; Tagwerk only.
    func linkPreparation(_ event: CalendarEvent, to deadline: ImportantDeadline, series: Bool) async {
        deadlineMarks.link(event, toDeadline: deadline.preparationKey, title: deadline.title, until: deadlineMoment(deadline),
                           series: series && event.isRecurring)
        await reload()
    }

    /// Dissolves the link that makes `event` part of the preparation for `deadline`.
    func unlinkPreparation(_ event: CalendarEvent, from deadline: ImportantDeadline, undo: UndoCenter? = nil,
                           onRestore: @escaping @MainActor () -> Void = {}) async {
        guard let link = deadlineMarks.link(for: event, deadlineKey: deadline.preparationKey) else { return }
        let copy = DeadlineEventLink(deadlineKey: link.deadlineKey, eventKey: link.eventKey, isSeries: link.isSeries,
                                     externalID: link.externalID, calendarID: link.calendarID, title: link.title, start: link.start,
                                     deadlineTitle: link.deadlineTitle, until: link.until, createdAt: link.createdAt)
        deadlineMarks.unlink(key: link.key)
        guard let undo else { await reload(); return }
        var notice = UndoCenter.Notice(title: event.title) { [self] in
            deadlineMarks.restoreLink(copy)
            Task {
                await self.reload()
                onRestore()
            }
        }
        notice.caption = "Zuordnung gelöst"
        notice.actionHint = "Zuordnung wiederherstellen"
        notice.symbol = "link.badge.minus"
        undo.show(notice)
        await reload()
    }

    /// Whether a series link (not only this occurrence) makes `event` preparation for `deadline`.
    func isSeriesPreparation(_ event: CalendarEvent, for deadline: ImportantDeadline) -> Bool {
        deadlineMarks.link(for: event, deadlineKey: deadline.preparationKey)?.isSeries ?? false
    }

    /// The deadline a shown event prepares for (the mark "→ Klausur Statistik · in 8 Tagen").
    func preparationTarget(forEventID id: String) -> PreparationTarget? { preparationTargets[id] }

    /// The deadline behind a preparation target, if it still lies within the next 120 days.
    func deadline(for target: PreparationTarget) -> ImportantDeadline? {
        let from = PlanDay(date: min(now(), target.until), calendar: calendar)
        return deadlines(in: from...from.adding(days: 120, calendar: calendar)).first { $0.preparationKey == target.deadlineKey }
    }

    /// Deadlines after `event` (within 120 days) it can be linked to as preparation ("Zu Deadline zuordnen …").
    func linkableDeadlines(for event: CalendarEvent) -> [ImportantDeadline] {
        let from = PlanDay(date: max(event.start, now()), calendar: calendar)
        return deadlines(in: from...from.adding(days: 120, calendar: calendar))
            .filter { $0.eventID != event.id && deadlineMoment($0) > event.start }
    }

    /// All important deadlines in `range`, including events from deadline calendars and marked events.
    func deadlines(in range: ClosedRange<PlanDay>) -> [ImportantDeadline] {
        let interval = DateInterval(start: range.lowerBound.startDate(in: calendar),
                                    end: range.upperBound.adding(days: 1, calendar: calendar).startDate(in: calendar))
        let deadlineCalendars = Set(settings.deadlineCalendarIDs ?? [])
        let calendars = deadlineCalendars.union(deadlineMarks.marks().map(\.calendarID))
        let events = calendars.isEmpty ? [] : calendarStore.events(in: interval, calendarIDs: calendars)
        return importantDeadlines(tasks: taskList.items.filter { !$0.isCompleted }, events: events,
                                  deadlineCalendarIDs: deadlineCalendars, markedEventIDs: deadlineMarks.markedIDs(in: events),
                                  in: range, calendar: calendar)
    }

    /// "Nein" on the keyword card: this event is not suggested again.
    func dismissDeadlineSuggestion(_ event: CalendarEvent) async {
        deadlineMarks.dismissSuggestion(event)
        await reload()
    }

}
