import SwiftUI
import TagwerkCore

/// The proof that the person tapped "Tag planen" or "Neu berechnen". `DayPlanner.propose` and `DayPlanner.recompute` need one, and
/// the initializer is `fileprivate`: only the code of this file can make it, so no other part of the app (a view appearing, a
/// notification, a background task, an intent, a tool of the assistant) can start the planner without the compiler saying so
/// (day planner design §6.1).
struct UserTap {
    fileprivate init() {}

    #if DEBUG
    /// For the tests, which have no finger. Debug builds only; the guard test allows no other use of it in the sources.
    static var simulatedForTests: UserTap { UserTap() }
    #endif
}

/// The rule-based planner in the capacity card of the day (mockups a, b, c): "Tag planen", the preview with its summary,
/// warnings and left-out tasks, "Anwenden", "Verwerfen", "Neu berechnen", and after applying the line with "Rückgängig".
/// Nothing here runs by itself: the planner starts only from the buttons of this view (design §6).
struct DayPlanBar: View {
    @Environment(AppEnvironment.self) private var environment
    /// Set in the preview of a neighbour page: that page only shows, it does not plan.
    @Environment(\.dayPageExtras) private var pageExtras
    let plan: DayPlan
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsLeftOut = false

    private var dayPlanner: DayPlanner { environment.dayPlanner }

    var body: some View {
        if pageExtras == nil {
            let batch = dayPlanner.openBatch(on: plan.day)
            VStack(alignment: .leading, spacing: 8) {
                if let batch {
                    preview(batch)
                    AIPlanBar(scope: .day, displayedDay: plan.day)
                } else if let status = dayPlanner.status(on: plan.day, in: plan) {
                    applied(status)
                } else {
                    idle
                }
            }
            .font(.subheadline)
            .sheet(isPresented: $showsLeftOut) {
                if let batch {
                    DayPlanLeftOutSheet(day: plan.day, batchID: batch.id).modifier(UITestAppearance())
                }
            }
        } else {
            planningChoices(showNote: true)
                .font(.subheadline)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: Before planning

    private var idle: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let notice = dayPlanner.lastUndoNotice {
                HStack(alignment: .firstTextBaseline) {
                    Label(notice, systemImage: "arrow.uturn.backward")
                        .accessibilityIdentifier(AccessibilityID.DayPlanner.undoneNotice)
                    Spacer(minLength: 0)
                    Button("OK") { dayPlanner.clearUndoNotice() }
                        .frame(minWidth: 44, minHeight: 44)
                }
                .foregroundStyle(.secondaryText)
            }
            if let outcome = dayPlanner.lastApply, !outcome.failed.isEmpty {
                failureLines(outcome)
            }
            if let notice = dayPlanner.notice {
                Text(notice).foregroundStyle(.orangeText)
            }
            planningChoices(showNote: true)
        }
    }

