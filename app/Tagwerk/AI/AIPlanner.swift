import AIKit
import Foundation
import Observation
import RemindersKit
import TagwerkCore
import TagwerkTelemetry

/// "Tag/Woche/Monat planen" with ChatGPT (design §8.2, §11.10).
///
/// The model gets the selected tasks and the days as JSON and answers in a strict JSON schema.
/// Every suggestion is checked locally; violations are sent back once, whatever still fails goes to
/// "Nicht eingeplant". Nothing is written to a calendar or a source before the user accepts.
@MainActor
@Observable
final class AIPlanner {
    enum State: Equatable {
        case idle
        case planning
        case failed(String)
    }

    static var invalidAnswerMessage: String { String(localized: "Die Antwort von ChatGPT ließ sich nicht lesen. Versuche es erneut.") }
    static var nothingToPlanMessage: String { String(localized: "Keine offenen Aufgaben zum Planen.") }
    static var modelFallbackMessage: String { String(localized: "Das gewählte Modell gibt es nicht mehr. Tagwerk plant mit „Automatisch“.") }

    private(set) var state: State = .idle
    /// A one-line note after planning or accepting; the view clears it when shown.
    var notice: String?

    private(set) var isEstimatingTaskLoads = false
    private(set) var taskLoadNotice: String?

    @ObservationIgnored let responder: ResponseStreaming
    @ObservationIgnored let model: @MainActor () async throws -> String
    @ObservationIgnored private let consumeModelFallback: @MainActor () -> Bool
    /// "Vorarbeiten, wenn Luft ist" (setting, default on).
    @ObservationIgnored var workAhead: @MainActor () -> Bool = { true }
    /// "Längere Tage vorschlagen": never, for deadlines and P1 (default), only in an emergency.
    @ObservationIgnored var longerDays: @MainActor () -> LongerDays = { .forDeadlines }
    /// "Planungsvorgaben" (mockup VR1): short sentences sent with every planning and conversation.
    @ObservationIgnored var preferences: @MainActor () -> [String] = { [] }
    /// Expected minutes per task (`TaskID.key`) from the person's measured effort (plan P3, #162); empty without enough
    /// measurements or when the setting is off. Only these numbers go to the model.
    @ObservationIgnored var expectedMinutes: @MainActor ([TaskItem]) -> [String: Int] = { _ in [:] }
    /// The language of the reasons the model writes; they are shown and stored (plan english-app, decision 8).
    @ObservationIgnored var language: @MainActor () -> VoiceLanguage = { .app }

    /// The suggestion a conversation answer is awaited for (mockup VK1).
    var revisingID: UUID?
    /// Why the last conversation call failed.
    var revisionError: String?

    enum LongerDays: String, CaseIterable {
        case never, forDeadlines, emergencyOnly
    }
    @ObservationIgnored let planning: PlanningModel
    @ObservationIgnored let store: SuggestionStore
    @ObservationIgnored private let telemetry: TelemetryClient
    /// The last planning request, for "Erneut versuchen".
    @ObservationIgnored private var lastRequest: (scope: PlanScope, anchor: PlanDay, taskID: TaskID?, fromPlanningUI: Bool)?

    init(responder: ResponseStreaming, model: @escaping @MainActor () async throws -> String, planning: PlanningModel,
         store: SuggestionStore, telemetry: TelemetryClient = AppTelemetry.client,
         consumeModelFallback: @escaping @MainActor () -> Bool = { false }) {
        self.responder = responder
        self.model = model
        self.planning = planning
        self.store = store
        self.telemetry = telemetry
        self.consumeModelFallback = consumeModelFallback
    }

    var isPlanning: Bool { state == .planning }

    // MARK: Planning

    /// Plans the period of `scope` around `anchor`; with `taskID` only that task ("Mit KI planen").
    func plan(scope: PlanScope, anchor: PlanDay, taskID: TaskID? = nil, fromPlanningUI: Bool = false) async {
        guard !isPlanning, activeRunToken == nil else { return }
        // Conversation tools and single-task shortcuts never enter the day-planning sample.
        let measurement = fromPlanningUI && scope == .day && taskID == nil ? telemetry.begin() : nil
        if fromPlanningUI && (scope != .day || taskID != nil) { telemetry.record(.planningAssisted) }
        var outcome = TelemetryOutcome.assistedCancelled
        defer { measurement?.finish(outcome) }
        let token = UUID()
        activeRunToken = token
        state = .planning
        defer { if activeRunToken == token { activeRunToken = nil } }
        lastRequest = (scope, anchor, taskID, fromPlanningUI)
        let localCapture = fromPlanningUI ? PlanningDiagnostics.shared.begin() : nil
        notice = nil
        // An undo from before would bring old suggestions back next to the new ones.
        clearDismissUndo()
        clearAcceptUndo()
        if planning.scope != scope || planning.anchor != anchor {
            planning.scope = scope
            planning.anchor = anchor
        }
        await planning.reload()
        guard !Task.isCancelled, activeRunToken == token else {
            if activeRunToken == token { state = .idle }
            return
        }
        // Day plan: the next two working days (within five calendar days) as move targets and for working ahead.
        let targets = scope == .day ? await laterDays(after: anchor) : []
        guard !Task.isCancelled, activeRunToken == token else {
            if activeRunToken == token { state = .idle }
            return
        }
        // Suggestions the user moved by hand stay where they are (mockup VM1): their tasks are not planned
        // again, and their time is taken.
        let pinned = pinnedSuggestions(replacedBy: scope, days: Set(planning.days.map(\.day)))
        // "Mit KI planen" names its task explicitly; only a whole day plan leaves such tasks out.
        let elsewhere = scope == .day && taskID == nil ? suggestedElsewhere(than: anchor) : []
        var input = makeInput(scope: scope, only: taskID.map { [$0] }, lookahead: Set(targets.map(\.day)),
                              excluding: Set(pinned.compactMap(\.taskID)).union(elsewhere))
        let waiting = scope == .day ? planning.taskList.separateWaitingTasks(from: &input) : []
        input.laterDays = targets
        for suggestion in pinned where suggestion.kind == .block {
            guard let start = suggestion.startMinutes, let minutes = suggestion.minutes,
                  let index = input.days.firstIndex(where: { $0.day == suggestion.day }) else { continue }
            // The suggestion's time is wall-clock; the intervals of the day count elapsed minutes.
            let elapsedStart = input.days[index].elapsedMinutes(forWall: start)
            input.days[index].blocks.append(elapsedStart..<(elapsedStart + minutes))
        }
        guard !input.tasks.isEmpty, !input.days.isEmpty else {
            outcome = .assistedEmpty
            state = .idle
            if !waiting.isEmpty && !input.days.isEmpty {
                var batch = SuggestionBatch(id: UUID(), scope: .day, days: [anchor], createdAt: planning.now(),
                                            suggestions: pinned, unscheduled: [], risks: [], estimates: [:])
                batch.waitingKeys = waiting
                store.replace(with: batch)
                await planning.reload()
                return
            }
            notice = Self.nothingToPlanMessage
            return
        }
        do {
            let model = try await model()
            guard !Task.isCancelled, activeRunToken == token else {
                if activeRunToken == token { state = .idle }
                return
            }
            if consumeModelFallback() { notice = Self.modelFallbackMessage }
            let inputText = String(decoding: try input.modelJSON(), as: UTF8.self)
            let usesExpected = input.tasks.contains { $0.expectedMinutes != nil }
            let loadIDs = Set(input.tasks.filter { $0.ratedLoad == nil }.map(\.id))
            let estimateLoads = scope == .day && planning.settings.aiLoadRatingEnabled && !loadIDs.isEmpty
            let firstText = try await answer(model: model, scope: scope, input: [.user(inputText)], usesExpectedMinutes: usesExpected,
                                             estimateLoads: estimateLoads)
            guard !Task.isCancelled, activeRunToken == token else {
                if activeRunToken == token { state = .idle }
                return
            }
            let rules = planning.settings.dayPlannerRules
            let loads = dayLoadContext(input: input, pinned: pinned)
            let first = try decode(firstText, scope: scope)
            var (accepted, violations) = validate(first, input: input)
            let firstViolations = violations
            if !violations.isEmpty {
                // Soft warnings travel with the existing retry, but never start a request on their own.
                let firstAssessment = dayAssessment(first, input: input, loads: loads, rules: rules)
                let warnings = firstAssessment?.warnings ?? []
                let retryText = try await answer(model: model, scope: scope, input: [
                    .user(inputText), .assistant(firstText), .user(Self.violationMessage(violations, warnings: warnings)),
                ], usesExpectedMinutes: usesExpected, estimateLoads: estimateLoads)
                guard !Task.isCancelled, activeRunToken == token else {
                    if activeRunToken == token { state = .idle }
                    return
                }
                let retry = try decode(retryText, scope: scope)
                let checked = validate(retry, input: input)
                let retryAssessment = dayAssessment(retry, input: input, loads: loads, rules: rules)
                if scope != .day || checked.violations.count < violations.count
                    || (checked.violations.count == violations.count
                        && (retryAssessment?.cost.total ?? 0) <= (firstAssessment?.cost.total ?? 0)) {
                    (accepted, violations) = checked
                }
            }
            let beforeP1 = Self.blockCount(accepted)
            accepted = ensureFittingP1(accepted, input: input)
            if longerDays() == .never { accepted = Self.withoutDayChanges(accepted) }
            if let localCapture {
                log(scope: scope, input: input, inputText: inputText, model: model, capture: localCapture,
                    retried: !firstViolations.isEmpty, output: accepted, addedP1: Self.blockCount(accepted) - beforeP1,
                    violations: firstViolations + violations)
            }
            var batch = makeBatch(scope: scope, input: input, output: accepted, violations: violations)
            batch.waitingKeys = waiting.isEmpty ? nil : waiting
            batch.warnings = dayAssessment(accepted, input: input, loads: loads, rules: rules)?.warnings ?? []
            batch.suggestions += pinned.map { var kept = $0; kept.dependsOn = nil; kept.previousPosition = nil; return kept }
            guard !Task.isCancelled, activeRunToken == token else {
                if activeRunToken == token { state = .idle }
                return
            }
            if estimateLoads, case .day(let day) = accepted { saveTaskLoads(day.loads, allowed: loadIDs) }
            store.replace(with: batch)
            outcome = batch.suggestions.count > pinned.count ? .assistedGenerated : .assistedEmpty
            await planning.reload()
            guard !Task.isCancelled, activeRunToken == token else {
                if activeRunToken == token { state = .idle }
                return
            }
            state = .idle
        } catch is CancellationError {
            if activeRunToken == token { state = .idle }
        } catch let error as ChatGPTError {
            guard !Task.isCancelled, activeRunToken == token else {
                if activeRunToken == token { state = .idle }
                return
            }
            outcome = .assistedUnavailable
            state = .failed(error.userMessage)
        } catch is DecodingError {
            guard !Task.isCancelled, activeRunToken == token else {
                if activeRunToken == token { state = .idle }
                return
            }
            outcome = .assistedInvalid
            state = .failed(Self.invalidAnswerMessage)
        } catch {
            guard !Task.isCancelled, activeRunToken == token else {
                if activeRunToken == token { state = .idle }
                return
            }
            outcome = .assistedInvalid
            state = .failed(Self.invalidAnswerMessage)
        }
    }

