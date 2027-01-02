import Foundation
import RemindersKit
import TagwerkCore

extension StudyBlock {
    /// An edited event can keep its occurrence ID even when its study link changes.
    static func sameOccurrence(_ opened: CalendarEvent, _ current: CalendarEvent) -> Bool {
        guard let key = key(of: opened), key == Self.key(of: current) else { return false }
        return opened.id == current.id && opened.calendarID == current.calendarID
            && opened.version == current.version && opened.start == current.start && opened.end == current.end
            && opened.isBusy && current.isBusy && !opened.isAllDay && !current.isAllDay
    }
}

/// The calendar sheet captures a single allocation. Never infer a unit from the event title.
struct StudyBlockFocus: Equatable, Sendable {
    let event: CalendarEvent
    let session: StudySession

    private init(event: CalendarEvent, session: StudySession) {
        self.event = event
        self.session = session
    }

    @MainActor
    static func canOffer(_ event: CalendarEvent, in planning: PlanningModel) -> Bool {
        planning.settings.studyGoalsModuleEnabled && planning.calendarStore.calendarAccessState == .fullAccess
            && StudyBlock.key(of: event) != nil && event.isBusy && !event.isAllDay && event.end > planning.now()
            && PlanDay(date: event.start, calendar: planning.calendar) == planning.today
    }

    @MainActor
    static func resolve(_ event: CalendarEvent, using service: DeadlineCapacityService) async throws -> Self {
        let planning = service.planning
        guard canOffer(event, in: planning) else { throw StudyGoalStore.Failure.changed }
        let store = StudyGoalStore(context: planning.marks.modelContext, settings: planning.settings)
        let schedule = try await store.schedule(using: service)
        guard let session = schedule.session(for: event), event.end > planning.now() else {
            throw StudyGoalStore.Failure.changed
        }
        return Self(event: event, session: session)
    }

    /// Rebuild after the sheet has closed. A changed allocation requires a new selection.
    @MainActor
    func start(using service: DeadlineCapacityService, focus: FocusTimerModel) async {
        guard focus.canStartStudy else { return }
        let current = try? await Self.resolve(event, using: service)
        guard !Task.isCancelled, focus.canStartStudy else { return }
        guard current == self else {
            focus.studyStartFailed = true
            return
        }
        if let block = session.allocation.cards {
            // Only the canonical review queue can record answers for these IDs.
            if !service.planning.studyCandidates.openCardQueue(block.cardIDs, session.allocation.minutes) {
                focus.studyStartFailed = true
            }
            return
        }
        await focus.requestStudyFocus(goalID: session.allocation.goalID, unitID: session.allocation.unitID,
                                      original: session.original, booking: self)
    }

    /// The duration picker can stay open across calendar edits. After completion the block may
    /// have ended, but the original occurrence and access to its calendar must still be intact.
    @MainActor
    func validate(in planning: PlanningModel, requiresPending: Bool) throws {
        let calendar = planning.calendar
        let day = session.day
        guard !requiresPending || (planning.today == day && event.end > planning.now()),
              planning.calendarStore.calendarAccessState == .fullAccess else { throw StudyGoalStore.Failure.changed }
        let interval = DateInterval(start: day.startDate(in: calendar),
                                    end: day.adding(days: 1, calendar: calendar).startDate(in: calendar))
        let raw = planning.readEvents(in: interval, hypothetical: [])
        let (events, _) = planning.markedEvents(raw, keeping: planning.deadlineMarks.markedIDs(in: raw), recordsMerges: false)
        let key = session.id
        let candidates = events.filter { other in
            guard other.isBusy, !other.isAllDay, let otherKey = StudyBlock.key(of: other) else { return false }
            return otherKey == key || (other.start < event.end && other.end > event.start)
        }
        guard candidates.count == 1, let live = candidates.first, StudyBlock.sameOccurrence(event, live) else {
            throw StudyGoalStore.Failure.changed
        }
    }
}
