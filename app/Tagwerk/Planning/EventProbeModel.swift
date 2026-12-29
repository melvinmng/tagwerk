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

/// The alternatives of a probe. They are searched when the draft has consequences (never otherwise, design TP-E5a), after the
/// consequences are shown.
enum ProbeAlternativesState: Equatable {
    case notSearched
    case searching
    /// One or two better places; `rejected` are the nearest places that were checked and only fail at a deadline.
    case found([ProbeAlternative], rejected: [ProbeAlternative], canExtend: Bool)
    case none(rejected: [ProbeAlternative], canExtend: Bool)

    /// "Suche auf 14 Tage erweitern" has something more to search.
    var canExtend: Bool {
        switch self {
        case .found(_, _, let canExtend), .none(_, let canExtend): canExtend
        case .notSearched, .searching: false
        }
    }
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
        case computing(travel: ProbeTravelNote?)
        case preview(ProbeResult)
        /// The confirmation step is open.
        case confirming(ProbeResult)
        case writing
        /// The write failed; the input and the result stay.
        case failed(message: String, ProbeResult)
        /// The event is in the calendar (the sheet closes; the capsule offers "Rückgängig").
        case accepted(CalendarEvent)
        case unavailable(Reason)

        var travelNote: ProbeTravelNote? {
            switch self {
            case .computing(let travel): travel
            case .preview(let result), .confirming(let result), .failed(_, let result): result.travel
            default: nil
            }
        }
    }

    /// How the travel time of the draft is treated. Not `TravelChoice`: that name is taken in TagwerkCore.
    enum TravelInput: Equatable {
        /// The way is looked up in the memory of known ways; an unknown way counts no travel time.
        case known
        case manual(minutes: Int)
        case none

        /// Zero selects automatic routing. Even a short positive trip reserves a manual block.
        static func entered(minutes: Int) -> Self {
            minutes == 0 ? .known : .manual(minutes: TravelOverrideRules.clampedFixedMinutes(minutes))
        }
    }

    /// The run a shown result comes from: everything the search for alternatives needs.
    private struct SearchBasis {
        var days: ProbeDays
        var draft: EventDraft
        var impact: ProbeImpact

        var availableFollowUpDays: Int {
            let context = days.context
            let draftDay = PlanDay(date: draft.start, calendar: context.calendar)
            return draftDay.days(to: context.coverage.range.upperBound, calendar: context.calendar)
        }
    }

    private struct SearchProgress {
        var generation: Int
        var basis: SearchBasis
        var checked: [CheckedProbeCandidate]
        var horizon: Int

        var searchedFollowUpDays: Int { min(horizon, basis.availableFollowUpDays) }

        func extensionDays(upTo horizon: Int) -> Int? {
            let extendedFollowUpDays = min(horizon, basis.availableFollowUpDays)
            return extendedFollowUpDays > searchedFollowUpDays ? extendedFollowUpDays + 1 : nil
        }
    }

    /// A day and a start, to tell candidates apart that two searches found by different rules.
    private struct CandidateSlot: Hashable {
        var day: PlanDay
        var start: Int

        init(_ candidate: ProbeCandidate) {
            day = candidate.day
            start = candidate.startWallMinutes
        }
    }

    /// The search looks this many days after the day of the draft; "Suche auf 14 Tage erweitern" looks 13.
    private static let defaultHorizon = 7
    private static let extendedHorizon = 13
    /// At most this many candidates are run through the pipeline in one search.
    private static let candidateLimit = 6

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
    /// How many candidates of the search for alternatives were run through the pipeline, for the tests.
    private(set) var checkedCandidateCount = 0

    /// The ID of the event in memory; created once per sheet.
    @ObservationIgnored private let logger = Logger(subsystem: "local.tagwerk", category: "probe")
    @ObservationIgnored let probeID: String
    @ObservationIgnored let planning: PlanningModel
    @ObservationIgnored private let calendarAccess: @MainActor () -> AccessState
    @ObservationIgnored let write: @MainActor (EventDraft) async throws -> CalendarEvent
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private let pause: @MainActor (Duration) async throws -> Void
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// What the search for alternatives of the shown result works from, and what it has checked so far.
    @ObservationIgnored private var searchProgress: SearchProgress?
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
        cancelSearch()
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
        cancelSearch()
        await run(current)
    }

    /// Returns when the computation that is pending and the search for alternatives have finished.
    func settle() async {
        await pending?.value
        await searchTask?.value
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

    /// The days a draft touches.
    private static func days(of draft: EventDraft, calendar: Calendar) -> ClosedRange<PlanDay> {
        let first = PlanDay(date: draft.start, calendar: calendar)
        let last = PlanDay(date: max(draft.start, draft.end.addingTimeInterval(-1)), calendar: calendar)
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
        await computeRun(fresh: fresh).result
    }

    /// The result of one run of the pipeline and the days it was made of, which the search for alternatives starts from.
    private func computeRun(fresh: Bool) async -> (result: ProbeResult, basis: SearchBasis) {
        computationCount += 1
        let started = ContinuousClock.now
        // The input as it is when the run starts; a later input starts a run of its own.
        let input = draft
        let override = travelOverride
        let coverage = planning.probeCoverage(for: input)
        let event = planning.probeEvent(for: input, id: probeID)
        let seen = planning.days
        let reusable = fresh ? nil : cache.flatMap { $0.days == seen ? $0.plans : nil }
        let days = await planning.probeDays(coverage: coverage, adding: event, travelOverride: override, reusing: reusable)
        cache = (seen, days.beforePlans)
        let impact = probeImpact(before: days.before, after: days.after, context: days.context)
        let touched = Self.days(of: input, calendar: planning.calendar)
        // Duration and number of days only: no title, place or time of the draft or of the calendar.
        let milliseconds = Self.milliseconds(of: started.duration(to: .now))
        logger.info("probe computed in \(milliseconds, privacy: .public) ms over \(days.afterPlans.count, privacy: .public) days")
        let result = ProbeResult(impact: impact, draftDays: days.afterPlans.filter { touched.contains($0.day) }, travel: days.travel,
                                 alternatives: .notSearched, computedAt: planning.now())
        return (result, SearchBasis(days: days, draft: input, impact: impact))
    }

    private static func milliseconds(of duration: Duration) -> Int {
        Int(duration.components.seconds) * 1000 + Int(duration.components.attoseconds / 1_000_000_000_000_000)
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
        if previous == nil { phase = .computing(travel: phase.travelNote) }
        let finished = await computeRun(fresh: false)
        guard current == generation else { return }
        let result = withSearch(finished.result, basis: finished.basis, generation: current)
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
        cancelSearch()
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
        cancelSearch()
        phase = .writing
        await planning.reload()
        // Our own reload is no change by someone else.
        lastSeenDays = planning.days
        let fresh: ProbeResult
        var basis: SearchBasis?
        switch early() {
        case .editing?:
            phase = .editing
            return nil
        case .unavailable(let reason)?:
            phase = .unavailable(reason)
            return nil
        // A draft that lies in the past may be entered (a late entry); there is nothing to compute for it.
        case .result(let result)?: fresh = result
        case nil:
            let finished = await computeRun(fresh: true)
            (fresh, basis) = (finished.result, finished.basis)
        }
        guard current == generation else {
            // An input came in while the event was being checked; compute that input and write nothing.
            phase = .computing(travel: shown.travel)
            await run(generation)
            return nil
        }
        guard fresh.impact == shown.impact else {
            calendarChangedNotice = true
            phase = .preview(basis.map { withSearch(fresh, basis: $0, generation: current) } ?? fresh)
            return nil
        }
        do {
            let created = try await write(draft)
            lastSeenDays = planning.days
            phase = .accepted(created)
            return created
        } catch {
            // Confirmation cancelled the search. Restore it for the preview the person returns to.
            let restored = basis.map { withSearch(fresh, basis: $0, generation: current) } ?? fresh
            phase = .failed(message: TaskListModel.message(for: error), restored)
            return nil
        }
    }

    // MARK: Alternatives (strand S4)

    /// Moves the draft to `alternative` and computes again; the duration stays. Stays a probe: nothing is written.
    func choose(_ alternative: ProbeAlternative) async {
        guard case .preview = phase else { return }
        cancelSearch()
        draft.moveStart(to: alternative.start)
        calendarChangedNotice = false
        await recompute()
    }

    /// "Suche auf 14 Tage erweitern": checks the places of the days 8 to 14 as well and shows the best two of all. Returns when
    /// the search has finished. Does nothing when there is nothing more to search.
    func extendSearch() async {
        guard let progress = searchProgress, progress.generation == generation, progress.horizon < Self.extendedHorizon,
              let shown = shownResult, shown.alternatives.canExtend else { return }
        applyAlternatives(.searching, generation: progress.generation)
        startSearch(basis: progress.basis, generation: progress.generation, horizon: Self.extendedHorizon, checked: progress.checked)
        await searchTask?.value
    }

    /// The required stretch and the days within coverage. The extended search counts the draft day as part of its period.
    /// `nil` while no search belongs to the shown result.
    struct SearchSummary: Equatable {
        var neededMinutes: Int
        var days: Int
        var isExtended: Bool
        var extensionDays: Int?
        var travelBefore: Int
        var travelAfter: Int
    }

    var searchSummary: SearchSummary? {
        guard let progress = searchProgress, progress.generation == generation else { return nil }
        let draft = progress.basis.draft
        let trips = Self.tripLengths(in: progress.basis.days.after)
        let minutes = Int((draft.end.timeIntervalSince(draft.start) / 60).rounded())
        let isExtended = progress.horizon == Self.extendedHorizon
        return SearchSummary(neededMinutes: trips.before + minutes + trips.after,
                             days: max(0, progress.searchedFollowUpDays + (isExtended ? 1 : 0)),
                             isExtended: isExtended, extensionDays: progress.extensionDays(upTo: Self.extendedHorizon),
                             travelBefore: trips.before, travelAfter: trips.after)
    }

    private var shownResult: ProbeResult? {
        switch phase {
        case .preview(let result), .confirming(let result), .failed(_, let result): result
        default: nil
        }
    }

    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        searchProgress = nil
    }

    /// `result` with the state "searching" when the draft has consequences to improve, and the search started. The search
    /// begins after the caller has set the phase; it is the consequences that appear first.
    private func withSearch(_ result: ProbeResult, basis: SearchBasis, generation current: Int) -> ProbeResult {
        guard result.impact.hasConsequences, !result.isEntirelyInThePast, !basis.draft.isAllDay else { return result }
        var shown = result
        shown.alternatives = .searching
        startSearch(basis: basis, generation: current, horizon: Self.defaultHorizon, checked: [])
        return shown
    }

    private func startSearch(basis: SearchBasis, generation current: Int, horizon: Int, checked: [CheckedProbeCandidate]) {
        searchTask?.cancel()
        searchProgress = SearchProgress(generation: current, basis: basis, checked: checked, horizon: horizon)
        searchTask = Task { [weak self] in
            await self?.runSearch(generation: current)
        }
    }

    /// Writes the state of the alternatives into the result that is shown, unless the input has moved on or the event is
    /// being written.
    private func applyAlternatives(_ state: ProbeAlternativesState, generation current: Int) {
        guard current == generation else { return }
        switch phase {
        case .preview(var result):
            result.alternatives = state
            phase = .preview(result)
        case .confirming(var result):
            result.alternatives = state
            phase = .confirming(result)
        case .failed(let message, var result):
            result.alternatives = state
            phase = .failed(message: message, result)
        default: break
        }
    }

    /// Checks the candidates the way the draft itself was checked, each with the plans of the days it touches, and keeps the
    /// best two. Reads only. The candidates are the places of `probeCandidates`; on an extended search the ones of an earlier
    /// search are not checked again, and the best two come from all of them.
    private func runSearch(generation current: Int) async {
        guard let progress = searchProgress, progress.generation == current else { return }
        let started = ContinuousClock.now
        let basis = progress.basis
        let draft = basis.draft
        let calendar = planning.calendar
        let original = Self.originalCandidate(of: draft, calendar: calendar)
        let minutes = Int((draft.end.timeIntervalSince(draft.start) / 60).rounded())
        let trips = Self.tripLengths(in: basis.days.after)
        let known = Set(progress.checked.map { CandidateSlot($0.candidate) })
        let found = probeCandidates(original: original, minutes: minutes, travelBefore: trips.before, travelAfter: trips.after,
                                    days: basis.days.before, context: basis.days.context, horizonDays: progress.searchedFollowUpDays,
                                    limit: Self.candidateLimit + known.count, isAllDay: draft.isAllDay)
            .filter { !known.contains(CandidateSlot($0)) }
            .prefix(Self.candidateLimit)
        // Each candidate is a draft at another time; it gets the period a draft there would get, so that its result is the one
        // the sheet shows when the candidate is chosen.
        let items = found.map { candidate -> (candidate: ProbeCandidate, draft: EventDraft, coverage: ProbeCoverage) in
            var moved = draft
            moved.moveStart(to: candidate.day.date(wallMinutes: candidate.startWallMinutes, calendar: calendar))
            return (candidate, moved, planning.probeCoverage(for: moved))
        }
        var checked = progress.checked
        if !items.isEmpty {
            let lower = items.map { $0.coverage.range.lowerBound }.min() ?? basis.days.context.coverage.range.lowerBound
            let upper = items.map { $0.coverage.range.upperBound }.max() ?? basis.days.context.coverage.range.upperBound
            let wanted = min(lower, basis.days.beforePlans.first?.day ?? lower)...max(upper, basis.days.beforePlans.last?.day ?? upper)
            let plans = await planning.probeWidenedPlans(basis.days.beforePlans, to: wanted)
            let override = travelOverride
            for item in items {
                guard !Task.isCancelled, current == generation else { return }
                let event = planning.probeEvent(for: item.draft, id: probeID)
                let days = await planning.probeDays(coverage: item.coverage, adding: event, travelOverride: override, reusing: plans)
                guard !Task.isCancelled, current == generation else { return }
                checked.append((item.candidate, probeImpact(before: days.before, after: days.after, context: days.context)))
                checkedCandidateCount += 1
            }
        }
        guard !Task.isCancelled, current == generation else { return }
        var finished = progress
        finished.checked = checked
        searchProgress = finished

        let best = probeAlternatives(checked, original: (original, basis.impact))
        let rejected = probeRejected(checked, original: (original, basis.impact))
        func alternative(_ item: CheckedProbeCandidate) -> ProbeAlternative {
            let start = item.candidate.day.date(wallMinutes: item.candidate.startWallMinutes, calendar: calendar)
            return ProbeAlternative(candidate: item.candidate, impact: item.impact, start: start,
                                    end: start.addingTimeInterval(draft.end.timeIntervalSince(draft.start)))
        }
        // Another search has something to add only when the period reaches days that the first one did not search.
        let canExtend = progress.extensionDays(upTo: Self.extendedHorizon) != nil
        let state: ProbeAlternativesState = best.isEmpty
            ? .none(rejected: rejected.map(alternative), canExtend: canExtend)
            : .found(best.map(alternative), rejected: rejected.map(alternative), canExtend: canExtend)
        applyAlternatives(state, generation: current)
        // Counts only: no title, place or time of the draft or of the calendar.
        let milliseconds = Self.milliseconds(of: started.duration(to: .now))
        logger.info("probe alternatives checked in \(milliseconds, privacy: .public) ms: \(items.count, privacy: .public) candidates")
    }

    /// The place of the draft as a candidate: its day and its start on the wall clock.
    private static func originalCandidate(of draft: EventDraft, calendar: Calendar) -> ProbeCandidate {
        let time = calendar.dateComponents([.hour, .minute], from: draft.start)
        return ProbeCandidate(day: PlanDay(date: draft.start, calendar: calendar),
                              startWallMinutes: (time.hour ?? 0) * 60 + (time.minute ?? 0), rule: .sameDayNearest)
    }

    /// The trips of the draft before and after it, in minutes, as the plans with the draft have them.
    private static func tripLengths(in days: [ProbeDay]) -> (before: Int, after: Int) {
        var before = 0, after = 0
        for day in days {
            guard let placement = day.draft, let range = placement.range else { continue }
            for trip in placement.travel {
                if trip.upperBound <= range.lowerBound {
                    before = max(before, trip.count)
                } else if trip.lowerBound >= range.upperBound {
                    after = max(after, trip.count)
                }
            }
        }
        return (before, after)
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