    static var addedLocallyReason: String { String(localized: "Von Tagwerk ergänzt: P1, passt in diese freie Lücke.") }

    /// Proposal §3: a P1 that fits into a free stretch gets a block even if the model left it out.
    private func ensureFittingP1(_ output: PlanOutput, input: PlanInput) -> PlanOutput {
        guard case .day(var plan) = output, var day = input.days.first else { return output }
        let handled = Set(plan.blocks.map(\.taskId) + plan.moves.map(\.taskId))
        // The model's times are wall-clock; the intervals of the day count elapsed minutes.
        day.blocks += plan.blocks.compactMap { block in
            Self.minutes(block.start).map { wall in
                let start = day.elapsedMinutes(forWall: wall)
                return start..<(start + block.minutes)
            }
        }
        let from = day.day == input.today ? input.nowMinutes : nil
        for task in input.tasks where task.priority == .p1 && !handled.contains(task.id) {
            let length = max(15, min(task.sessionMinutes ?? .max, task.remainingMinutes ?? input.defaultTaskMinutes))
            guard let slot = nextFreeSlot(day, after: day.elapsedHours?.startMinutes ?? 0, minutes: length, fromMinutes: from),
                  slot.count >= length else { continue }
            let block = PlanBlock(taskId: task.id, start: Self.time(day.wallMinutes(forElapsed: slot.lowerBound)),
                                  minutes: length, reason: Self.addedLocallyReason)
            var candidate = plan
            candidate.blocks.append(block)
            let checked = validate(.day(candidate), input: input)
            plan.unscheduled.removeAll { $0.taskId == task.id }
            // Validate alongside the accepted blocks, so a local addition cannot displace a valid suggestion.
            guard case .day(let accepted) = checked.accepted, accepted.blocks.contains(block),
                  accepted.blocks.count == candidate.blocks.count else {
                let reason = checked.violations.first { $0.taskId == task.id }?.reason ?? .overCapacity
                plan.unscheduled.append(PlanUnscheduled(taskId: task.id, reason: reason.text))
                continue
            }
            plan.blocks.append(block)
            day.blocks.append(slot.lowerBound..<(slot.lowerBound + length))
        }
        return .day(plan)
    }

    private static func blockCount(_ output: PlanOutput) -> Int {
        if case .day(let plan) = output { return plan.blocks.count }
        return 0
    }

    /// Numbers only (proposal §6): no titles, no IDs.
    private func log(scope: PlanScope, input: PlanInput, inputText: String, model: String, capture: PlanningDiagnostics.Capture, retried: Bool,
                     output: PlanOutput, addedP1: Int, violations: [PlanViolation]) {
        let (blocks, assignments, moves, changes): (Int, Int, Int, Int) = switch output {
        case .day(let plan): (plan.blocks.count, 0, plan.moves.count, plan.dayChanges.count)
        case .period(let plan): (0, plan.assignments.count, plan.moves.count, plan.dayChanges.count)
        }
        let reasons = Dictionary(grouping: violations, by: { String(describing: $0.reason) }).mapValues(\.count)
        let overbooked = input.days.reduce(0) { $0 + max(0, $1.plannedMinutes - $1.availableMinutes) }
        let free = input.days.reduce(0) { $0 + max(0, $1.availableMinutes - $1.plannedMinutes) }
        PlanningDiagnostics.shared.finish(capture, run: PlanningRunLog(
            date: capture.started, scope: scope.rawValue, tasksSent: input.tasks.count, omitted: input.omittedCount,
            freeMinutes: free, inputCharacters: inputText.count, model: model, seconds: Date().timeIntervalSince(capture.started),
            retried: retried, blocks: blocks, assignments: assignments, moves: moves, dayChanges: changes,
            addedP1: addedP1, violations: reasons, overbookedBefore: overbooked))
    }

    private static func withoutDayChanges(_ output: PlanOutput) -> PlanOutput {
        switch output {
        case .day(var plan):
            plan.dayChanges = []
            return .day(plan)
        case .period(var plan):
            plan.dayChanges = []
            return .period(plan)
        }
    }

    func retry() async {
        guard case .failed = state, let request = lastRequest else { return }
        state = .idle
        await plan(scope: request.scope, anchor: request.anchor, taskID: request.taskID, fromPlanningUI: request.fromPlanningUI)
    }

    // MARK: Accepting