    /// Keep the common note below both choices even when they have to stack.
    private func planningChoices(showNote: Bool) -> some View {
        let grouped = canGroupActions
        let layout = grouped && !typeSize.isAccessibilitySize
            ? AnyLayout(ActionGridLayout())
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        return VStack(alignment: .leading, spacing: 6) {
            layout {
                planControl
                if showNote && !grouped && !dayPlanner.isPlanning { planningNote }
                AIPlanBar(scope: .day, displayedDay: plan.day)
            }
            if showNote && grouped { planningNote }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var planningNote: some View {
        WrappingTextLabel(
            text: String(localized: "Tippen zeigt einen Vorschlag. Du bestätigst vor dem Eintragen."),
            style: .caption1, color: UIColor(Color.secondaryText), identifier: AccessibilityID.DayPlanner.note
        )
    }

    /// Sign-in is also a single action. Only a running planner, a notice or existing results need a separate section.
    private var canGroupActions: Bool {
        guard !dayPlanner.isPlanning else { return false }
        guard environment.ai.isSignedIn else { return true }
        return environment.planner.state == .idle && environment.planner.notice == nil
            && !(pageExtras?.suggestionBatches ?? environment.planning.suggestionBatches).contains { $0.scope == .day && $0.origin == .ai }
    }

    @ViewBuilder private var planControl: some View {
        if dayPlanner.isPlanning {
            HStack(spacing: 8) {
                ProgressView()
                Text("Der Tag wird geplant …").foregroundStyle(.secondaryText)
            }
        } else {
            Button {
                Task { await propose() }
            } label: {
                PlanningChoiceLabel(title: String(localized: "Tag planen"), symbol: "calendar.badge.clock")
            }
            .buttonStyle(PlanningChoiceStyle())
            .disabled(dayPlanner.isUndoing)
            .accessibilityLabel("Tag planen")
            .accessibilityIdentifier(AccessibilityID.DayPlanner.plan)
        }
    }

    // MARK: Preview

    @ViewBuilder
    private func preview(_ batch: SuggestionBatch) -> some View {
        let blocks = batch.suggestions.filter { $0.kind == .block }
        let minutes = blocks.compactMap(\.minutes).reduce(0, +)
        VStack(alignment: .leading, spacing: 2) {
            Text(DayPlanText.previewTitle(day: plan.day, today: environment.planning.today)).font(.headline)
            Text(DayPlanText.originCaption).font(.caption).foregroundStyle(.secondaryText)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier(AccessibilityID.DayPlanner.preview)
        DayWaitingPreview(batch: batch, plan: plan)
        if blocks.isEmpty && (batch.waitingKeys ?? []).isEmpty {
            Text(batch.unscheduled.isEmpty ? DayPlanText.noBlocksHint : DayPlanText.nothingFitsHint).foregroundStyle(.secondaryText)
        } else if !blocks.isEmpty {
            Text(DayPlanText.previewSummary(blocks: blocks.count, minutes: minutes)).fontWeight(.medium)
        }
        ForEach(Array(batch.warnings.enumerated()), id: \.offset) { _, warning in
            HStack(alignment: .top) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orangeText).accessibilityHidden(true)
                WrappingTextLabel(text: DayPlanText.warning(warning) { title(of: $0, in: batch) },
                                  style: .subheadline, identifier: AccessibilityID.DayPlanner.warning)
            }
        }
        if !batch.unscheduled.isEmpty {
            let summary = leftOutText(batch)
            Button { showsLeftOut = true } label: {
                HStack {
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: "tray.full").foregroundStyle(.orangeText).accessibilityHidden(true)
                    }
                    WrappingTextLabel(text: summary, style: .subheadline)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondaryText)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(summary)
            .accessibilityIdentifier(AccessibilityID.DayPlanner.leftOut)
        }
        if environment.settings.aiLoadRatingEnabled {
            TaskLoadEstimateButton(taskKeys: Set(batch.taskKeys.filter { !StudyBlockLink.matches($0) }))
        }
        if let outcome = dayPlanner.lastApply, !outcome.failed.isEmpty {
            failureLines(outcome)
        }
        let outdated = dayPlanner.isOutdated(batch)
        if outdated {
            VStack(alignment: .leading, spacing: 4) {
                Label("Grundlage geändert", systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orangeText)
                Text("Die Vorschau enthält diese Änderung noch nicht.")
                    .foregroundStyle(.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AccessibilityID.DayPlanner.outdated)
        }
        if dayPlanner.isPlanning {
            HStack(spacing: 8) {
                ProgressView()
                Text("Der Tag wird neu berechnet …").foregroundStyle(.secondaryText)
            }
        } else {
            previewButtons(batch, blocks: blocks.count, outdated: outdated)
        }
    }

    @ViewBuilder
    private func previewButtons(_ batch: SuggestionBatch, blocks: Int, outdated: Bool) -> some View {
        if outdated { recomputeButton(tone: .prominent) }
        ActionGridLayout {
            Button {
                Task { await apply(batch) }
            } label: {
                Text("Anwenden (\(blocks))")
            }
            .buttonStyle(PlanningChoiceStyle(tone: outdated ? .standard : .prominent))
            .disabled(blocks == 0)
            .accessibilityIdentifier(AccessibilityID.DayPlanner.apply)
            Button {
                Task { await dayPlanner.discard(day: plan.day) }
            } label: {
                Text("Verwerfen")
            }
            .buttonStyle(PlanningChoiceStyle())
            .accessibilityIdentifier(AccessibilityID.DayPlanner.discard)
        }
        if !outdated && dayPlanner.offersRecompute(batch, outdated: outdated) {
            recomputeButton(tone: .standard)
        }
    }

    private func recomputeButton(tone: PlanningChoiceStyle.Tone) -> some View {
        Button("Neu berechnen") { Task { await recompute() } }
            .buttonStyle(PlanningChoiceStyle(tone: tone))
            .accessibilityIdentifier(AccessibilityID.DayPlanner.recompute)
    }

    private func leftOutText(_ batch: SuggestionBatch) -> String {
        let entries = batch.unscheduled
        if entries.contains(where: { $0.taskKey == MovementRule.key(for: plan.day) || StudyBlockLink.matches($0.taskKey) }) {
            return String(localized: "Nicht eingeplant: \(entries.map(\.title).joined(separator: ", "))")
        }
        return DayPlanText.leftOutSummary(entries, planning: environment.planning, on: plan.day)
    }

    private func title(of key: String, in batch: SuggestionBatch) -> String {
        batch.suggestions.first { $0.taskKey == key }?.title
            ?? batch.unscheduled.first { $0.taskKey == key }?.title
            ?? environment.planning.taskList.items.first { $0.id.key == key }?.title ?? key
    }

    /// The tasks "Anwenden" could not write because the day changed.
    private func failureLines(_ outcome: DayPlanner.ApplyOutcome) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(DayPlanText.appliedCount(applied: outcome.applied, total: outcome.total)).foregroundStyle(.orangeText)
            ForEach(outcome.failed, id: \.taskKey) { entry in
                let line = entry.title + ": " + entry.reason
                HStack(alignment: .top) {
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orangeText).accessibilityHidden(true)
                    }
                    WrappingTextLabel(text: line, style: .caption1, color: UIColor(Color.orangeText))
                }
            }
        }
    }

    // MARK: After applying

    private func applied(_ status: DayPlanner.AppliedStatus) -> some View {
        let detail = DayPlanText.appliedDetail(time: status.appliedAt.formatted(.dateTime.hour().minute()), blocks: status.total)
        return VStack(alignment: .leading, spacing: 6) {
            AdaptiveValueRow {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.greenText)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        WrappingTextLabel(text: DayPlanText.appliedHeading, style: .subheadline, bold: true)
                        WrappingTextLabel(text: detail, style: .caption1, color: UIColor(Color.secondaryText))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([DayPlanText.appliedHeading, detail].joined(separator: " · "))
                .accessibilityIdentifier(AccessibilityID.DayPlanner.applied)
            } value: {
                Button {
                    Task { await dayPlanner.undo(day: plan.day) }
                } label: {
                    Text("Rückgängig")
                        .frame(maxWidth: typeSize >= .xxLarge ? .infinity : nil, minHeight: 32)
                }
                .secondaryFormAction()
                .tint(Color.primary)
                .disabled(dayPlanner.isUndoing || dayPlanner.isPlanning)
                .accessibilityIdentifier(AccessibilityID.DayPlanner.undo)
            }
            if status.changed > 0 {
                Text(DayPlanText.changedByHand(status.changed)).font(.caption).foregroundStyle(.secondaryText)
                    .accessibilityIdentifier(AccessibilityID.DayPlanner.changedByHand)
            }
            if let notice = dayPlanner.notice {
                Text(notice).font(.caption).foregroundStyle(.secondaryText)
            }
            if let outcome = dayPlanner.lastApply, !outcome.failed.isEmpty { failureLines(outcome) }
            planningChoices(showNote: false)
        }
    }

    // MARK: The taps

    private func propose() async {
        await dayPlanner.propose(day: plan.day, trigger: UserTap())
        announcePreview()
    }

    private func recompute() async {
        await dayPlanner.recompute(day: plan.day, trigger: UserTap())
        announcePreview()
    }

    private func apply(_ batch: SuggestionBatch) async {
        guard let outcome = await dayPlanner.apply(day: plan.day, confirmed: batch) else { return }
        AccessibilityNotification.Announcement(outcome.announcement).post()
    }

    private func announcePreview() {
        guard let batch = dayPlanner.openBatch(on: plan.day) else { return }
        AccessibilityNotification.Announcement(DayPlanText.previewAnnouncement(
            blocks: batch.suggestions.filter { $0.kind == .block }.count, warnings: batch.warnings.count,
            leftOver: batch.unscheduled.count)).post()
    }
}

