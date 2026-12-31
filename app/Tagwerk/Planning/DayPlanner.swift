import CryptoKit
import Foundation
import Observation
import TagwerkCore
import TagwerkTelemetry

/// The rule-based day planner of the app (day planner design §5 to §8): it builds the request for the pure function `planDay`,
/// keeps the result as a preview (a suggestion batch with `origin == .rules`), writes the blocks only on "Anwenden" and takes
/// them back on "Rückgängig".
///
/// **Nothing here runs by itself.** `propose(day:trigger:)` and `recompute(day:trigger:)` need a `UserTap`, a value that only the
/// planning bar of the day can make. No view appearing, no data change, no notification and no background task reaches them
/// (design §6); the guard test reads the sources to check that. The planner needs neither the network nor the AI: applying and
/// taking back go through the calls of the suggestion store and the plan calendar only.
@MainActor
@Observable
final class DayPlanner {
    /// What "Anwenden" did, for the line under the bar: how many placements became blocks and which did not.
    struct ApplyOutcome: Equatable {
        var applied: Int
        var total: Int
        /// The placements that failed the check against fresh data (`code == "failedOnApply"`).
        var failed: [UnscheduledTask]

        var announcement: String {
            if applied > 0, applied == total { return DayPlanText.appliedAnnouncement }
            let count = DayPlanText.appliedCount(applied: applied, total: total)
            guard let first = failed.first else { return count }
            return [count, first.title, first.reason].joined(separator: ", ")
        }
    }

    /// The state of an applied plan on the day, read from the calendar as it is now.
    struct AppliedStatus: Equatable {
        var appliedAt: Date
        var total: Int
        /// Blocks still where the plan put them.
        var unchanged: Int
        /// Blocks of the plan that the person moved or resized.
        var changed: Int
        /// The tasks of the changed blocks.
        var changedTaskKeys: Set<String>
    }

    @ObservationIgnored let planning: PlanningModel
    @ObservationIgnored let planner: AIPlanner
    @ObservationIgnored let store: SuggestionStore

    /// How often `planDay` ran. Only the tests look at it: it has to stay 0 until somebody taps (design §6.2).
    private(set) var runCount = 0
    private(set) var isPlanning = false
    private(set) var isUndoing = false
    /// The result of the last "Anwenden", until the next plan, undo or discard.
    private(set) var lastApply: ApplyOutcome?
    /// The line after "Rückgängig" ("Plan zurückgenommen · 1 geänderter Block bleibt").
    private(set) var lastUndoNotice: String?
    /// What the last tap could not do, as text.
    private(set) var notice: String?

    init(planning: PlanningModel, planner: AIPlanner, store: SuggestionStore) {
        self.planning = planning
        self.planner = planner
        self.store = store
    }

    private var settings: AppSettings { planning.settings }

    // MARK: Planning (only on a tap)

    /// "Tag planen": computes the proposal for `day` and keeps it as the open suggestion batch of the day (it replaces an
    /// older one). Nothing is written to the calendar.
    func propose(day: PlanDay, trigger: UserTap) async {
        _ = trigger
        await run(day: day, recompute: false)
    }

    /// "Neu berechnen" in an open preview: plans again with the suggestions the person moved as fixed blocks and without the
    /// tasks the person rejected.
    func recompute(day: PlanDay, trigger: UserTap) async {
        _ = trigger
        await run(day: day, recompute: true)
    }

