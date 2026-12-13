import Foundation
import Observation
import OSLog
import RemindersKit
import TagwerkCore

/// What the probe of one draft found (design section 7.2).
struct ProbeResult: Equatable {
    var impact: ProbeImpact
    /// The plans with the draft of the days the draft touches, for the timeline.
    var draftDays: [DayPlan]
    var travel: ProbeTravelNote
    var alternatives: ProbeAlternativesState
    var computedAt: Date
    /// The whole draft lies before today: nothing is computed, the sheet shows a note only.
    var isEntirelyInThePast = false
}

/// The alternatives of a probe; they are searched from strand S4 on.
enum ProbeAlternativesState: Equatable {
    case notSearched
    case searching
    case found([ProbeAlternative], rejected: [ProbeAlternative], canExtend: Bool)
    case none(rejected: [ProbeAlternative], canExtend: Bool)
}

struct ProbeAlternative: Equatable, Identifiable {
    var candidate: ProbeCandidate
    var impact: ProbeImpact
    var start: Date
    var end: Date
    var id: ProbeCandidate { candidate }
}

/// The model behind the sheet "Terminprobe": the input of a draft, the computation of its consequences and the guarded
/// step that writes the event. Until `confirmAccept()` has written, nothing is stored anywhere: the draft is an event in
/// memory only, the computation reads, and a discarded probe leaves no trace (design A2, AK1, AK3).
@MainActor @Observable
final class EventProbeModel {
    enum Reason: Equatable {
        /// The calendar is not readable in full (`.writeOnly` counts, because the probe has to read).
        case noCalendarAccess(AccessState)
    }

    enum Phase: Equatable {
        /// The input is incomplete.
        case editing
        case computing
        case preview(ProbeResult)
        /// The confirmation step is open.
        case confirming(ProbeResult)
        case writing
        /// The write failed; the input and the result stay.
        case failed(message: String, ProbeResult)
        /// The event is in the calendar (the sheet closes; the capsule offers "Rückgängig").
        case accepted(CalendarEvent)
        case unavailable(Reason)
    }

    /// How the travel time of the draft is treated. Not `TravelChoice`: that name is taken in TagwerkCore.
    enum TravelInput: Equatable {
        /// The way is looked up in the memory of known ways; an unknown way counts no travel time.
        case known
        case manual(minutes: Int)
        case none
    }

    /// The draft; this is what gets written. Call `inputChanged()` after every change.
    var draft: EventDraft
    var travel: TravelInput = .known
    private(set) var phase: Phase = .editing
    /// "Der Kalender hat sich geändert. Die Probe wurde neu gerechnet." Set when a recomputation after a calendar change
    /// found another result; cleared by the next input.
    private(set) var calendarChangedNotice = false
    /// The reason "Rückgängig" failed, if it did.
    private(set) var undoFailure: String?
    /// How often the pipeline ran, for the tests.
    private(set) var computationCount = 0

    /// The ID of the event in memory; created once per sheet.
    @ObservationIgnored private let logger = Logger(subsystem: "local.tagwerk", category: "probe")
    @ObservationIgnored let probeID: String
    @ObservationIgnored let planning: PlanningModel
    @ObservationIgnored private let calendarAccess: @MainActor () -> AccessState
    @ObservationIgnored let write: @MainActor (EventDraft) async throws -> CalendarEvent
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private let pause: @MainActor (Duration) async throws -> Void
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var lastAllDay: Bool
    @ObservationIgnored private var lastSeenDays: [DayPlan]
    /// The plans without the draft of the last run and the plans of the planner they were computed from.
    @ObservationIgnored private var cache: (days: [DayPlan], plans: [DayPlan])?
    /// Set while the write path runs: a reload of its own must not start a recomputation.
    @ObservationIgnored var isAccepting = false

    /// - Parameters:
    ///   - calendarAccess: The state of the calendar access; anything but full access makes the probe unavailable.
    ///   - write: Creates the event; the default is `PlanningModel.createEventReportingErrors`.
    ///   - debounce: How long an input waits for a further one before the computation starts.
    ///   - pause: How the debounce waits; tests replace it.
    init(planning: PlanningModel, draft: EventDraft, calendarAccess: @escaping @MainActor () -> AccessState,
         write: (@MainActor (EventDraft) async throws -> CalendarEvent)? = nil, debounce: Duration = .milliseconds(250),
         pause: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        var draft = draft
        // A new event always carries Tagwerk's list, also an empty one, so the default alert of iOS is removed (#358).
        if draft.alarms == nil { draft.alarms = planning.defaultEventReminders(isAllDay: draft.isAllDay) }
        // Without a plan calendar the draft starts without a target; the first writable calendar takes its place, so the
        // confirmation step has a valid selection. The computation itself needs no calendar.
        let writable = planning.writableCalendars.map(\.id)
        if !writable.contains(draft.calendarID), let first = writable.first { draft.calendarID = first }
        self.planning = planning
        self.draft = draft
        self.calendarAccess = calendarAccess
        self.write = write ?? { try await planning.createEventReportingErrors($0) }
        self.debounce = debounce
        self.pause = pause
        probeID = PlanningModel.probeEventIDPrefix + UUID().uuidString
        lastAllDay = draft.isAllDay
        lastSeenDays = planning.days
        observeCalendar()
    }

