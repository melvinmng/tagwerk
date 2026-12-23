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
                    AIPlanBar(scope: .day, displayedDay: plan.day)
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
            planningChoices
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
            planningChoices
        }
    }

    /// Keep the common note below both choices even when they have to stack.
    private var planningChoices: some View {
        let grouped = canGroupActions
        let layout = grouped && !typeSize.isAccessibilitySize
            ? AnyLayout(PairedActionLayout())
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        return VStack(alignment: .leading, spacing: 6) {
            layout {
                planControl
                if !grouped && !dayPlanner.isPlanning { planningNote }
                AIPlanBar(scope: .day, displayedDay: plan.day)
            }
            if grouped { planningNote }
        }
    }

    private var planningNote: some View {
        WrappingTextLabel(
            text: String(localized: "Tippen zeigt einen Vorschlag. Du bestätigst vor dem Eintragen."),
            style: .caption1, color: UIColor(Color.secondaryText), identifier: AccessibilityID.DayPlanner.note
        )
    }

    /// Only the two idle actions share a line. Results, warnings and login guidance get the full width.
    private var canGroupActions: Bool {
        environment.ai.isSignedIn && environment.planner.state == .idle && environment.planner.notice == nil
            && !dayPlanner.isPlanning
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
                Label("Tag planen", systemImage: "calendar.badge.clock")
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
            Text(DayPlanText.previewSummary(blocks: blocks.count, minutes: minutes)).foregroundStyle(.assistantAccent)
        }
        ForEach(Array(batch.warnings.enumerated()), id: \.offset) { _, warning in
            HStack(alignment: .top) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orangeText).accessibilityHidden(true)
                WrappingTextLabel(text: DayPlanText.warning(warning) { title(of: $0, in: batch) },
                                  style: .subheadline, identifier: AccessibilityID.DayPlanner.warning)
            }
        }
        if !batch.unscheduled.isEmpty {
            Button { showsLeftOut = true } label: {
                HStack {
                    Image(systemName: "tray.full").foregroundStyle(.orangeText).accessibilityHidden(true)
                    WrappingTextLabel(text: leftOutText(batch), style: .subheadline)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondaryText)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(leftOutText(batch))
            .accessibilityIdentifier(AccessibilityID.DayPlanner.leftOut)
        }
        if dayPlanner.isOutdated(batch) {
            Label(DayPlanText.outdatedHint, systemImage: "clock.arrow.circlepath")
                .font(.caption).foregroundStyle(.secondaryText)
                .accessibilityIdentifier(AccessibilityID.DayPlanner.outdated)
        }
        if environment.settings.aiLoadRatingEnabled {
            TaskLoadEstimateButton(taskKeys: Set(batch.taskKeys))
        }
        if let outcome = dayPlanner.lastApply, !outcome.failed.isEmpty {
            failureLines(outcome)
        }
        if dayPlanner.isPlanning {
            HStack(spacing: 8) {
                ProgressView()
                Text("Der Tag wird neu berechnet …").foregroundStyle(.secondaryText)
            }
        } else {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(WrappingRowLayout(spacing: 10))
            layout { previewButtons(batch, blocks: blocks.count) }
        }
    }

    @ViewBuilder
    private func previewButtons(_ batch: SuggestionBatch, blocks: Int) -> some View {
        Button {
            Task { await apply() }
        } label: {
            Text("Anwenden (\(blocks))").fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(PlanActionStyle(prominent: true))
        .disabled(blocks == 0)
        .accessibilityIdentifier(AccessibilityID.DayPlanner.apply)
        Button {
            Task { await dayPlanner.discard(day: plan.day) }
        } label: {
            Text("Verwerfen").fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(PlanActionStyle())
        .accessibilityIdentifier(AccessibilityID.DayPlanner.discard)
        if dayPlanner.offersRecompute(batch) {
            Button {
                Task { await recompute() }
            } label: {
                Text("Neu berechnen")
            }
            .buttonStyle(PlanActionStyle())
            .accessibilityIdentifier(AccessibilityID.DayPlanner.recompute)
        }
    }

    private func leftOutText(_ batch: SuggestionBatch) -> String {
        let entries = batch.unscheduled
        if entries.contains(where: { $0.taskKey == MovementRule.key(for: plan.day) }) {
            return String(localized: "Nicht eingeplant: \(entries.map(\.title).joined(separator: ", "))")
        }
        let minutes = entries.compactMap { entry in
            environment.planning.taskList.items.first { $0.id.key == entry.taskKey }
                .map { $0.estimateMinutes ?? environment.planning.defaultTaskMinutes }
        }.reduce(0, +)
        return DayPlanText.leftOutLine(count: entries.count, firstTitle: entries.first?.title, minutes: minutes)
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
                Label(line, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orangeText)
            }
        }
    }

    // MARK: After applying

    private func applied(_ status: DayPlanner.AppliedStatus) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 6) {
            layout {
                let title = DayPlanText.appliedTitle(time: status.appliedAt.formatted(.dateTime.hour().minute()), blocks: status.total)
                if typeSize.isAccessibilitySize {
                    WrappingTextLabel(text: title, identifier: AccessibilityID.DayPlanner.applied)
                } else {
                    Label(title, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier(AccessibilityID.DayPlanner.applied)
                    Spacer(minLength: 0)
                }
                Button {
                    Task { await dayPlanner.undo(day: plan.day) }
                } label: {
                    Text("Rückgängig")
                }
                .buttonStyle(PlanActionStyle())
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
            planControl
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

    private func apply() async {
        _ = await dayPlanner.apply(day: plan.day)
        AccessibilityNotification.Announcement(DayPlanText.appliedAnnouncement).post()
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
                            if entry.taskKey == MovementRule.key(for: day) {
                                UnscheduledRow(entry: entry)
                            } else {
                                Button { editing = environment.planning.taskList.items.first { $0.id.key == entry.taskKey } } label: {
                                    UnscheduledRow(entry: entry)
                                }
                                .buttonStyle(.plain)
                            }
                            if entry.taskKey != MovementRule.key(for: day), entry.code != UnscheduledCode.rejectedByUser {
                                let calendar = environment.planning.calendar
                                let target = day.adding(days: 1, calendar: calendar)
                                let label = day == environment.planning.today ? String(localized: "Auf morgen legen")
                                    : String(localized: "Auf \(DateText.numericDay(target, calendar: calendar)) legen")
                                Button(label) {
                                    Task { await environment.dayPlanner.postpone(entry, from: day) }
                                }
                                .buttonStyle(.bordered)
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
            .safeAreaInset(edge: .bottom) {
                Button { dismiss() } label: {
                    Text("Fertig")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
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

/// Keep the hit area outside the visible capsule, including at the default text size.
private struct PlanActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline)
            .foregroundStyle(prominent ? Color.white : Color.accentColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(prominent ? Color.accentColor : Color.secondary.opacity(0.18), in: Capsule())
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.45)
    }
}