    /// Accepts one suggestion after checking it against fresh data.
    func accept(_ suggestion: PlanSuggestion) async {
        // A double tap must not run twice (the second run would fail and drop the first one's undo).
        guard !isAccepting,
              let confirmed = planning.suggestionBatches.first(where: { $0.suggestions.contains(suggestion) }) else { return }
        isAccepting = true
        defer { isAccepting = false }
        let measurement = telemetry.begin()
        await planning.reload()
        guard stillOpen([confirmed]) else { return }
        clearDismissUndo()  // its snapshot would bring this suggestion back after it is in the calendar
        let batches = planning.suggestionBatches
        let result = await apply([suggestion])
        recordDecision(result, measurement: measurement)
        // "Widerrufen" after a single ✓ as well (mockup VL1).
        var undo = result.undo
        undo.batches = batches
        undo.count = result.applied
        lastAcceptAll = result.applied > 0 ? undo : nil
        if let failure = result.failures.values.first {
            notice = String(localized: "Der Vorschlag passt nicht mehr: \(failure.reason)")
        } else if let error = result.errors.first {
            notice = error
        }
        await planning.reload()
    }

    /// What "Alle übernehmen" did, for "Widerrufen".
    struct AcceptUndo {
        var batches: [SuggestionBatch] = []
        var createdBlocks: [CalendarEvent] = []
        var assignments: [(TaskID, PlanDay?)] = []
        var overrides: [(PlanDay, DayOverride?)] = []
        var moves: [PlanningModel.DayMove] = []
        var count = 0
    }

    private(set) var lastAcceptAll: AcceptUndo?
    @ObservationIgnored private var isAccepting = false

    /// The open batches of the shown range; with `scope` only that kind of plan (day plan vs. week and month plan),
    /// so the day bar does not act on a week plan that touches the day (plan-tomorrow, F9).
    private func openBatches(_ scope: PlanScope?) -> [SuggestionBatch] {
        guard let scope else { return planning.suggestionBatches }
        return planning.suggestionBatches.filter { ($0.scope == .day) == (scope == .day) }
    }

    /// Reload may change the visible range. Edits can also reach the store before the next page update.
    private func stillOpen(_ confirmed: [SuggestionBatch]) -> Bool {
        guard !Task.isCancelled else { return false }
        let stored = store.batches()
        return confirmed.allSatisfy { planning.suggestionBatches.contains($0) && stored.contains($0) }
    }

    /// Accepts the AI previews shown when tapped (of `scope`'s kind of plan, if given): longer days first,
    /// then moves, then blocks and work days (mockup AB1). Failed ones stay or move to "Nicht eingeplant".
    func acceptAll(scope: PlanScope? = nil) async {
        let confirmed = openBatches(scope).filter { $0.origin == .ai && !$0.suggestions.isEmpty }
        guard !isAccepting, !confirmed.isEmpty else { return }
        isAccepting = true
        defer { isAccepting = false }
        let measurement = telemetry.begin()
        await planning.reload()
        guard stillOpen(confirmed) else { return }
        let open = confirmed.flatMap(\.suggestions)
        clearDismissUndo()
        // The snapshot holds every batch of the range: "Widerrufen" restores all of them as they were.
        let batches = planning.suggestionBatches
        let result = await apply(open)
        recordDecision(result, measurement: measurement)
        var undo = result.undo
        undo.batches = batches
        undo.count = result.applied
        lastAcceptAll = result.applied > 0 ? undo : nil
        let failed = result.failures.count + result.errors.count
        notice = failed == 0 ? nil : Self.partialAcceptNotice(applied: result.applied, failed: failed)
        if let error = result.errors.first, result.applied == 0 { notice = error }
        await planning.reload()
    }

    /// The day bar confirms only the blocks of one rule preview. Keep its writes and undo separate from AI acceptance.
    func acceptRuleBlocks(_ blocks: [PlanSuggestion], in batch: SuggestionBatch) async
        -> (undo: AcceptUndo, failures: [UUID: UnscheduledTask])? {
        guard !isAccepting, batch.origin == .rules, batch.scope == .day, batch.days.count == 1,
              let day = batch.days.first, !blocks.isEmpty,
              blocks.allSatisfy({ $0.kind == .block && $0.day == day && batch.suggestions.contains($0) }) else { return nil }
        isAccepting = true
        defer { isAccepting = false }
        let measurement = telemetry.begin()
        await planning.reload()
        if blocks.contains(where: \.isStudyBlock) { await planning.studyCandidates.refresh(in: planning) }
        // A refresh can switch pages, replace the batch or edit a placement without changing its ID.
        // From this check through the calendar and preview writes there is no suspension point.
        guard stillOpen([batch]), planning.days.contains(where: { $0.day == day }) else { return nil }

        clearDismissUndo()
        clearAcceptUndo()
        var result = ApplyResult()
        applyBlocks(blocks, on: day, ruleIDs: Set(blocks.map(\.id)), pendingChanges: [], result: &result)
        updateBatches([batch], result: result)
        recordDecision(result, measurement: measurement)
        notice = result.errors.first
        result.undo.count = result.applied
        return (result.undo, result.failures)
    }

    /// Count one decision per action, including a partial application, never the number of items in a plan.
    private func recordDecision(_ result: ApplyResult, measurement: TelemetryMeasurement?) {
        if result.applied > 0 {
            measurement?.finish(result.hasWriteFailure ? .proposalPartiallyApplied : .proposalAccepted)
        } else if result.hasWriteFailure {
            measurement?.finish(.proposalFailed)
        }
    }

    /// "Widerrufen" after "Alle übernehmen": removes the new blocks, restores days, hours and moves and
    /// brings the suggestions back.
    func undoAcceptAll() async {
        guard let undo = lastAcceptAll else { return }
        lastAcceptAll = nil
        for block in undo.createdBlocks { await planning.deleteBlock(block) }
        for move in undo.moves.reversed() { await planning.undo(move) }
        for (id, previous) in undo.assignments {
            if let previous { planning.planStore.restore(id, to: previous) } else { planning.planStore.unassign(id) }
        }
        for (day, previous) in undo.overrides { planning.planStore.setOverride(previous, on: day) }
        for batch in planning.suggestionBatches { store.remove(batch.id) }
        for batch in undo.batches { store.update(batch) }
        await planning.reload()
    }

    func clearAcceptUndo() {
        lastAcceptAll = nil
    }

    func dismiss(_ suggestion: PlanSuggestion) async {
        // "Widerrufen" after a single ✕ (mockup VL1): keep the batches as they were.
        lastDismissed = planning.suggestionBatches.filter { $0.suggestions.contains(suggestion) }
        dismissedCount = lastDismissed.isEmpty ? 0 : 1
        if dismissedCount > 0 { telemetry.record(.proposalDiscarded) }
        clearAcceptUndo()
        for var batch in planning.suggestionBatches where batch.suggestions.contains(suggestion) {
            batch.suggestions.removeAll { $0.id == suggestion.id }
            batch.revisionUndo = nil
            if suggestion.kind == .dayChange {
                // Without the longer day the blocks that need it do not fit (mockup AB1).
                let dependent = batch.suggestions.filter { $0.dependsOn == suggestion.id }
                for block in dependent where !batch.unscheduled.contains(where: { $0.taskKey == block.taskKey }) {
                    batch.unscheduled.append(UnscheduledTask(taskKey: block.taskKey, title: block.title,
                                                             reason: PlanViolation.Reason.outsideWorkHours.text))
                }
                batch.suggestions.removeAll { $0.dependsOn == suggestion.id }
            }
            store.update(batch)
        }
        await planning.reload()
    }

    /// Batches dropped by the last "Verwerfen", for "Widerrufen".
    private(set) var lastDismissed: [SuggestionBatch] = []
    /// How many suggestions the last "Verwerfen" or ✕ dropped.
    private(set) var dismissedCount = 0

    /// "Verwerfen": drops all open suggestions, notes and risks of the shown range (of `scope`'s kind of plan, if
    /// given); "Widerrufen" restores them.
    func dismissAll(scope: PlanScope? = nil) async {
        lastDismissed = openBatches(scope)
        dismissedCount = lastDismissed.reduce(0) { $0 + $1.suggestions.count }
        if dismissedCount > 0 { telemetry.record(.proposalDiscarded) }
        clearAcceptUndo()
        for batch in lastDismissed { store.remove(batch.id) }
        await planning.reload()
    }