    // MARK: Input

    /// Starts a computation after the debounce; a newer input cancels the older one (assumption A2).
    func inputChanged() {
        // The sheet is locked while the event is written; a change then would drift from what is being written.
        if case .writing = phase { return }
        alignRemindersWithAllDay()
        calendarChangedNotice = false
        generation += 1
        let current = generation
        pending?.cancel()
        pending = Task { [weak self] in
            guard let self else { return }
            do { try await pause(debounce) } catch { return }
            guard current == generation else { return }
            await run(current)
        }
    }

    /// Computes now, without waiting. Reads only.
    func recompute() async {
        generation += 1
        let current = generation
        pending?.cancel()
        pending = nil
        await run(current)
    }

    /// Returns when the computation that is pending has finished.
    func settle() async {
        await pending?.value
    }

    /// Switching "Ganztägig" switches the default reminders with it, unless the list was changed (A5).
    private func alignRemindersWithAllDay() {
        guard draft.isAllDay != lastAllDay else { return }
        if draft.alarms == nil || draft.alarms == planning.defaultEventReminders(isAllDay: lastAllDay) {
            draft.alarms = planning.defaultEventReminders(isAllDay: draft.isAllDay)
        }
        lastAllDay = draft.isAllDay
    }

    // MARK: Computation

    private enum Early {
        case editing
        case unavailable(Reason)
        case result(ProbeResult)
    }

    /// What follows from the input alone, without the pipeline: no access, an incomplete input, a draft before today.
    private func early() -> Early? {
        let access = calendarAccess()
        guard access == .fullAccess else { return .unavailable(.noCalendarAccess(access)) }
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        // The probe only reads: a missing target calendar does not stop the computation (design section 10, "Kein
        // beschreibbarer Kalender"); the confirmation step says that nothing can be written.
        guard !title.isEmpty, draft.hasValidRange, draft.isAllDay || draft.end > draft.start else {
            return .editing
        }
        let lastDay = PlanDay(date: max(draft.start, draft.end.addingTimeInterval(-1)), calendar: planning.calendar)
        guard lastDay < planning.today else { return nil }
        let coverage = planning.probeCoverage(for: draft)
        let impact = ProbeImpact(days: [], deadlineRisks: [], alreadyAtRisk: [], coverage: coverage, score: ProbeScore(),
                                 hasConsequences: false)
        return .result(ProbeResult(impact: impact, draftDays: [], travel: .off, alternatives: .notSearched,
                                   computedAt: planning.now(), isEntirelyInThePast: true))
    }

    /// The days the draft touches.
    private var draftDays: ClosedRange<PlanDay> {
        let first = PlanDay(date: draft.start, calendar: planning.calendar)
        let last = PlanDay(date: max(draft.start, draft.end.addingTimeInterval(-1)), calendar: planning.calendar)
        return first...max(first, last)
    }

    private var travelOverride: TravelOverride? {
        switch travel {
        case .known: nil
        case .manual(let minutes): TravelOverride(eventKey: probeID, seriesFrom: nil, mode: .fixed(minutes: minutes))
        case .none: TravelOverride(eventKey: probeID, seriesFrom: nil, mode: .none)
        }
    }

    /// Runs the pipeline for the draft as it is now. With `fresh` the plans without the draft are computed again.
    func compute(fresh: Bool = false) async -> ProbeResult {
        computationCount += 1
        let started = ContinuousClock.now
        let coverage = planning.probeCoverage(for: draft)
        let event = planning.probeEvent(for: draft, id: probeID)
        let seen = planning.days
        let reusable = fresh ? nil : cache.flatMap { $0.days == seen ? $0.plans : nil }
        let days = await planning.probeDays(coverage: coverage, adding: event, travelOverride: travelOverride, reusing: reusable)
        cache = (seen, days.beforePlans)
        let impact = probeImpact(before: days.before, after: days.after, context: days.context)
        let touched = draftDays
        // Duration and number of days only: no title, place or time of the draft or of the calendar.
        let elapsed = started.duration(to: .now)
        let milliseconds = Int(elapsed.components.seconds) * 1000 + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
        logger.info("probe computed in \(milliseconds, privacy: .public) ms over \(days.afterPlans.count, privacy: .public) days")
        return ProbeResult(impact: impact, draftDays: days.afterPlans.filter { touched.contains($0.day) }, travel: days.travel,
                           alternatives: .notSearched, computedAt: planning.now())
    }