    private func run(day: PlanDay, recompute: Bool) async {
        guard !isPlanning else { return }
        isPlanning = true
        let measurement = AppTelemetry.client.begin()
        var outcome = TelemetryOutcome.dayEmpty
        defer {
            isPlanning = false
            measurement?.finish(Task.isCancelled ? .dayCancelled : outcome)
        }
        lastApply = nil
        lastUndoNotice = nil
        notice = nil
        await planning.reload()
        if day == planning.today { await planning.studyCandidates.refresh(in: planning) }
        guard let plan = planning.days.first(where: { $0.day == day }), planning.scope == .day, planning.anchor == day,
              !plan.isPast, !plan.capacity.isDayOff, plan.planInput != nil else {
            notice = DayPlanText.noBlocksHint
            return
        }
        let study = planning.studyCandidates.inputs(for: day, planning: planning)
        let studyKeys = Set(study.map(\.id))
        let previous = openBatch(on: day)
        var pinned: [PlanSuggestion] = []
        var rejected: [UnscheduledTask] = []
        if recompute, let previous {
            pinned = previous.suggestions.filter {
                $0.kind == .block && $0.isMovedByUser && (!$0.isStudyBlock || studyKeys.contains($0.taskKey))
            }
            if pinned.contains(where: { planning.conflictsWithReservation($0) }) {
                notice = PlanningModel.reservationConflict
                return
            }
            rejected = previous.unscheduled.filter {
                $0.code == UnscheduledCode.rejectedByUser && !StudyBlockLink.matches($0.taskKey)
            }
        }
        let excluded = Set(pinned.map(\.taskKey) + rejected.map(\.taskKey))
        let keys = candidateKeys(in: plan).union(excluded)
        guard var request = makeRequest(plan: plan, keys: keys, pinned: pinned) else { return }
        // Keep the user's decisions fixed, but resolve their effort from the same snapshot as the other tasks.
        let fixedTasks = extractFixedTasks(excluded, from: &request)
        for index in rejected.indices {
            let task = fixedTasks[rejected[index].taskKey]
            rejected[index].adjustedRemainingMinutes = task?.remainingMinutes
        }
        if excluded.contains(MovementRule.key(for: day)) { request.input.days[0].hasMovement = true }
        let waiting = planning.taskList.separateWaitingTasks(from: &request.input)
        let extras = waiting.isEmpty ? Set<String>() : addUnassigned(to: &request, plan: plan, excluding: keys)
        runCount += 1
        let work = request
        let capacity = planning.localCapacity(plan)
        let free = capacity.remainingMinutes ?? capacity.freeMinutes
        let proposal = await Task.detached(priority: .userInitiated) {
            var primary = work
            primary.input.tasks.removeAll { extras.contains($0.id) }
            var result = planDay(primary)
            guard !extras.isEmpty else { return result }

            // Fill only the remaining gaps. Even a high-priority extra cannot displace the day's work.
            var fill = work
            fill.input.tasks.removeAll { !extras.contains($0.id) }
            fill.rules.movement.isEnabled = false
            for placement in result.placements {
                let range = placement.start..<placement.end
                fill.input.days[0].blocks.append(range)
                fill.loads.fixedBlocks.append(FixedBlock(range: range, load: placement.load))
            }
            let count = result.placements.filter { $0.reason != .recovery }.count
            let limit = max(0, SuggestionBatch.alternativeLimit(freeMinutes: free) - count)
            if limit > 0 {
                result.placements += planDay(fill).placements.prefix(limit)
            }
            return result
        }.value

        var titles = Dictionary(request.input.tasks.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        let tasks = Dictionary(request.input.tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard let inputDay = request.input.days.first else { return }
        guard inputDay.reservation == planning.experiments.buffer(on: day),
              study == planning.studyCandidates.inputs(for: day, planning: planning) else {
            notice = String(localized: "Die freie Zeit hat sich geändert. Bitte plane den Tag erneut.")
            return
        }
        titles[MovementRule.key(for: day)] = DayPlanText.movement
        var suggestions = pinned.map { suggestion -> PlanSuggestion in
            var kept = suggestion
            kept.dependsOn = nil
            kept.previousPosition = nil
            let adjusted = fixedTasks[suggestion.taskKey]?.expectedMinutes
            if kept.adjustedTotalMinutes != nil || adjusted != nil {
                kept.placementReason = kept.placementReason ?? kept.reason
                kept.adjustedTotalMinutes = adjusted
                kept.reason = DayPlanText.manualBlockReason(adjusted: adjusted != nil)
            }
            return kept
        }
        for placement in proposal.placements {
            let task = tasks[placement.taskKey]
            let reason = DayPlanText.reason(for: placement, endMinutes: inputDay.wallMinutes(forElapsed: placement.end),
                                            deadlineMinutes: task.flatMap(Self.deadlineMinutes),
                                            recoveryMinutes: request.rules.recoveryMinutes, calendar: planning.calendar,
                                            movement: request.rules.movement)
            suggestions.append(PlanSuggestion(
                id: UUID(), kind: .block, taskKey: placement.taskKey, title: titles[placement.taskKey] ?? placement.taskKey, day: day,
                startMinutes: inputDay.wallMinutes(forElapsed: placement.start), minutes: placement.minutes,
                reason: DayPlanText.explainEffort(reason, adjusted: task?.expectedMinutes != nil),
                reasonCode: placement.reason.rawValue, load: placement.load, adjustedTotalMinutes: task?.expectedMinutes,
                placementReason: task?.expectedMinutes == nil ? nil : reason))
        }
        suggestions.sort { ($0.startMinutes ?? 0) < ($1.startMinutes ?? 0) }
        let leftOver = proposal.leftOver.map { entry in
            let task = tasks[entry.taskKey]
            let reason = DayPlanText.explainEffort(DayPlanText.leftOver(entry.reason), adjusted: task?.expectedMinutes != nil)
            return UnscheduledTask(taskKey: entry.taskKey, title: titles[entry.taskKey] ?? entry.taskKey, reason: reason,
                                   code: entry.reason.code, adjustedRemainingMinutes: task?.remainingMinutes)
        }
        var batch = SuggestionBatch(id: UUID(), scope: .day, days: [day], createdAt: planning.now(), suggestions: suggestions,
                                    unscheduled: rejected + leftOver, risks: [], estimates: [:], origin: .rules,
                                    warnings: proposal.warnings)
        if !pinned.isEmpty || !extras.isEmpty, let all = makeRequest(plan: plan, keys: Set(batch.taskKeys), pinned: []) {
            // With fixed suggestions the stretches cross them: the warnings come from the check of the whole batch.
            batch.warnings = warnings(of: batch, request: all, inheriting: proposal.warnings)
        }
        batch.waitingKeys = waiting
        batch.basis = signature(of: plan, request: request, fixedTasks: fixedTasks)
        store.replace(with: batch)
        if !proposal.placements.isEmpty { outcome = .dayGenerated }
        await planning.reload()
        if batch.isEmpty { notice = DayPlanText.noBlocksHint }
    }

    // MARK: The request

    /// Both proposal and staleness checks need the same separation of manual decisions and open work.
    private func extractFixedTasks(_ keys: Set<String>, from request: inout DayPlanRequest) -> [String: PlanInputTask] {
        let fixed = request.input.tasks.filter { keys.contains($0.id) }
        request.input.tasks.removeAll { keys.contains($0.id) || $0.remainingMinutes == 0 }
        return Dictionary(fixed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Once a task has a block on this day, the rule-based planner keeps it as fixed work.
    private func candidateKeys(in plan: DayPlan) -> Set<String> {
        // Capacity accounting omits repeats and overdue work. Select from the visible queues instead.
        var candidates = plan.assigned + plan.openToday
        if plan.day == planning.today { candidates += planning.overdue }
        let planned = plan.blocks.compactMap { event in
            (plan.links[event.id] ?? event.url.flatMap(TaskLinkURL.parse))?.key
        }
        let study = planning.studyCandidates.inputs(for: plan.day, planning: planning)
        return Set(candidates.map { $0.id.key }).subtracting(planned).union(study.map(\.id))
    }

    /// Reuse the bounded candidate selection, with no lookahead or access to tasks assigned elsewhere.
    private func addUnassigned(to request: inout DayPlanRequest, plan: DayPlan, excluding keys: Set<String>) -> Set<String> {
        let elsewhere = Set(planning.suggestionBatches.filter { !$0.days.contains(plan.day) || $0.scope != .day }
            .flatMap(\.suggestions).map(\.taskKey))
        let available = Set(planning.unplanned.filter {
            $0.recurrence == nil && !planning.taskList.waitsForDayPlan($0) &&
            (planning.blockedMinutesByTask[$0.id] ?? 0) == 0
        }.map { $0.id.key }).subtracting(keys).subtracting(elsewhere)
        guard !available.isEmpty else { return [] }
        let excluded = Set(planning.taskList.items.filter { !available.contains($0.id.key) }.map(\.id))
        let input = planner.makeInput(scope: .day, only: nil, excluding: excluded, forRulePlanner: true)
        let extras = input.tasks.filter { available.contains($0.id) && $0.plannedDay == nil && $0.remainingMinutes != 0 }
        request.input.tasks += extras
        for task in extras { request.loads.taskLoads[task.id] = task.ratedLoad?.level }
        return Set(extras.map(\.id))
    }

    /// The request for `plan`'s day with the tasks `keys` as candidates. `pinned` suggestions count as existing blocks.
    private func makeRequest(plan: DayPlan, keys: Set<String>, pinned: [PlanSuggestion]) -> DayPlanRequest? {
        guard plan.planInput != nil else { return nil }
        let ids = Set(keys.compactMap { TaskID(key: $0) })
        var input = planner.makeInput(scope: .day, only: ids, forRulePlanner: true)
        guard !input.days.isEmpty else { return nil }
        input.days[0] = planning.localPlanningInput(input.days[0])
        input.tasks += planning.studyCandidates.inputs(for: plan.day, planning: planning).filter { keys.contains($0.id) }
        let rules = settings.dayPlannerRules
        let ratings = settings.dayPlannerSettings
        let relevant = ids.union(plan.blocks.compactMap { plan.links[$0.id] })
        let stored = planning.taskLoads.stored(for: relevant)
        var levels: [TaskID: CognitiveLoad] = [:]
        var taskLoads: [String: CognitiveLoad] = [:]
        for item in planning.taskList.items where relevant.contains(item.id) {
            if let rated = ratings.rating(inContainer: item.container.id, stored: stored[item.id]) {
                levels[item.id] = rated.level
                if ids.contains(item.id) { taskLoads[item.id.key] = rated.level }
            }
        }
        let dayStart = plan.day.startDate(in: planning.calendar)
        let dayLength = plan.day.dayLengthMinutes(in: planning.calendar)
        var fixed: [FixedBlock] = []
        for event in plan.blocks {
            // The same range the capacity and `PlanInputDay.blocks` use.
            let from = max(0, Int(event.start.timeIntervalSince(dayStart) / 60))
            let to = min(dayLength, Int(event.end.timeIntervalSince(dayStart) / 60))
            guard from < to else { continue }
            let load = plan.links[event.id].flatMap { levels[$0] }
            fixed.append(FixedBlock(range: from..<to, load: load))
        }
        for suggestion in pinned {
            guard let start = suggestion.startMinutes, let minutes = suggestion.minutes else { continue }
            let elapsed = input.days[0].elapsedMinutes(forWall: start)
            input.days[0].blocks.append(elapsed..<(elapsed + minutes))
            fixed.append(FixedBlock(range: elapsed..<(elapsed + minutes), load: suggestion.load))
        }
        return DayPlanRequest(input: input, loads: LoadContext(taskLoads: taskLoads, fixedBlocks: fixed), rules: rules)
    }

    /// The deadline time of a task as wall-clock minutes, if it has one with a time.
    private static func deadlineMinutes(_ task: PlanInputTask) -> Int? {
        [task.due, task.anchor].compactMap { $0 }.compactMap { due in
            due.hour.map { $0 * 60 + (due.minute ?? 0) }
        }.min()
    }

    // MARK: Assessment (a check, not a planning)

    /// The warnings of the batch as it stands now. Where a warning matches one the planner gave, its cause is kept.
    private func warnings(of batch: SuggestionBatch, request: DayPlanRequest, inheriting known: [DayPlanWarning]) -> [DayPlanWarning] {
        let output = DayPlanOutput(
            blocks: batch.suggestions.filter { $0.kind == .block && !$0.isMovement }.map {
                PlanBlock(taskId: $0.taskKey, start: AIPlanner.time($0.startMinutes ?? 0), minutes: $0.minutes ?? 0,
                          reason: $0.reasonCode ?? "")
            }, unscheduled: [], risks: [], estimates: [])
        let assessed = PlanValidator.assess(output, input: request.input, loads: request.loads, rules: request.rules)
        var warnings = assessed.warnings
        if batch.unscheduled.contains(where: { $0.code == LeftOverReason.recoveryNotPlaced.code }) {
            warnings.append(.recoveryNotPlaced)
        }
        return warnings.map { warning in
            guard case .strainStretch(let keys, let start, let end, let load, let focus, nil) = warning else { return warning }
            for case .strainStretch(let oldKeys, _, _, _, _, let cause?) in known + batch.warnings where Set(oldKeys) == Set(keys) {
                return .strainStretch(taskKeys: keys, startMinute: start, endMinute: end, loadMinutes: load, focusMinutes: focus,
                                      cause: cause)
            }
            return warning
        }
    }

    /// The warnings of `batch` after a change of its suggestions; the batch itself is not stored here.
    func refreshedWarnings(of batch: SuggestionBatch) -> [DayPlanWarning] {
        guard let day = batch.days.first, let plan = planning.days.first(where: { $0.day == day }),
              let request = makeRequest(plan: plan, keys: Set(batch.taskKeys), pinned: []) else { return batch.warnings }
        return warnings(of: batch, request: request, inheriting: [])
    }

    // MARK: Staleness

    /// A text that changes when something the proposal was computed from changes: hours, lunch, events, blocks, the open tasks
    /// of the day with their effort and demand, and the rules.
    private func signature(of plan: DayPlan, request: DayPlanRequest, fixedTasks: [String: PlanInputTask]) -> String {
        guard let day = plan.planInput else { return "" }
        var parts: [String] = []
        parts.append("hours:\(day.hours.map { "\($0.startMinutes)-\($0.endMinutes)" } ?? "off")")
        parts.append("lunch:\(day.lunch.map { "\($0.lowerBound)-\($0.upperBound)" } ?? "none")")
        parts.append("buffer:\(day.bufferMinutes)")
        parts.append("busy:" + day.busy.sorted { $0.lowerBound < $1.lowerBound }.map { "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ","))
        parts.append("blocks:" + day.blocks.sorted { $0.lowerBound < $1.lowerBound }.map { "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ","))
        let tasks = request.input.tasks.sorted { $0.id.utf8.lexicographicallyPrecedes($1.id.utf8) }.map { task in
            let effort = task.remainingMinutes ?? task.minutes ?? -1
            let priority = task.priority?.rawValue ?? 0
            let load = request.loads.taskLoads[task.id]?.rawValue ?? "-"
            let due = Self.deadlineSignature(task.due)
            let anchor = Self.deadlineSignature(task.anchor)
            let history = task.expectedMinutes.map { "/history=\($0)" } ?? ""
            return "\(task.id)=\(effort)/\(priority)/\(load)/\(due)/\(anchor)\(history)"
        }
        parts.append("tasks:" + tasks.joined(separator: ","))
        for task in fixedTasks.values.sorted(by: { $0.id.utf8.lexicographicallyPrecedes($1.id.utf8) }) {
            parts.append("fixed:\(task.id)=\(task.expectedMinutes ?? -1)/\(task.remainingMinutes ?? -1)")
        }
        let rules = request.rules
        let movement = rules.movement
        parts.append("movement:\(movement.isEnabled)/\(movement.durationMinutes)/\(movement.windowStartMinutes)/\(movement.windowEndMinutes)/\(movement.weekdays.sorted())/\(day.hasMovement)")
        parts.append("rules:\(rules.variety.rawValue)/\(rules.focusMinutes)/\(rules.recoveryMinutes)")
        let basis = parts.joined(separator: "|")
        guard let hold = request.input.days.first?.reservation else { return basis }
        // Persist an opaque comparison key, never the participant's time window or experiment identifier.
        let key = "\(basis)|\(hold.lowerBound)-\(hold.upperBound)"
        return Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
    }

    private static func deadlineSignature(_ due: DueDate?) -> String {
        guard let due else { return "-" }
        // A date-only deadline is distinct from a deadline at midnight.
        return "\(due.year)-\(due.month)-\(due.day)@\(due.hour ?? -1):\(due.minute ?? -1)"
    }

    /// The signature of the day as it is now, for the keys of `batch`. `nil` when the day is not shown.
    private func currentSignature(of batch: SuggestionBatch) -> String? {
        guard let day = batch.days.first, let plan = planning.days.first(where: { $0.day == day }) else { return nil }
        let excluded = Set(batch.suggestions.filter(\.isMovedByUser).map(\.taskKey)
                           + batch.unscheduled.filter { $0.code == UnscheduledCode.rejectedByUser }.map(\.taskKey))
        let keys = candidateKeys(in: plan).union(excluded)
        guard var request = makeRequest(plan: plan, keys: keys, pinned: []) else { return nil }
        let fixedTasks = extractFixedTasks(excluded, from: &request)
        let waiting = planning.taskList.separateWaitingTasks(from: &request.input)
        if !waiting.isEmpty {
            _ = addUnassigned(to: &request, plan: plan, excluding: keys)
        }
        return signature(of: plan, request: request, fixedTasks: fixedTasks)
    }

    /// Whether the data changed since the proposal. A stale preview stays as it is; this only shows the hint and the button
    /// "Neu berechnen". A batch without a stored basis (older data) is never stale.
    func isOutdated(_ batch: SuggestionBatch) -> Bool {
        guard batch.origin == .rules, let basis = batch.basis, let now = currentSignature(of: batch) else { return false }
        return basis != now
    }

    /// Whether "Neu berechnen" is offered: after a rejection, a move by hand or changed data.
    func offersRecompute(_ batch: SuggestionBatch) -> Bool {
        guard batch.origin == .rules else { return false }
        return batch.unscheduled.contains { $0.code == UnscheduledCode.rejectedByUser }
            || batch.suggestions.contains(where: \.isMovedByUser) || isOutdated(batch)
    }

    // MARK: Reading

    /// The open rule-based batch of `day`.
    func openBatch(on day: PlanDay) -> SuggestionBatch? {
        planning.suggestionBatches.first { $0.origin == .rules && $0.scope == .day && $0.days.contains(day) }
    }

    // MARK: Rejecting and discarding

    /// ✕ on one placement: the suggestion goes, its task is listed as rejected by the person. The others stay where they are;
    /// only the warnings are assessed again (design §7).
    func reject(_ suggestion: PlanSuggestion) async {
        guard var batch = store.batches().first(where: { $0.origin == .rules && $0.suggestions.contains { $0.id == suggestion.id } })
        else { return }
        AppTelemetry.client.record(.proposalDiscarded)
        if suggestion.isStudyBlock { planning.studyCandidates.remove(suggestion.taskKey) }
        batch.suggestions.removeAll { $0.id == suggestion.id }
        if !batch.unscheduled.contains(where: { $0.taskKey == suggestion.taskKey }) {
            let task = planning.taskList.items.first { $0.id.key == suggestion.taskKey }
            let total = suggestion.adjustedTotalMinutes ?? task.flatMap { planning.effortMinutes(of: $0, on: suggestion.day) }
            let remaining = suggestion.taskID.flatMap { id in
                total.map { max(0, $0 - planning.loadedBlockedMinutes(of: id, on: suggestion.day)) }
            }
            batch.unscheduled.append(UnscheduledTask(taskKey: suggestion.taskKey, title: suggestion.title,
                                                     reason: DayPlanText.rejectedByUserReason, code: UnscheduledCode.rejectedByUser,
                                                     adjustedRemainingMinutes: remaining))
        }
        batch.revisionUndo = nil
        batch.warnings = refreshedWarnings(of: batch)
        store.update(batch)
        await planning.reload()
    }

    /// "Verwerfen": drops the preview. Nothing was written, so nothing is taken back.
    func discard(day: PlanDay) async {
        let batches = store.batches().filter { $0.origin == .rules && $0.days.contains(day) }
        if batches.contains(where: { !$0.suggestions.isEmpty }) { AppTelemetry.client.record(.proposalDiscarded) }
        for batch in batches {
            for key in batch.taskKeys where StudyBlockLink.matches(key) { planning.studyCandidates.remove(key) }
            store.remove(batch.id)
        }
        lastApply = nil
        await planning.reload()
    }

    /// The warning that names the task of `suggestion` (a stretch it belongs to, or its own length), as a sentence; `nil` without one.
    func warningText(for suggestion: PlanSuggestion) -> String? {
        guard let batch = openBatch(on: suggestion.day) ?? planning.suggestionBatches.first(where: { $0.suggestions.contains { $0.id == suggestion.id } })
        else { return nil }
        for warning in batch.warnings {
            switch warning {
            case .strainStretch(let keys, _, _, _, _, _) where keys.contains(suggestion.taskKey):
                return DayPlanText.warning(warning) { key in batch.suggestions.first { $0.taskKey == key }?.title ?? key }
            case .longBlock(let key, _, _) where key == suggestion.taskKey:
                return DayPlanText.warning(warning) { key in batch.suggestions.first { $0.taskKey == key }?.title ?? key }
            default:
                continue
            }
        }
        return nil
    }

    /// "Auf morgen legen" for a task that did not fit: it gets the next day as its planned day and leaves the list of left-out
    /// tasks. Nothing else of the preview changes.
    func postpone(_ entry: UnscheduledTask, from day: PlanDay) async {
        guard let id = TaskID(key: entry.taskKey) else { return }
        planning.planStore.assign(id, to: day.adding(days: 1, calendar: planning.calendar))
        if var batch = store.batches().first(where: { $0.origin == .rules && $0.unscheduled.contains { $0.taskKey == entry.taskKey } }) {
            batch.unscheduled.removeAll { $0.taskKey == entry.taskKey }
            store.update(batch)
        }
        await planning.reload()
    }

    /// Warnings of a batch after a suggestion was moved by hand (assessment only).
    func reassess(batchContaining id: UUID) async {
        guard var batch = store.batches().first(where: { $0.origin == .rules && $0.suggestions.contains { $0.id == id } }) else { return }
        batch.warnings = refreshedWarnings(of: batch)
        store.update(batch)
        await planning.reload()
    }

    // MARK: Applying

    /// "Anwenden": every placement of the preview is checked against fresh data and then written; what no longer fits is not
    /// written and is named in the result. The undo state is stored.
    @discardableResult
    func apply(day: PlanDay) async -> ApplyOutcome? {
        await planning.reload()
        guard let batch = openBatch(on: day) else { return nil }
        let blocks = batch.suggestions.filter { $0.kind == .block }
        let before = previousAssignments(for: blocks)
        await planner.acceptAll(scope: .day)
        let created = planner.lastAcceptAll?.createdBlocks ?? []
        planner.clearAcceptUndo()
        return await finishApply(day: day, batch: batch, attempted: blocks, created: created, before: before)
    }

    /// ✓ on one placement.
    @discardableResult
    func accept(_ suggestion: PlanSuggestion) async -> ApplyOutcome? {
        await planning.reload()
        guard let batch = store.batches().first(where: { $0.origin == .rules && $0.suggestions.contains { $0.id == suggestion.id } }),
              let day = batch.days.first else { return nil }
        let before = previousAssignments(for: [suggestion])
        await planner.accept(suggestion)
        let created = planner.lastAcceptAll?.createdBlocks ?? []
        planner.clearAcceptUndo()
        return await finishApply(day: day, batch: batch, attempted: [suggestion], created: created, before: before)
    }

    private func previousAssignments(for suggestions: [PlanSuggestion]) -> [AppliedDayPlan.Assignment] {
        suggestions.compactMap { suggestion in
            suggestion.taskID.map { AppliedDayPlan.Assignment(taskKey: suggestion.taskKey, day: planning.planStore.assignment(for: $0)) }
        }
    }

    private func finishApply(day: PlanDay, batch: SuggestionBatch, attempted: [PlanSuggestion], created: [CalendarEvent],
                             before: [AppliedDayPlan.Assignment]) async -> ApplyOutcome {
        let current = store.batches().first { $0.id == batch.id }
        let createdKeys = Set(created.compactMap { appliedKey(for: $0) })
        var failed: [UnscheduledTask] = []
        for suggestion in attempted where !createdKeys.contains(suggestion.taskKey) {
            // A write error leaves the suggestion in the batch for another try; a failed check moved it to "nicht eingeplant".
            if current?.suggestions.contains(where: { $0.id == suggestion.id }) == true { continue }
            let entry = current?.unscheduled.first { $0.taskKey == suggestion.taskKey }
            failed.append(UnscheduledTask(taskKey: suggestion.taskKey, title: suggestion.title,
                                          reason: DayPlanText.failedOnApplyReason(entry?.reason ?? ""),
                                          code: UnscheduledCode.failedOnApply, adjustedRemainingMinutes: entry?.adjustedRemainingMinutes))
        }
        if !created.isEmpty {
            // Blocks of the same preview add up (one by one with ✓ or all at once); another preview starts a new plan.
            var plan = planning.appliedPlans.plan(on: day).flatMap { $0.batchID == batch.id ? $0 : nil }
                ?? AppliedDayPlan(day: day, appliedAt: planning.now(), batchID: batch.id, blocks: [], previousAssignments: [])
            for event in created {
                guard let key = appliedKey(for: event) else { continue }
                plan.blocks.append(AppliedDayPlan.Block(taskKey: key, eventID: event.id, start: event.start,
                                                        minutes: Int(event.end.timeIntervalSince(event.start) / 60)))
            }
            for assignment in before where !plan.previousAssignments.contains(where: { $0.taskKey == assignment.taskKey }) {
                plan.previousAssignments.append(assignment)
            }
            planning.appliedPlans.save(plan)
        }
        // The preview ends when no suggestion is left; what did not fit is in the result, not in a batch that lingers.
        if let remaining = store.batches().first(where: { $0.id == batch.id }), remaining.suggestions.isEmpty {
            store.remove(remaining.id)
        }
        let outcome = ApplyOutcome(applied: created.count, total: attempted.count, failed: failed)
        lastApply = outcome
        lastUndoNotice = nil
        await planning.reload()
        return outcome
    }

    // MARK: The applied plan

    /// What is left of the applied plan of the day, from the blocks the calendar holds now. `nil` without a plan or when all of
    /// its blocks are gone.
    func status(on day: PlanDay, in plan: DayPlan) -> AppliedStatus? {
        guard let applied = planning.appliedPlans.plan(on: day) else { return nil }
        var unchanged = 0, changed = 0
        var changedKeys: Set<String> = []
        for block in applied.blocks {
            switch state(of: block, in: plan) {
            case .unchanged: unchanged += 1
            case .changed: changed += 1; changedKeys.insert(block.taskKey)
            case .gone: break
            }
        }
        guard unchanged + changed > 0 else { return nil }
        return AppliedStatus(appliedAt: applied.appliedAt, total: applied.blocks.count, unchanged: unchanged, changed: changed,
                             changedTaskKeys: changedKeys)
    }

    private enum BlockState {
        case unchanged(CalendarEvent)
        case changed
        case gone
    }

    private func appliedKey(for event: CalendarEvent) -> String? {
        if let key = StudyBlock.key(of: event) { return key }
        if MovementRule.isMovementURL(event.url) { return event.url?.absoluteString }
        return event.url.flatMap(TaskLinkURL.parse)?.key
    }

    private func state(of block: AppliedDayPlan.Block, in plan: DayPlan) -> BlockState {
        let standalone = block.taskKey == MovementRule.key(for: plan.day) || StudyBlockLink.matches(block.taskKey)
        let events = standalone ? plan.events : plan.blocks
        let mine = events.filter { event in
            (plan.links[event.id]?.key ?? appliedKey(for: event)) == block.taskKey
        }
        func matchesTime(_ event: CalendarEvent) -> Bool {
            abs(event.start.timeIntervalSince(block.start)) < 1 && abs(event.end.timeIntervalSince(block.end)) < 1
        }
        if let original = mine.first(where: { $0.id == block.eventID }) {
            return matchesTime(original) ? .unchanged(original) : .changed
        }
        // The original can still exist outside this day, or have been moved to another calendar or relinked.
        if planning.event(id: block.eventID) != nil { return .changed }
        // Calendar identifiers can change during sync. Use the original task and time when the match is unique.
        let matches = mine.filter(matchesTime)
        if matches.count == 1, let match = matches.first { return .unchanged(match) }
        return mine.isEmpty ? .gone : .changed
    }

    /// "Rückgängig": deletes the blocks of the plan that still stand where the plan put them and puts the planned days back.
    /// Blocks the person changed stay, with their planned day; they are named in the notice (DT8a).
    func undo(day: PlanDay) async {
        guard !isUndoing, var applied = planning.appliedPlans.plan(on: day) else { return }
        isUndoing = true
        defer { isUndoing = false }
        guard let plan = await planning.dayPlans(in: day...day, withDeadlines: false).first else { return }
        var kept = 0
        var restored: Set<String> = []
        var retry: [AppliedDayPlan.Block] = []
        for block in applied.blocks {
            switch state(of: block, in: plan) {
            case .changed:
                kept += 1
            case .gone:
                restored.insert(block.taskKey)
            case .unchanged(let event):
                if await planning.deleteBlock(event) {
                    restored.insert(block.taskKey)
                } else {
                    retry.append(block)
                }
            }
        }
        for assignment in applied.previousAssignments where restored.contains(assignment.taskKey) {
            guard let id = TaskID(key: assignment.taskKey) else { continue }
            if let previous = assignment.day { planning.planStore.restore(id, to: previous) } else { planning.planStore.unassign(id) }
        }
        lastApply = nil
        if retry.isEmpty {
            planning.appliedPlans.remove(day: day)
            lastUndoNotice = DayPlanText.undoneNotice(kept: kept)
            notice = nil
        } else {
            let retryKeys = Set(retry.map(\.taskKey))
            applied.blocks = retry
            applied.previousAssignments.removeAll { !retryKeys.contains($0.taskKey) }
            planning.appliedPlans.save(applied)
            lastUndoNotice = nil
            notice = planning.lastError
        }
        await planning.reload()
    }

    /// Hides the line after "Rückgängig" once the person has read it.
    func clearUndoNotice() {
        lastUndoNotice = nil
    }
}

/// The codes of the reasons a task is listed as not planned that the app adds to those of `LeftOverReason.code`.
enum UnscheduledCode {
    static let rejectedByUser = "rejectedByUser"
    static let failedOnApply = "failedOnApply"
}

extension SuggestionBatch {
    /// The tasks the batch speaks about, planned or not.
    var taskKeys: [String] { suggestions.filter { $0.kind == .block }.map(\.taskKey) + unscheduled.map(\.taskKey) }
}

extension PlanSuggestion {
    /// A suggestion of the rule-based planner: it carries the code of its reason (the AI does not).
    var isRuleBased: Bool { reasonCode != nil }
}

extension PlanningModel {
    /// Whether `event`, a block of the task, is a block of the applied day plan that the person moved or resized since (the mark
    /// "von Hand" in the grid and the lists, design §7). A block that is not part of an applied plan, or still stands as applied, is not.
    func isChangedByHand(_ event: CalendarEvent, taskID: TaskID) -> Bool {
        guard let applied = appliedPlans.plan(on: PlanDay(date: event.start, calendar: calendar)),
              let block = applied.blocks.first(where: { $0.taskKey == taskID.key }) else { return false }
        return abs(event.start.timeIntervalSince(block.start)) >= 1 || abs(event.end.timeIntervalSince(block.end)) >= 1
    }
}