    func undoDismissAll() async {
        for batch in lastDismissed { store.update(batch) }
        lastDismissed = []
        await planning.reload()
    }

    func clearDismissUndo() {
        lastDismissed = []
    }

    // MARK: Running in the background

    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var runningID: UUID?
    @ObservationIgnored private var activeRunToken: UUID?

    /// Starts planning without blocking the view; the result arrives even if the user switches views.
    func start(scope: PlanScope, anchor: PlanDay, taskID: TaskID? = nil) {
        guard !isPlanning, running == nil else { return }
        let id = UUID()
        runningID = id
        running = Task { [weak self] in
            await self?.plan(scope: scope, anchor: anchor, taskID: taskID, fromPlanningUI: true)
            // A cancelled run must not clear a newer one.
            if self?.runningID == id {
                self?.running = nil
                self?.runningID = nil
            }
        }
    }

    /// "Abbrechen" while ChatGPT is still answering; nothing is stored.
    func cancel() {
        running?.cancel()
        running = nil
        runningID = nil
        activeRunToken = nil
        if isPlanning { state = .idle }
    }

    // MARK: Applying

    private struct ApplyResult {
        var resolved: Set<UUID> = []
        var applied: Int { resolved.count }
        var failures: [UUID: UnscheduledTask] = [:]
        var errors: [String] = []
        private(set) var hasWriteFailure = false
        var undo = AcceptUndo()

        // A missing prerequisite can show a notice without a write ever having been attempted.
        mutating func record(_ failure: ApplyError) {
            switch failure {
            case .unavailable(let message):
                errors.append(message)
            case .write(let message):
                hasWriteFailure = true
                errors.append(message)
            }
        }
    }

    static var needsLongerDayMessage: String { String(localized: "Übernimm zuerst die längere Arbeitszeit.") }

    /// Validates `suggestions` against fresh data, applies the valid ones and updates the batches.
    private func apply(_ suggestions: [PlanSuggestion]) async -> ApplyResult {
        var result = ApplyResult()
        let ruleIDs = Set(planning.suggestionBatches.filter { $0.origin == .rules }.flatMap(\.suggestions).map(\.id))
        let pendingChanges = Set(planning.suggestionBatches.flatMap(\.suggestions).filter { $0.kind == .dayChange }.map(\.id))

        // 1. Longer days and moves change the ground the other suggestions are checked on.
        for change in suggestions where change.kind == .dayChange {
            guard change.day >= planning.today, let start = change.startMinutes, let end = change.endMinutes else {
                result.failures[change.id] = UnscheduledTask(taskKey: change.taskKey, title: change.title,
                                                             reason: PlanViolation.Reason.inThePast.text)
                continue
            }
            result.undo.overrides.append((change.day, planning.planStore.override(on: change.day)))
            planning.planStore.setOverride(.hours(WorkHours(startMinutes: start, endMinutes: end)), on: change.day)
            result.resolved.insert(change.id)
        }
        for move in suggestions where move.kind == .move {
            guard let id = move.taskID, task(for: move) != nil, move.day > planning.today else {
                result.failures[move.id] = UnscheduledTask(taskKey: move.taskKey, title: move.title,
                                                           reason: PlanViolation.Reason.inThePast.text)
                continue
            }
            await planning.moveTask(id, to: move.day)
            if let done = planning.lastMove { result.undo.moves.append(done) }
            planning.clearMoveUndo()
            result.resolved.insert(move.id)
        }
        if !result.resolved.isEmpty { await planning.reload() }

        // 2. Blocks and work days, checked per day against the fresh data.
        let rest = suggestions.filter { $0.kind == .block || $0.kind == .assignment }
        if rest.contains(where: \.isStudyBlock) { await planning.studyCandidates.refresh(in: planning) }
        for (day, daySuggestions) in Dictionary(grouping: rest, by: \.day) {
            applyBlocks(daySuggestions, on: day, ruleIDs: ruleIDs, pendingChanges: pendingChanges, result: &result)
            let assignments = daySuggestions.filter { $0.kind == .assignment }
            if !assignments.isEmpty {
                let (valid, invalid) = recheck(assignments, scope: .week, day: day)
                result.failures.merge(invalid) { first, _ in first }
                for suggestion in valid {
                    let previous = suggestion.taskID.flatMap { planning.planStore.assignment(for: $0) }
                    if let error = applyAssignment(suggestion) { result.record(error) } else {
                        if let id = suggestion.taskID { result.undo.assignments.append((id, previous)) }
                        result.resolved.insert(suggestion.id)
                    }
                }
            }
        }
        await saveEstimates(for: suggestions.filter { result.resolved.contains($0.id) })

        updateBatches(planning.suggestionBatches, result: result)
        return result
    }

    private func applyBlocks(_ daySuggestions: [PlanSuggestion], on day: PlanDay, ruleIDs: Set<UUID>,
                             pendingChanges: Set<UUID>, result: inout ApplyResult) {
        var dayBlocks: [PlanSuggestion] = []
        for block in daySuggestions where block.kind == .block {
            if StudyBlockLink.matches(block.taskKey),
               !planning.allowsStudyBlock(block, in: ruleIDs) {
                result.failures[block.id] = UnscheduledTask(taskKey: block.taskKey, title: StudyBlock.title,
                                                           reason: String(localized: "Bitte prüfe den Lernplan erneut."))
            } else if ruleIDs.contains(block.id), planning.conflictsWithReservation(block) {
                result.failures[block.id] = UnscheduledTask(taskKey: block.taskKey, title: block.title,
                                                           reason: PlanningModel.reservationConflict)
            } else if let change = block.dependsOn, pendingChanges.contains(change), !result.resolved.contains(change) {
                result.errors.append(Self.needsLongerDayMessage)
            } else {
                dayBlocks.append(block)
            }
        }
        guard !dayBlocks.isEmpty else { return }
        // A day has one preview. Use its origin even for a single, manually adjusted block.
        let fromRules = dayBlocks.contains { ruleIDs.contains($0.id) }
        let (valid, invalid) = recheck(dayBlocks, scope: .day, day: day, forRulePlanner: fromRules)
        result.failures.merge(invalid) { first, _ in first }
        for suggestion in valid {
            let previous = fromRules ? suggestion.taskID.flatMap { planning.planStore.assignment(for: $0) } : nil
            switch applyBlock(suggestion) {
            case .success(let event):
                if fromRules, let id = suggestion.taskID { result.undo.assignments.append((id, previous)) }
                result.undo.createdBlocks.append(event)
                result.resolved.insert(suggestion.id)
            case .failure(let error):
                result.record(error)
            }
        }
    }

    private func updateBatches(_ batches: [SuggestionBatch], result: ApplyResult) {
        // Accepted ones leave the batch; failed ones move to "Nicht eingeplant" with their reason.
        // Suggestions that hit a write error (e.g. no plan calendar) stay for another try.
        for var batch in batches {
            let touched = batch.suggestions.map(\.id).filter { result.resolved.contains($0) || result.failures[$0] != nil }
            guard !touched.isEmpty else { continue }
            for id in touched {
                guard let entry = result.failures[id], !batch.unscheduled.contains(where: { $0.taskKey == entry.taskKey }) else { continue }
                batch.unscheduled.append(entry)
            }
            batch.suggestions.removeAll { touched.contains($0.id) }
            batch.revisionUndo = nil  // would bring accepted suggestions back
            store.update(batch)
        }
    }