    /// One computation of generation `current`. With `previous` (a recomputation after a calendar change) the old result
    /// stays shown meanwhile, and a result that differs sets the notice.
    private func run(_ current: Int, previous: ProbeResult? = nil, wasConfirming: Bool = false) async {
        switch phase {
        case .writing, .accepted: return
        default: break
        }
        if let early = early() {
            switch early {
            case .editing: phase = .editing
            case .unavailable(let reason): phase = .unavailable(reason)
            case .result(let result): phase = .preview(result)
            }
            return
        }
        if previous == nil { phase = .computing }
        let result = await compute()
        guard current == generation else { return }
        if let previous, previous.impact != result.impact {
            calendarChangedNotice = true
            phase = .preview(result)
        } else {
            phase = wasConfirming ? .confirming(result) : .preview(result)
        }
    }

    // MARK: Calendar changes (A9)

    private func observeCalendar() {
        withObservationTracking {
            _ = planning.days
        } onChange: { [weak self] in
            // `onChange` runs before the new value is set; look at it one turn later and register again.
            Task { @MainActor [weak self] in
                self?.calendarChanged()
                self?.observeCalendar()
            }
        }
    }

    /// The calendar changed while the result is shown (another device, another app): compute again and say so when the
    /// result differs.
    private func calendarChanged() {
        let days = planning.days
        guard days != lastSeenDays else { return }
        lastSeenDays = days
        guard !isAccepting else { return }
        let shown: ProbeResult
        let confirming: Bool
        switch phase {
        case .preview(let result): (shown, confirming) = (result, false)
        case .confirming(let result): (shown, confirming) = (result, true)
        default: return
        }
        generation += 1
        let current = generation
        pending?.cancel()
        pending = Task { [weak self] in
            await self?.run(current, previous: shown, wasConfirming: confirming)
        }
    }

    // MARK: Accepting

    /// "Übernehmen …": opens the confirmation step. Writes nothing.
    func requestAccept() {
        if case .preview(let result) = phase { phase = .confirming(result) }
    }

    /// "Zurück zur Probe".
    func cancelAccept() {
        switch phase {
        case .confirming(let result), .failed(_, let result): phase = .preview(result)
        default: break
        }
    }

    /// `false` when no calendar accepts events: the confirmation step then shows a sentence instead of the button.
    var canWrite: Bool { planning.writableCalendars.contains { $0.id == draft.calendarID } }

    /// The only place that writes. Loads the calendar again and computes again; when the result differs from the one
    /// shown, nothing is written and the new result is shown with the notice (design 9.2, like `AIPlanner.accept`).
    /// A second call while one runs does nothing. Returns the event that was created.
    func confirmAccept() async -> CalendarEvent? {
        guard !isAccepting, canWrite else { return nil }
        let shown: ProbeResult
        switch phase {
        case .preview(let result), .confirming(let result), .failed(_, let result): shown = result
        default: return nil
        }
        isAccepting = true
        defer { isAccepting = false }
        generation += 1
        let current = generation
        pending?.cancel()
        pending = nil
        phase = .writing
        await planning.reload()
        // Our own reload is no change by someone else.
        lastSeenDays = planning.days
        let fresh: ProbeResult
        switch early() {
        case .editing?:
            phase = .editing
            return nil
        case .unavailable(let reason)?:
            phase = .unavailable(reason)
            return nil
        // A draft that lies in the past may be entered (a late entry); there is nothing to compute for it.
        case .result(let result)?: fresh = result
        case nil: fresh = await compute(fresh: true)
        }
        guard current == generation else {
            // An input came in while the event was being checked; compute that input and write nothing.
            phase = .computing
            await run(generation)
            return nil
        }
        guard fresh.impact == shown.impact else {
            calendarChangedNotice = true
            phase = .preview(fresh)
            return nil
        }
        do {
            let created = try await write(draft)
            lastSeenDays = planning.days
            phase = .accepted(created)
            return created
        } catch {
            phase = .failed(message: TaskListModel.message(for: error), fresh)
            return nil
        }
    }

    /// "Rückgängig" of the capsule: deletes exactly the event that was created.
    func undoAccept(_ event: CalendarEvent) async {
        do {
            try await planning.deleteEventReportingErrors(event, span: .thisEvent)
        } catch {
            undoFailure = TaskListModel.message(for: error)
        }
    }
}