/// The left-out tasks of the preview (mockup b, "Nicht eingeplant"): each with the reason it did not fit and the handles that
/// exist anyway: open the task (change its effort), or put it on the next day. The planner changes nothing of them.
struct DayPlanLeftOutSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let day: PlanDay
    let batchID: UUID
    @State private var editing: TaskItem?

    private var entries: [UnscheduledTask] {
        environment.planning.suggestionBatches.first { $0.id == batchID }?.unscheduled ?? []
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(entries, id: \.taskKey) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            if entry.taskKey == MovementRule.key(for: day) || StudyBlockLink.matches(entry.taskKey) {
                                UnscheduledRow(entry: entry)
                            } else {
                                UnscheduledRow(entry: entry, day: day) { editing = $0 }
                            }
                            if entry.taskKey != MovementRule.key(for: day), !StudyBlockLink.matches(entry.taskKey),
                               entry.code != UnscheduledCode.rejectedByUser {
                                let calendar = environment.planning.calendar
                                let target = day.adding(days: 1, calendar: calendar)
                                let label = day == environment.planning.today ? String(localized: "Auf morgen legen")
                                    : String(localized: "Auf \(DateText.numericDay(target, calendar: calendar)) legen")
                                Button(label) {
                                    Task { await environment.dayPlanner.postpone(entry, from: day) }
                                }
                                .secondaryFormAction()
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minHeight: 44)
                                .accessibilityIdentifier(AccessibilityID.DayPlanner.postpone)
                            }
                        }
                    }
                } footer: {
                    if !entries.contains(where: { $0.taskKey == MovementRule.key(for: day) }) {
                        WrappingTextLabel(text: String(localized: "Diese Aufgaben passen nicht in den Vorschlag. Der Planer ändert sie nicht."),
                                          style: .footnote, color: UIColor(named: "TextSecondary") ?? .label)
                    }
                }
            }
            .navigationTitle("Nicht eingeplant")
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .safeAreaInset(edge: .bottom) {
                Button { dismiss() } label: {
                    Text("Fertig")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .secondaryFormAction()
                .foregroundStyle(.primary)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(Color(.systemBackground))
            }
            .onChange(of: entries.isEmpty) { _, empty in if empty { dismiss() } }
        }
        .accessibilityIdentifier(AccessibilityID.DayPlanner.leftOutSheet)
        .sheet(item: $editing) { TaskEditorSheet(task: $0) }
    }
}