    /// Checks suggestions of one day again with fresh data, independent of the selection rules.
    private func recheck(_ suggestions: [PlanSuggestion], scope: PlanScope, day: PlanDay,
                         forRulePlanner: Bool = false) -> (valid: [PlanSuggestion], invalid: [UUID: UnscheduledTask]) {
        let ids = Set(suggestions.compactMap(\.taskID))
        var input = makeInput(scope: scope, only: ids, forRulePlanner: forRulePlanner, on: day)
        if scope == .day {
            _ = planning.taskList.separateWaitingTasks(from: &input)
            if forRulePlanner { input.tasks += planning.studyCandidates.inputs(for: day, planning: planning) }
        } else {
            input.days = planning.days.compactMap(\.planInput)
        }
        var invalid: [UUID: UnscheduledTask] = [:]
        // A violation is keyed by task. Reject additional placements by suggestion ID before mapping the verdict.
        var seen: Set<String> = []
        let unique = suggestions.filter { suggestion in
            guard seen.insert(suggestion.taskKey).inserted else {
                invalid[suggestion.id] = UnscheduledTask(taskKey: suggestion.taskKey, title: suggestion.title,
                                                        reason: PlanViolation.Reason.duplicate.text)
                return false
            }
            return true
        }
        let output: PlanOutput = scope == .day
            ? .day(DayPlanOutput(blocks: unique.filter { !$0.isMovement }.map {
                PlanBlock(taskId: $0.taskKey, start: Self.time($0.startMinutes ?? 0), minutes: $0.minutes ?? 0, reason: $0.reason)
            }, unscheduled: [], risks: [], estimates: []))
            : .period(PeriodPlanOutput(assignments: unique.map {
                PlanAssignment(taskId: $0.taskKey, day: Self.dayString($0.day), reason: $0.reason)
            }, unscheduled: [], risks: [], estimates: []))
        // Moving the start does not choose a new duration. Only an explicit resize overrides the rule planner's share.
        let automatic = unique.compactMap { suggestion -> String? in
            guard forRulePlanner, !suggestion.isMovement else { return nil }
            if let original = suggestion.aiPosition, original.minutes != suggestion.minutes { return nil }
            return suggestion.taskKey
        }
        let (_, violations) = validate(output, input: input, enforcingDayEffortFor: Set(automatic))
        for violation in violations {
            guard let suggestion = unique.first(where: { $0.taskKey == violation.taskId }) else { continue }
            let remaining = forRulePlanner ? input.tasks.first { $0.id == violation.taskId }?.remainingMinutes : nil
            invalid[suggestion.id] = UnscheduledTask(taskKey: suggestion.taskKey, title: suggestion.title,
                                                     reason: violation.reason.text, adjustedRemainingMinutes: remaining)
        }
        let validBlocks = unique.filter { $0.kind == .block && !$0.isMovement && invalid[$0.id] == nil }
        for suggestion in unique where suggestion.isMovement {
            guard permitsMovement(suggestion, input: input, blocks: validBlocks) else {
                invalid[suggestion.id] = UnscheduledTask(taskKey: suggestion.taskKey, title: suggestion.title,
                                                        reason: DayPlanText.movementUnavailable)
                continue
            }
            input.days[0].hasMovement = true
        }
        return (suggestions.filter { invalid[$0.id] == nil }, invalid)
    }

    func permitsMovement(_ movement: PlanSuggestion, input: PlanInput, blocks: [PlanSuggestion]) -> Bool {
        guard let day = input.days.first, day.day == movement.day,
              let start = movement.startMinutes, let duration = movement.minutes else { return false }
        let occupied = blocks.compactMap { block -> Range<Int>? in
            guard let wall = block.startMinutes, let minutes = block.minutes, (1...1440).contains(minutes) else { return nil }
            let elapsed = day.elapsedMinutes(forWall: wall)
            return elapsed..<(elapsed + minutes)
        }
        return planning.settings.dayPlannerRules.movement.permits(startMinutes: start, minutes: duration,
                                                                  input: input, siblings: occupied)
    }

    private enum ApplyError: Error {
        case unavailable(String)
        case write(String)
    }

    private func applyBlock(_ suggestion: PlanSuggestion) -> Result<CalendarEvent, ApplyError> {
        guard planning.calendarStore.calendarAccessState == .fullAccess else {
            return .failure(.unavailable(String(localized: "Für Zeitblöcke braucht Tagwerk vollen Kalenderzugriff.")))
        }
        guard let startMinutes = suggestion.startMinutes, let minutes = suggestion.minutes else {
            return .failure(.unavailable(String(localized: "Die Aufgabe gibt es nicht mehr.")))
        }
        // Built from calendar fields, so days with a clock change keep the suggested time.
        var components = DateComponents(year: suggestion.day.year, month: suggestion.day.month, day: suggestion.day.day)
        components.hour = startMinutes / 60
        components.minute = startMinutes % 60
        guard let start = planning.calendar.date(from: components) else {
            return .failure(.unavailable(String(localized: "Die Uhrzeit ist ungültig.")))
        }
        do {
            if suggestion.isStudyBlock {
                let event = try planning.blocks.createStudyBlock(key: suggestion.taskKey, start: start, minutes: minutes)
                planning.studyCandidates.remove(suggestion.taskKey)
                return .success(event)
            }
            if suggestion.isMovement {
                return .success(try planning.blocks.createMovement(on: suggestion.day, start: start, minutes: minutes))
            }
            guard let task = task(for: suggestion) else {
                return .failure(.unavailable(String(localized: "Die Aufgabe gibt es nicht mehr.")))
            }
            return .success(try planning.blocks.createBlock(for: task, start: start, minutes: minutes))
        } catch {
            return .failure(.write(TaskListModel.message(for: error)))
        }
    }

    /// Sets the work day; future blocks move along, as when planning by hand (accepting is the user's decision).
    private func applyAssignment(_ suggestion: PlanSuggestion) -> ApplyError? {
        guard let id = suggestion.taskID, task(for: suggestion) != nil else {
            return .unavailable(String(localized: "Die Aufgabe gibt es nicht mehr."))
        }
        do {
            try planning.blocks.moveFutureBlocks(of: id, to: suggestion.day, after: planning.now())
        } catch {
            return .write(TaskListModel.message(for: error))
        }
        planning.planStore.assign(id, to: suggestion.day)
        return nil
    }

    /// Stores the model's estimates locally for accepted tasks without effort; GitHub estimates would be a
    /// Project field (a source) and are left out.
    private func saveEstimates(for accepted: [PlanSuggestion]) async {
        let estimates = planning.suggestionBatches.reduce(into: [String: Int]()) { $0.merge($1.estimates) { first, _ in first } }
        for suggestion in accepted {
            guard let minutes = estimates[suggestion.taskKey], let task = task(for: suggestion),
                  task.estimateMinutes == nil, !task.id.source.isRemote,
                  let provider = planning.taskList.provider(for: task.id.source) else { continue }
            var edit = TaskEdit()
            edit.estimateMinutes = .set(minutes)
            if let saved = try? await provider.apply(edit, to: task.id, expectedVersion: task.version) {
                planning.taskList.didSave(saved)
            }
        }
    }

    // MARK: Model call

    private func answer(model: String, scope: PlanScope, input: [InputItem], usesExpectedMinutes: Bool = false,
                        estimateLoads: Bool = false) async throws -> String {
        let schema = scope == .day ? (name: "day_plan", schema: AIPlanSchemas.dayPlanSchema(includesLoadEstimates: estimateLoads))
                                   : (name: "period_plan", schema: AIPlanSchemas.periodPlanSchema)
        let instructions = Self.instructions(scope, longerDays: longerDays(), language: language(),
                                             usesExpectedMinutes: usesExpectedMinutes, dayRules: planning.settings.dayPlannerRules)
            + Self.preferenceText(preferences())
            + (estimateLoads ? "\nSchätze den Anspruch nur für Aufgaben ohne load. Gib taskId und level in loads zurück." : "")
        return try await responseText(model: model, instructions: instructions, input: input, schema: schema)
    }

    private func responseText(model: String, instructions: String, input: [InputItem],
                              schema: (name: String, schema: Data)) async throws -> String {
        var text = ""
        var completed = false
        for try await event in responder.respond(model: model, instructions: instructions, input: input,
                                                  tools: [], jsonSchema: schema) {
            switch event {
            case .textDelta(let delta): text += delta
            case .completed: completed = true
            case .functionCall: break
            }
        }
        // "Abbrechen" ends the stream early: a partial answer is never used.
        try Task.checkCancellation()
        guard completed else { throw ChatGPTError.incomplete }
        return text
    }

    /// Estimates only missing ratings after an explicit tap. There is no calendar payload or write.
    func estimateTaskLoads(only keys: Set<String>? = nil, isOnline: Bool) async {
        guard planning.settings.aiLoadRatingEnabled, !isEstimatingTaskLoads else { return }
        guard isOnline else {
            taskLoadNotice = String(localized: "Ohne Internetverbindung ist keine KI-Schätzung möglich.")
            return
        }
        let ratings = planning.settings.dayPlannerSettings
        let stored = planning.taskLoads.all()
        let tasks = planning.taskList.items.filter { task in
            !task.isCompleted && (keys?.contains(task.id.key) ?? true)
                && ratings.rating(inContainer: task.container.id, stored: stored[task.id]) == nil
        }
        guard !tasks.isEmpty else {
            taskLoadNotice = String(localized: "Für alle offenen Aufgaben liegt bereits ein Anspruch vor.")
            return
        }
        isEstimatingTaskLoads = true
        taskLoadNotice = nil
        defer { isEstimatingTaskLoads = false }

        struct Input: Encodable {
            let id: String
            let title: String
            let minutes: Int?
            let priority: String?
            let due: DueDate?
        }
        struct Output: Decodable { let loads: [PlanLoadEstimate] }
        let payload = tasks.map { task in
            Input(id: task.id.key, title: task.title, minutes: task.estimateMinutes,
                  priority: task.priority?.label, due: task.due)
        }
        do {
            let text = String(decoding: try JSONEncoder().encode(payload), as: UTF8.self)
            let model = try await model()
            guard planning.settings.aiLoadRatingEnabled else { return }
            let response = try await responseText(
                model: model,
                instructions: "Schätze den kognitiven Anspruch der Aufgaben als low, medium oder high. Nenne nur taskId und level.",
                input: [.user(text)], schema: ("task_loads", AIPlanSchemas.taskLoadSchema))
            let output = try JSONDecoder().decode(Output.self, from: Data(response.utf8))
            guard planning.settings.aiLoadRatingEnabled else { return }
            saveTaskLoads(output.loads, allowed: Set(payload.map(\.id)))
            taskLoadNotice = String(localized: "Anspruchsschätzung abgeschlossen.")
            await planning.reload()
        } catch is CancellationError {
            return
        } catch let error as ChatGPTError {
            taskLoadNotice = error.userMessage
        } catch {
            taskLoadNotice = Self.invalidAnswerMessage
        }
    }

    private func saveTaskLoads(_ estimates: [PlanLoadEstimate], allowed: Set<String>) {
        let settings = planning.settings.dayPlannerSettings
        guard settings.aiRatingEnabled else { return }
        let stored = planning.taskLoads.all()
        let open = Dictionary(planning.taskList.items.filter { !$0.isCompleted }.map { ($0.id.key, $0) },
                              uniquingKeysWith: { first, _ in first })
        var seen: Set<String> = []
        for estimate in estimates where allowed.contains(estimate.taskId) && seen.insert(estimate.taskId).inserted {
            guard let task = open[estimate.taskId],
                  settings.rating(inContainer: task.container.id, stored: stored[task.id]) == nil else { continue }
            planning.taskLoads.setEstimate(estimate.level, for: task.id)
        }
    }

    private func decode(_ text: String, scope: PlanScope) throws -> PlanOutput {
        try PlanOutput.decode(Data(text.utf8), scope: scope)
    }

    static func instructions(_ scope: PlanScope, longerDays: LongerDays = .forDeadlines, language: VoiceLanguage,
                             usesExpectedMinutes: Bool = false, dayRules: DayPlannerRules = .standard) -> String {
        // Only when a task carries the field, so the text of a plan without measurements stays as it was.
        let expected = usesExpectedMinutes ? """
             expectedMinutes: erwarteter Aufwand aus bisherigen Messungen der Person; plane Blöcke mit diesem Wert \
            statt minutes.
            """ : ""
        let longer: String = switch longerDays {
        case .never: "(b) Schlage keine längeren Tage vor (dayChanges bleibt leer)."
        case .forDeadlines: """
            (b) Passen danach Aufgaben mit P1 oder mit Fälligkeit, Deadline oder latestStart bis übermorgen nicht, \
            schlage einen längeren Tag vor (dayChanges, neuer Beginn und neues Ende in Schritten von 30 Minuten) bis \
            normalMaximumHours Stunden Arbeitszeit. (c) Bis emergencyMaximumHours Stunden oder an einem freien Tag nur, \
            wenn eine Frist innerhalb von 24 Stunden sonst reißt; dann sagt der Grund das ausdrücklich.
            """
        case .emergencyOnly: """
            (b) Längere Tage (dayChanges) nur, wenn eine Frist innerhalb von 24 Stunden sonst reißt, bis \
            emergencyMaximumHours Stunden; der Grund sagt das ausdrücklich.
            """
        }
        let common = """
        Du planst die Arbeit einer Person in der App Tagwerk. Antworte nur im vorgegebenen Format, Begründungen \
        kurz und auf \(language.promptName). taskId ist immer die id der Aufgabe. Die Aufgaben stehen in der Reihenfolge ihrer \
        Wichtigkeit (überfällig, heute, P1, nach Termin).
        Regeln, in dieser Reihenfolge:
        1. Ist eine Aufgabe überfällig oder bis übermorgen fällig, geht sie vor; sonst P1 vor P2 vor allem anderen.
        2. Große Aufwände werden verteilt: remainingMinutes ist der offene Aufwand, latestStart der späteste Tag, \
        an dem die Arbeit beginnen muss, sessionMinutes der Anteil für einen Tag. Plane für solche Aufgaben einen \
        Block von sessionMinutes, sobald latestStart erreicht oder überschritten ist, auch bei niedriger Priorität.
        3. Ein Block je Aufgabe und Tag, Dauer = remainingMinutes (oder sessionMinutes, oder deine Schätzung in \
        estimates), mindestens 15 Minuten.\(expected)
        4. Ist es zu voll, in dieser Reihenfolge: (a) Aufgaben mit P3 oder ohne Priorität, die erst nach dem Zieltag \
        fällig sind, auf einen Zieltag mit freier Zeit verschieben (moves); nie P1 oder Wichtiges. \(longer) \
        (d) Der Rest steht mit konkretem Grund in unscheduled.
        5. summary: immer ein bis zwei Sätze – was zählt, was wartet, ob vorgearbeitet wird; nenne omittedCount, \
        wenn es größer als 0 ist.
        """
        switch scope {
        case .day:
            return common + """

            Tagesplan: Der geplante Tag ist days[0]; er kann nach dem Tag in now liegen (dann gelten seine ganzen \
            freeSlots, und Aufgaben mit plannedDay vor days[0] sind liegen geblieben). \
            Nutze nur freeSlots des Tages; rechne keine eigenen Lücken. Zuerst Blöcke für Aufgaben, die \
            schon auf dem Tag liegen (plannedDay), dann die übrigen in Listenreihenfolge. Jeder P1, der in eine freie \
            Lücke passt, bekommt einen Block; passt keiner, steht er mit Grund in unscheduled. Ist Luft, ziehe \
            Aufgaben der nächsten Tage vor und sage das. laterDays sind nur Ziele für moves. Zeiten und Fristen gehen vor.
            """ + Self.varietyInstructions(dayRules)
        case .week, .month:
            return common + """

            Wochen- und Monatsplan: Ordne Aufgaben ohne plannedDay Arbeitstagen zu (assignments, day im Format \
            YYYY-MM-DD, nur Tage aus days, freeMinutes beachten). Aufgaben mit plannedDay liegen auf überbuchten \
            Tagen; sie darfst du nur per moves auf andere Tage verschieben.
            """
        }
    }

    private static func varietyInstructions(_ rules: DayPlannerRules) -> String {
        guard rules.variety != .off else { return "" }
        let pause = rules.recoveryMinutes > 0
            ? "Wenn es passt, lass nach einem Fokusabschnitt \(rules.recoveryMinutes) Minuten zur Erholung frei."
            : "Mindestens \(DayPlannerConstants.defaultSeparationMinutes) freie Minuten gelten als Erholung."
        return """

        Abwechslung: load ist der Anspruch einer Aufgabe (low, medium, high). Hoher Anspruch zählt voll,
        mittlerer zur Hälfte. Niedriger Anspruch unterbricht einen Fokusabschnitt. Fehlt load, ist die Aufgabe neutral.
        Die Fokuslänge beträgt \(rules.focusMinutes) Minuten. Vermeide längere Folgen, soweit Zeiten und Fristen das zulassen.
        Jede angefangene Viertelstunde über der Fokuslänge wiegt so viel wie \(rules.variety.weight) umgekehrt angeordnete Aufgabenpaare.
        Zwei Aufgaben mit hohem Anspruch dürfen aufeinander folgen. \(pause)
        """
    }

    /// The user's standing preferences as a paragraph of the instructions; empty without any.
    static func preferenceText(_ preferences: [String]) -> String {
        let lines = preferences.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return "" }
        return "\nVorgaben der Person, beachte sie:\n" + lines.map { "- \($0)" }.joined(separator: "\n")
    }

    /// The next two working days within five calendar days: move targets of a day plan.
    func laterDays(after anchor: PlanDay) async -> [PlanInputDay] {
        let calendar = planning.calendar
        let candidates = await planning.planInputs(in: anchor.adding(days: 1, calendar: calendar)...anchor.adding(days: 5, calendar: calendar))
        return Array(candidates.filter { $0.hours.map { $0.minutes > 0 } ?? false }.prefix(2))
    }

    /// Open suggestions the user moved by hand in the batches a new plan of `scope` over `days` replaces.
    private func pinnedSuggestions(replacedBy scope: PlanScope, days: Set<PlanDay>) -> [PlanSuggestion] {
        store.batches()
            .filter { ($0.scope == .day) == (scope == .day) && $0.days.contains(where: days.contains) }
            .flatMap(\.suggestions)
            .filter { suggestion in
                // Only while the task is still open; a finished task's suggestion goes with the old plan.
                suggestion.isMovedByUser && planning.taskList.items.contains { $0.id.key == suggestion.taskKey && !$0.isCompleted }
            }
    }

    /// Tasks with an open block or move suggestion on another future day: a new day plan leaves them out, so they
    /// are not suggested twice. Suggestions for today do not count (plan-tomorrow, decision 7), nor do the day
    /// batches this plan replaces (same rule as `SuggestionStore.replace`).
    private func suggestedElsewhere(than day: PlanDay) -> Set<TaskID> {
        let today = planning.today
        let kept = store.batches().filter { !($0.scope == .day && $0.days.contains(day)) }
        return Set(kept.flatMap(\.suggestions).filter { suggestion in
            (suggestion.kind == .block || suggestion.kind == .move) && suggestion.day != day && suggestion.day > today
        }.compactMap(\.taskID))
    }

    static func violationMessage(_ violations: [PlanViolation], warnings: [DayPlanWarning] = []) -> String {
        let lines = violations.map { "- \($0.taskId): \($0.reason.text)" }.joined(separator: "\n")
        let advice = warnings.compactMap { warning -> String? in
            if case .unratedShare = warning { return nil }
            return "- " + DayPlanText.warning(warning) { $0 }
        }.joined(separator: "\n")
        let softRules = advice.isEmpty ? "" : "\nOptionale Hinweise zur Abwechslung (Zeiten und Fristen gehen vor):\n" + advice
        return "Diese Vorschläge verletzen die Regeln:\n\(lines)\(softRules)\nKorrigiere den Plan und antworte wieder vollständig im vorgegebenen Format."
    }

    private func dayAssessment(_ output: PlanOutput, input: PlanInput, loads: LoadContext,
                               rules: DayPlannerRules) -> PlanAssessment? {
        guard case .day(let day) = output else { return nil }
        return PlanValidator.assess(day, input: input, loads: loads, rules: rules)
    }

    private func dayLoadContext(input: PlanInput, pinned: [PlanSuggestion]) -> LoadContext {
        guard input.scope == .day, let day = input.days.first,
              let plan = planning.days.first(where: { $0.day == day.day }) else { return LoadContext() }
        let ratings = planning.settings.dayPlannerSettings
        let stored = planning.taskLoads.all()
        let tasks = Dictionary(planning.taskList.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let start = day.day.startDate(in: planning.calendar)
        let dayLength = day.day.dayLengthMinutes(in: planning.calendar)
        var fixed = plan.blocks.compactMap { event -> FixedBlock? in
            let lower = max(0, Int(event.start.timeIntervalSince(start) / 60))
            let upper = min(dayLength, Int(event.end.timeIntervalSince(start) / 60))
            guard lower < upper else { return nil }
            let id = plan.links[event.id] ?? event.url.flatMap(TaskLinkURL.parse)
            let load = id.flatMap { tasks[$0] }.flatMap { task in
                ratings.rating(inContainer: task.container.id, stored: stored[task.id])?.level
            }
            return FixedBlock(range: lower..<upper, load: load)
        }
        for suggestion in pinned where suggestion.kind == .block && suggestion.day == day.day {
            guard let start = suggestion.startMinutes, let minutes = suggestion.minutes, minutes > 0 else { continue }
            let elapsed = day.elapsedMinutes(forWall: start)
            fixed.append(FixedBlock(range: elapsed..<(elapsed + minutes), load: suggestion.load))
        }
        let taskLoads = Dictionary(input.tasks.compactMap { task in task.ratedLoad.map { (task.id, $0.level) } },
                                   uniquingKeysWith: { first, _ in first })
        return LoadContext(taskLoads: taskLoads, fixedBlocks: fixed)
    }

    // MARK: Input and batches

    func makeInput(scope: PlanScope, only: Set<TaskID>?, lookahead: Set<PlanDay> = [], excluding: Set<TaskID> = [],
                   forRulePlanner: Bool = false, on day: PlanDay? = nil) -> PlanInput {
        let today = planning.today
        let targetDay = day ?? planning.anchor
        let days = planning.days.compactMap(\.planInput).filter { day in
            switch scope {
            case .day: day.day == targetDay
            case .week: day.day >= today
            case .month: day.day >= today && day.day.month == planning.anchor.month && day.day.year == planning.anchor.year
            }
        }
        let everything = PlanDay(year: 1, month: 1, day: 1)...PlanDay(year: 9999, month: 12, day: 31)
        let now = planning.now()
        let dayStart = today.startDate(in: planning.calendar)
        // Repeating tasks take part with their effort of the planned day (their time is reserved for them).
        let effortDay = scope == .day ? max(today, targetDay) : today
        var blocked = planning.blockedMinutesByTask
        // Resting waiting tasks are not planned (WA10a); their person and note are not part of any TaskItem sent here.
        let tasks = planning.activePlanningTasks.map { task -> TaskItem in
            guard let recurring = planning.recurringItem(for: task, on: effortDay) else { return task }
            if effortDay != today {
                blocked[task.id] = planning.loadedBlockedMinutes(of: task.id, on: effortDay)
            }
            var copy = task
            copy.estimateMinutes = recurring.minutes > 0 ? recurring.minutes : task.estimateMinutes
            return copy
        }
        var input = makePlanInput(
            scope: scope, days: days, tasks: tasks,
            assignments: planning.planStore.assignments(in: everything), anchors: deadlineAnchors(),
            today: today, nowMinutes: Int(now.timeIntervalSince(dayStart) / 60),
            timeZoneID: planning.calendar.timeZone.identifier, defaultTaskMinutes: planning.defaultTaskMinutes,
            only: only,
            excluding: excluding,
            lookaheadDays: workAhead() ? lookahead : [],
            blockedMinutes: blocked,
            // Once today's working time is over, the plan of the next planning day may take today's leftovers and
            // work due today (decision 6); the re-check on accepting uses the same rule.
            earliestWorkDay: scope == .day && planning.isTodayOver && targetDay == planning.nextPlanDay
                ? planning.nextPlanDay : nil,
            expectedMinutes: forRulePlanner && !planning.settings.effortHistoryInPlanning ? [:] : expectedMinutes(tasks),
            applyHistoryToDay: forRulePlanner,
            calendar: planning.calendar
        )
        if scope == .day {
            let ratings = planning.settings.dayPlannerSettings
            let stored = planning.taskLoads.all()
            let tasksByKey = Dictionary(tasks.map { ($0.id.key, $0) }, uniquingKeysWith: { first, _ in first })
            for index in input.tasks.indices {
                guard let task = tasksByKey[input.tasks[index].id] else { continue }
                input.tasks[index].ratedLoad = ratings.rating(inContainer: task.container.id, stored: stored[task.id])
            }
        }
        return input
    }

    /// Deadline events (deadline calendars and marked events) linked to a task are that task's anchor (§11.7).
    private func deadlineAnchors() -> [TaskID: DueDate] {
        planning.deadlineAnchors(for: planning.days.flatMap(\.deadlines)) { planning.linkedTask(eventID: $0)?.id }
    }

    private func makeBatch(scope: PlanScope, input: PlanInput, output: PlanOutput, violations: [PlanViolation]) -> SuggestionBatch {
        let titles = Dictionary(input.tasks.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        let loads = Dictionary(input.tasks.compactMap { task in task.ratedLoad.map { (task.id, $0.level) } },
                               uniquingKeysWith: { first, _ in first })
        func title(_ key: String) -> String { titles[key] ?? key }
        var suggestions: [PlanSuggestion] = []
        var unscheduled: [UnscheduledTask] = []
        var risks: [String] = []
        var estimates: [PlanEstimate] = []
        switch output {
        case .day(let plan):
            let day = input.days.first?.day ?? planning.anchor
            suggestions = plan.blocks.compactMap { block in
                guard let start = Self.minutes(block.start) else { return nil }
                return PlanSuggestion(id: UUID(), kind: .block, taskKey: block.taskId, title: title(block.taskId), day: day,
                                      startMinutes: start, minutes: block.minutes, reason: block.reason, load: loads[block.taskId])
            }
            unscheduled = plan.unscheduled.map { UnscheduledTask(taskKey: $0.taskId, title: title($0.taskId), reason: $0.reason) }
            risks = plan.risks
            estimates = plan.estimates
        case .period(let plan):
            suggestions = plan.assignments.compactMap { assignment in
                guard let day = Self.planDay(assignment.day) else { return nil }
                return PlanSuggestion(id: UUID(), kind: .assignment, taskKey: assignment.taskId, title: title(assignment.taskId),
                                      day: day, startMinutes: nil, minutes: nil, reason: assignment.reason)
            }
            unscheduled = plan.unscheduled.map { UnscheduledTask(taskKey: $0.taskId, title: title($0.taskId), reason: $0.reason) }
            risks = plan.risks
            estimates = plan.estimates
        }
        let (summary, moves, dayChanges): (String, [PlanMove], [PlanDayChange]) = switch output {
        case .day(let plan): (plan.summary, plan.moves, plan.dayChanges)
        case .period(let plan): (plan.summary, plan.moves, plan.dayChanges)
        }
        // Longer days (issue #72): blocks in the added time depend on them (mockup AB1).
        for change in dayChanges {
            guard let day = Self.planDay(change.day), let start = Self.minutes(change.start), let end = Self.minutes(change.end) else { continue }
            let suggestion = PlanSuggestion(id: UUID(), kind: .dayChange, taskKey: "day:\(change.day)",
                                            title: Self.dayChangeTitle(day: day, start: start, end: end, calendar: planning.calendar),
                                            day: day, startMinutes: start, minutes: nil, reason: change.reason, endMinutes: end)
            let original = input.days.first { $0.day == day }?.hours
            for index in suggestions.indices where suggestions[index].kind == .block && suggestions[index].day == day {
                guard let blockStart = suggestions[index].startMinutes else { continue }
                let blockEnd = blockStart + (suggestions[index].minutes ?? 0)
                if original.map({ blockStart < $0.startMinutes || blockEnd > $0.endMinutes }) ?? true {
                    suggestions[index].dependsOn = suggestion.id
                }
            }
            suggestions.insert(suggestion, at: 0)
        }
        // Moves away from a full day ("↷").
        let planned = Dictionary(input.tasks.map { ($0.id, $0.plannedDay) }, uniquingKeysWith: { first, _ in first })
        for move in moves {
            guard let day = Self.planDay(move.day) else { continue }
            suggestions.append(PlanSuggestion(id: UUID(), kind: .move, taskKey: move.taskId, title: title(move.taskId), day: day,
                                              startMinutes: nil, minutes: nil, reason: move.reason,
                                              fromDay: (planned[move.taskId] ?? nil) ?? input.days.first?.day))
        }
        for violation in violations where titles[violation.taskId] != nil
            && !unscheduled.contains(where: { $0.taskKey == violation.taskId })
            && !suggestions.contains(where: { $0.taskKey == violation.taskId }) {
            unscheduled.append(UnscheduledTask(taskKey: violation.taskId, title: title(violation.taskId),
                                               reason: violation.reason.text))
        }
        return SuggestionBatch(id: UUID(), scope: scope, days: input.days.map(\.day), createdAt: planning.now(),
                               suggestions: suggestions, unscheduled: unscheduled, risks: risks,
                               estimates: Dictionary(estimates.map { ($0.taskId, $0.minutes) }, uniquingKeysWith: { first, _ in first }),
                               summary: summary.isEmpty ? nil : summary)
    }

    private func task(for suggestion: PlanSuggestion) -> TaskItem? {
        guard let task = planning.taskList.items.first(where: { $0.id.key == suggestion.taskKey }) else { return nil }
        return planning.confirmedPlanningTask(task)
    }

    // MARK: Formats

    /// "Mi bis 20:00 arbeiten · +2 h" or, on a day off, "Sa arbeiten · 14:00 bis 17:00" (mockups AO1, FT1).
    static func dayChangeTitle(day: PlanDay, start: Int, end: Int, calendar: Calendar) -> String {
        let weekday = day.startDate(in: calendar).formatted(.dateTime.weekday(.abbreviated))
        let from = DateText.time(minutes: start, calendar: calendar), to = DateText.time(minutes: end, calendar: calendar)
        return String(localized: "\(weekday) \(from) bis \(to) arbeiten")
    }

    nonisolated static func minutes(_ time: String) -> Int? {
        let parts = time.split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...24).contains(hour), (0...59).contains(minute), hour * 60 + minute <= 24 * 60 else { return nil }
        return hour * 60 + minute
    }

    nonisolated static func time(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    nonisolated static func dayString(_ day: PlanDay) -> String { String(format: "%04d-%02d-%02d", day.year, day.month, day.day) }

    nonisolated static func planDay(_ text: String) -> PlanDay? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        // Only real calendar days ("2026-02-30" is none).
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(identifier: "UTC") ?? .current
        let components = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard (1...12).contains(parts[1]), (1...31).contains(parts[2]), components.isValidDate(in: gregorian) else { return nil }
        return PlanDay(year: parts[0], month: parts[1], day: parts[2])
    }

    /// "3 Vorschläge übernommen, 1 passt nicht mehr.": one sentence per case, so that translations can inflect it.
    private static func partialAcceptNotice(applied: Int, failed: Int) -> String {
        let accepted = String(localized: "\(applied) Vorschläge übernommen")
        let rest = failed == 1 ? String(localized: "1 passt nicht mehr") : String(localized: "\(failed) passen nicht mehr")
        return "\(accepted), \(rest)."
    }
}
