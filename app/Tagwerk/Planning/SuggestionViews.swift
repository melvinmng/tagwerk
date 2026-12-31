import SwiftUI
import TagwerkCore

// MARK: Origin (day planner design §13)

extension PlanSuggestion {
    /// The mark of a suggestion in the grid and in lists: the sparkle belongs to the AI; a placement by rules has its own mark.
    var originSymbol: String {
        if isMovement { return "figure.walk" }
        if isRuleBased { return isMovedByUser ? "pencil" : "list.bullet.indent" }
        return isMovedByUser ? "pencil" : "sparkles"
    }
}

extension AppEnvironment {
    /// ✓ on a suggestion: a placement by rules is applied by the day planner, everything else by the AI planner.
    func acceptSuggestion(_ suggestion: PlanSuggestion) async {
        if suggestion.isRuleBased {
            if let outcome = await dayPlanner.accept(suggestion), outcome.applied == 0 {
                AccessibilityNotification.Announcement(outcome.announcement).post()
            }
        } else {
            await planner.accept(suggestion)
        }
    }

    /// ✕ on a suggestion: a placement by rules becomes "von dir abgelehnt" in its preview.
    func dismissSuggestion(_ suggestion: PlanSuggestion) async {
        if suggestion.isRuleBased { await dayPlanner.reject(suggestion) } else { await planner.dismiss(suggestion) }
    }
}

// MARK: Capsules (mockups VC1, VU1)

extension SuggestionFacts.Urgency {
    var color: Color {
        switch self {
        case .high: .red
        case .medium: .orange
        case .none: .secondary
        }
    }

    /// The same colours as text: the darker tones for the light appearance (fills keep `color`).
    var textColor: Color {
        switch self {
        case .high: .redText
        case .medium: .orangeText
        case .none: .secondaryText
        }
    }
}

/// "P1" next to the title: red for P1, orange for P2, neutral otherwise.
struct PriorityMark: View {
    let mark: SuggestionFacts.Mark

    var body: some View {
        WrappingTextLabel(text: mark.text, style: .caption1, compact: true, bold: true)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .foregroundStyle(.primary)
            .background(mark.urgency.color.opacity(0.18), in: Capsule())
            .fixedSize()
    }
}

/// One capsule of a suggestion: due date, effort or move target. Only capsules carry colour (mockup VU1).
struct FactCapsule: View {
    let text: String
    var symbol: String?
    var urgency: SuggestionFacts.Urgency = .none
    var tint: Color?
    /// The colour of the text when `tint` is set (the fill keeps the system colour).
    var tintText: Color?

    private var textColor: Color {
        if let tint { return tintText ?? tint }
        return urgency == .none ? Color.primary.opacity(0.75) : urgency.textColor
    }

    var body: some View {
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(text)
        }
        .font(.caption2.weight(urgency == .high ? .semibold : .regular))
        .lineLimit(1)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .foregroundStyle(textColor)
        .background((tint ?? (urgency == .none ? Color.secondary : urgency.color)).opacity(0.15), in: Capsule())
        .fixedSize()
    }
}

/// Due date, effort and (for moves) the target as capsules; shortens itself when the width is short
/// (mockup VC1: "⚑ 20.11." and "von 3 h", then no effort, then only an urgent due date).
struct SuggestionCapsules: View {
    let facts: SuggestionFacts

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(due: facts.due?.text, effort: facts.effort)
            row(due: facts.dueShort, effort: facts.effortShort ?? facts.effort)
            row(due: facts.dueShort, effort: nil)
            row(due: facts.dueIsUrgent ? facts.dueShort : nil, effort: nil, withMove: false)
            EmptyView()
        }
    }

    private func row(due: String?, effort: String?, withMove: Bool = true) -> some View {
        HStack(spacing: 4) {
            if withMove, let target = facts.moveTarget {
                FactCapsule(text: target.text, symbol: "arrow.uturn.right", urgency: target.urgency,
                            tint: target.urgency == .none ? .assistantAccent : nil, tintText: .assistantAccent)
            }
            if let due { FactCapsule(text: due, symbol: "flag.fill", urgency: facts.due?.urgency ?? .none) }
            if let effort { FactCapsule(text: effort) }
        }
    }
}

// MARK: Grid block (mockup VC1)

/// An AI suggestion in the hour grid: blue, dashed, with priority, due date and effort instead of time
/// and buttons. A tap opens the suggestion sheet, holding shows a menu (mockup VT1).
struct SuggestionBlock: View {
    @Environment(AppEnvironment.self) private var environment
    let suggestion: PlanSuggestion
    let timeText: String
    var acceptEnabled = true
    let onOpen: () -> Void
    let onAccept: () -> Void
    let onDismiss: () -> Void
    var onOpenTask: (() -> Void)?

    var body: some View {
        let facts = environment.planning.facts(for: suggestion)
        // The block's height is its duration; what does not fit is left out in a fixed order.
        ViewThatFits(in: .vertical) {
            content(facts, time: true, reasonLines: 2)
            content(facts, time: true, reasonLines: 0)
            content(facts, time: false, reasonLines: 0)
            singleLine(facts)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.assistantAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
        // Changed by an answer: solid outline (mockup VA1); otherwise dashed like every suggestion.
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(Color.assistantAccent, style: StrokeStyle(lineWidth: suggestion.previousPosition == nil ? 1 : 1.5,
                                                               dash: suggestion.previousPosition == nil ? [4, 3] : []))
        }
        .foregroundStyle(.assistantAccent)
        .contentShape(RoundedRectangle(cornerRadius: 7))
        .onTapGesture(perform: onOpen)
        .contextMenu {
            SuggestionMenu(acceptEnabled: acceptEnabled, onAccept: onAccept, onOpenTask: onOpenTask, onDismiss: onDismiss)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText(facts))
        .accessibilityIdentifier(suggestion.isRuleBased ? AccessibilityID.DayPlanner.block(suggestion.taskKey) : "suggestion.block")
        .accessibilityAction(named: "Übernehmen", onAccept)
        .accessibilityAction(named: "Verwerfen", onDismiss)
    }

    /// By rules: "Vorschlag: Code-Review, 14:30 bis 15:30, Anspruch hoch. Grund: …" plus the warning that names the task.
    private func accessibilityText(_ facts: SuggestionFacts) -> String {
        guard suggestion.isRuleBased else {
            return SuggestionText.accessibility(suggestion, facts: facts, time: timeText)
        }
        if suggestion.isMovement {
            return String(localized: "Vorschlag: \(suggestion.title), \(timeText). Grund: \(suggestion.reason)")
        }
        var text = DayPlanText.blockAccessibility(title: suggestion.title, time: timeText, load: suggestion.load,
                                                  reason: suggestion.reason)
        if let warning = environment.dayPlanner.warningText(for: suggestion) { text += " " + warning }
        return text
    }

    private func content(_ facts: SuggestionFacts, time: Bool, reasonLines: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            titleLine(facts)
            SuggestionCapsules(facts: facts)
            if suggestion.isRuleBased, suggestion.load != nil {
                FactCapsule(text: DayPlanText.loadWord(suggestion.load), symbol: "gauge.with.dots.needle.50percent")
            }
            if time { Text(timeText).font(.caption2).foregroundStyle(.secondaryText) }
            if reasonLines > 0, !suggestion.reason.isEmpty {
                Text("„\(suggestion.reason)“").font(.caption2).lineLimit(reasonLines)
            }
        }
    }

    /// 15-minute blocks: ✦ title, an urgent due date, P mark.
    private func singleLine(_ facts: SuggestionFacts) -> some View {
        HStack(spacing: 4) {
            Image(systemName: suggestion.originSymbol).font(.caption2)
            Text(suggestion.title).font(.caption.weight(.semibold)).lineLimit(1)
            Spacer(minLength: 0)
            if facts.dueIsUrgent, let due = facts.dueShort {
                FactCapsule(text: due, symbol: "flag.fill", urgency: facts.due?.urgency ?? .none)
            }
            if let priority = facts.priority { PriorityMark(mark: priority) }
        }
    }

    private func titleLine(_ facts: SuggestionFacts) -> some View {
        HStack(spacing: 4) {
            Image(systemName: suggestion.originSymbol).font(.caption2)
            Text(suggestion.title).font(.caption.weight(.semibold)).lineLimit(1)
            Spacer(minLength: 0)
            if suggestion.previousPosition != nil {
                Text("geändert").font(.caption2.weight(.semibold))
            }
            if let priority = facts.priority { PriorityMark(mark: priority) }
        }
    }
}

/// Menu on holding a suggestion (mockup VT1): accept, open the task, dismiss set apart.
struct SuggestionMenu: View {
    var acceptEnabled = true
    let onAccept: () -> Void
    var onOpenTask: (() -> Void)?
    let onDismiss: () -> Void

    var body: some View {
        Button(action: onAccept) { Label("Übernehmen", systemImage: "checkmark") }
            .disabled(!acceptEnabled)
        if let onOpenTask {
            Button(action: onOpenTask) { Label("Aufgabe öffnen", systemImage: "chevron.right") }
        }
        Divider()
        Button(role: .destructive, action: onDismiss) { Label("Verwerfen", systemImage: "xmark") }
    }
}

/// Compact checks on the calendar, explicit actions in the results and at larger sizes.
struct SuggestionButtons: View {
    let showsTitles: Bool
    var acceptEnabled = true
    let onAccept: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        if showsTitles {
            ActionGridLayout {
                Button(action: onAccept) {
                    WrappingTextLabel(text: String(localized: "Übernehmen"), style: .subheadline,
                                      color: UIColor(Color.assistantAccent), bold: true, alignment: .center)
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .secondaryFormAction()
                .tint(Color.assistantAccent)
                .disabled(!acceptEnabled)
                Button(action: onDismiss) {
                    WrappingTextLabel(text: String(localized: "Verwerfen"), style: .subheadline, alignment: .center)
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .secondaryFormAction()
                .tint(.primary)
            }
        } else {
            icons
        }
    }

    private var icons: some View {
        HStack(spacing: 0) {
            Button(action: onAccept) {
                Image(systemName: "checkmark.circle.fill").font(.title2).minimumTapTarget()
            }
            .disabled(!acceptEnabled)
            .opacity(acceptEnabled ? 1 : 0.35)
            .accessibilityLabel("Übernehmen")
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle").font(.title2).foregroundStyle(.secondaryText).minimumTapTarget()
            }
            .accessibilityLabel("Verwerfen")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.assistantAccent)
    }
}

// MARK: Rows (mockup VL1)

/// Shared by the day list, week, month, panel and result sheet. On the result sheet and at
/// accessibility sizes the actions get their own line so the whole title can use the card width.
/// Longer days keep their own form (mockup AO1).
struct SuggestionRow: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    let suggestion: PlanSuggestion
    /// Opens the suggestion in place (result sheet); without it the row presents the sheet itself.
    var onOpen: (() -> Void)?
    var reasonLines = 1
    @State private var showsSheet = false
    @State private var editing: TaskItem?

    var body: some View {
        let facts = environment.planning.facts(for: suggestion)
        let showsTitles = onOpen != nil || typeSize.isAccessibilitySize
        let stacked = showsTitles || typeSize >= .xxLarge
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        layout {
            VStack(alignment: .leading, spacing: 3) {
                header(facts)
                if let placement = SuggestionText.placement(suggestion, includeDay: onOpen != nil, calendar: environment.planning.calendar) {
                    WrappingTextLabel(text: placement, style: .subheadline, identifier: "suggestion.placement", digitWeight: .medium)
                }
                if suggestion.kind == .dayChange {
                    Text(SuggestionText.detail(suggestion, planning: environment.planning)).font(.caption).foregroundStyle(.secondaryText)
                } else {
                    SuggestionCapsules(facts: facts)
                }
                if isWaiting {
                    Label("braucht die längere Arbeitszeit", systemImage: "arrow.turn.down.right").font(.caption2)
                }
                SuggestionStateLabel(suggestion: suggestion)
                if !suggestion.reason.isEmpty && suggestion.kind != .move {
                    WrappingTextLabel(text: String(localized: "„\(suggestion.reason)“"),
                                      style: showsTitles ? .subheadline : .caption1, color: UIColor(Color.secondaryText),
                                      lineLimit: stacked ? 0 : reasonLines)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: openDetails)
            SuggestionButtons(showsTitles: showsTitles, acceptEnabled: !isWaiting,
                              onAccept: { Task { await environment.acceptSuggestion(suggestion) } },
                              onDismiss: { Task { await environment.dismissSuggestion(suggestion) } })
        }
        .padding(.leading, 12)
        .padding(.trailing, showsTitles ? 12 : 4)
        .padding(.vertical, showsTitles ? 12 : 8)
        .background(suggestion.kind == .move ? Color.clear : Color.assistantAccent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.assistantAccent, style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
        .contextMenu {
            SuggestionMenu(acceptEnabled: !isWaiting,
                           onAccept: { Task { await environment.acceptSuggestion(suggestion) } },
                           onOpenTask: task.map { task in { editing = task } },
                           onDismiss: { Task { await environment.dismissSuggestion(suggestion) } })
        }
        .sheet(isPresented: $showsSheet) { SuggestionSheet(suggestion: suggestion).modifier(UITestAppearance()) }
        .sheet(item: $editing) { TaskEditorSheet(task: $0) }
    }

    private func openDetails() {
        if let onOpen { onOpen() } else { showsSheet = true }
    }

    @ViewBuilder
    private func header(_ facts: SuggestionFacts) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 4))
        layout {
            if suggestion.kind == .move {
                WrappingTextLabel(text: suggestion.title, style: .subheadline, bold: true)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { openDetails() }
            } else {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: SuggestionText.symbol(suggestion))
                        .font(.subheadline.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(.assistantAccent)
                        .accessibilityHidden(true)
                    WrappingTextLabel(text: SuggestionText.title(suggestion, calendar: environment.planning.calendar),
                                      style: onOpen == nil ? .subheadline : .headline,
                                      color: UIColor(Color.assistantAccent),
                                      identifier: suggestion.isRuleBased ? AccessibilityID.DayPlanner.block(suggestion.taskKey) : "suggestion.row",
                                      bold: true)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { openDetails() }
                }
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if let priority = facts.priority { PriorityMark(mark: priority) }
            if onOpen != nil && !typeSize.isAccessibilitySize {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(.secondaryText)
                    .accessibilityHidden(true)
            }
        }
    }

    private var task: TaskItem? { environment.planning.taskList.items.first { $0.id.key == suggestion.taskKey } }
    private var isWaiting: Bool { SuggestionText.isWaiting(suggestion, planning: environment.planning) }
}

/// A move at the task it concerns (proposal 2026-11-18, §5): the same row, with "↷ nach Fr 20." as first capsule.
struct MoveSuggestionRow: View {
    let suggestion: PlanSuggestion

    var body: some View {
        SuggestionRow(suggestion: suggestion)
    }
}

/// The target day's side of a move (week, §5): a dashed ghost row without facts and buttons.
struct MoveGhostRow: View {
    @Environment(AppEnvironment.self) private var environment
    let suggestion: PlanSuggestion

    var body: some View {
        let from = suggestion.fromDay.map { $0.startDate(in: environment.planning.calendar).formatted(.dateTime.weekday(.abbreviated).day()) } ?? ""
        Label("von \(from) · \(suggestion.title)", systemImage: "arrow.uturn.right")
            .font(.subheadline)
            .foregroundStyle(.assistantAccent)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.assistantAccent.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
    }
}

// MARK: Sheet (mockup VT1)

/// The sheet of one suggestion: when, the task as a card (priority, due date, source, effort bar),
/// the full reason and the decision. The calendar stays visible behind the half-height sheet.
struct SuggestionSheet: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss
    let suggestion: PlanSuggestion

    var body: some View {
        NavigationStack {
            SuggestionDetail(suggestion: suggestion, onDone: { dismiss() })
                .toolbar { ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.close) { dismiss() } } }
        }
        .presentationDetents(typeSize.isAccessibilitySize || suggestion.isRuleBased ? [.large] : [.fraction(0.3), .medium, .large])
        .presentationBackground(Color(.systemGroupedBackground))
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }
}

/// Content of the suggestion sheet; also a page of the result sheet (mockup VE1). Below the task: moving by
/// hand (mockup VM1) and the conversation about the planning (mockups VK1, VA1).
struct SuggestionDetail: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppEnvironment.self) private var environment
    let suggestion: PlanSuggestion
    let onDone: () -> Void
    @State private var editing: TaskItem?
    /// While typing, the decision buttons step aside so they do not cover the input line.
    @FocusState private var isTyping: Bool
    @State private var isRecordingVoice = false

    private var planning: PlanningModel { environment.planning }
    /// The suggestion as it is now: moving and answers change it while the sheet is open.
    private var live: PlanSuggestion? {
        planning.suggestionBatches.lazy.flatMap(\.suggestions).first { $0.id == suggestion.id }
    }
    private var task: TaskItem? { planning.taskList.items.first { $0.id.key == suggestion.taskKey } }

    var body: some View {
        let current = live ?? suggestion
        let facts = planning.facts(for: current)
        let isWaiting = SuggestionText.isWaiting(current, planning: planning)
        VStack(spacing: 0) {
            detailList(current, facts: facts, isWaiting: isWaiting)
                .padding(.bottom, isTyping ? 12 : 0)
                .background(Color(.systemGroupedBackground))
            if !isTyping && !isRecordingVoice { decision(current, isWaiting: isWaiting) }
        }
        .navigationTitle("Vorschlag")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
        .sheet(item: $editing) { TaskEditorSheet(task: $0) }
        .onChange(of: live == nil) { _, gone in if gone { onDone() } }
    }

    private func detailList(_ current: PlanSuggestion, facts: SuggestionFacts, isWaiting: Bool) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    WrappingTextLabel(text: SuggestionText.title(current, calendar: planning.calendar), style: .headline)
                    let when = SuggestionText.sheetWhen(current, calendar: planning.calendar)
                    if typeSize.isAccessibilitySize {
                        WrappingTextLabel(text: when, style: .subheadline)
                    } else {
                        Label(when, systemImage: SuggestionText.symbol(current))
                            .font(.subheadline).foregroundStyle(.assistantAccent)
                    }
                    SuggestionStateLabel(suggestion: current)
                }
            }
            if let task {
                Section {
                    Button { editing = task } label: { TaskCard(task: task, facts: facts) }
                        .buttonStyle(.plain)
                }
            } else if current.kind == .dayChange {
                Section { Text(SuggestionText.detail(current, planning: planning)).foregroundStyle(.secondaryText) }
            }
            if current.isRuleBased {
                rulesReason(current)
            } else if !current.reason.isEmpty {
                Section {
                    Label {
                        WrappingTextLabel(text: String(localized: "„\(current.reason)“"), color: UIColor(Color.assistantAccent))
                    } icon: {
                        Image(systemName: "sparkles").foregroundStyle(.assistantAccent)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    }
                } header: {
                    Text("Begründung").foregroundStyle(.secondaryText)
                }
            }
            if current.kind != .dayChange, live != nil {
                SuggestionMoveSection(suggestion: current)
                if environment.ai.isSignedIn && !current.isRuleBased {
                    SuggestionConversation(suggestion: current, isFocused: $isTyping, isRecording: $isRecordingVoice)
                }
            }
            Section {
            } footer: {
                if current.isRuleBased {
                    WrappingTextLabel.footnote("Ablehnen entfernt nur diesen Vorschlag. Die anderen bleiben, wie sie sind; neu gerechnet wird erst mit „Neu berechnen“. Erst „Übernehmen“ legt den Block im Plan-Kalender an.")
                } else if isWaiting {
                    WrappingTextLabel.footnote("Übernimm zuerst die längere Arbeitszeit.")
                } else {
                    WrappingTextLabel.footnote("Erst „Übernehmen“ legt den Block im Plan-Kalender an.")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// "Warum hier?" of a placement by rules (mockup b): the demand, the reason and the warning that names the task.
    @ViewBuilder
    private func rulesReason(_ current: PlanSuggestion) -> some View {
        if !current.isMovement {
            Section {
                WrappingTextLabel(text: DayPlanText.loadWord(current.load))
            } header: {
                Text("Anspruch").foregroundStyle(Color.primary)
            }
        }
        Section {
            Label {
                WrappingTextLabel(text: current.reason, color: UIColor(Color.assistantAccent))
            } icon: { Image(systemName: "questionmark.circle").foregroundStyle(.assistantAccent) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: current.reason))
            .accessibilityIdentifier("dayPlanner.detail.reason")
            if let warning = environment.dayPlanner.warningText(for: current) {
                Label {
                    WrappingTextLabel(text: warning, color: UIColor(Color.orangeText))
                } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orangeText) }
            }
        } header: {
            Text("Warum hier?").foregroundStyle(Color.primary)
        }
    }

    private func decision(_ current: PlanSuggestion, isWaiting: Bool) -> some View {
        ActionGridLayout {
            Button {
                Task { await environment.acceptSuggestion(current); onDone() }
            } label: {
                HStack(spacing: 6) {
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: current.isRuleBased ? "checkmark" : "sparkles").accessibilityHidden(true)
                    }
                    Text("Übernehmen")
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 32)
            }
            .primaryFormAction()
            .tint(Color.primary)
            .disabled(isWaiting)
            .accessibilityIdentifier(AccessibilityID.DayPlanner.detailAccept)
            Button(role: .destructive) {
                Task { await environment.dismissSuggestion(current); onDone() }
            } label: {
                Text(current.isRuleBased ? "Ablehnen" : "Verwerfen")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .secondaryFormAction()
            .foregroundStyle(.redText)
            .accessibilityIdentifier(AccessibilityID.DayPlanner.detailReject)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(.systemBackground))
    }
}

/// "✎ von dir verschoben · war 14:00" or "geändert · war 18:00" (mockups VM1, VA1).
struct SuggestionStateLabel: View {
    @Environment(AppEnvironment.self) private var environment
    let suggestion: PlanSuggestion

    var body: some View {
        let calendar = environment.planning.calendar
        if let ai = suggestion.aiPosition {
            Label(suggestion.isRuleBased
                  ? String(localized: "von dir verschoben · Planer: \(Self.difference(ai, suggestion.position, calendar: calendar))")
                  : String(localized: "von dir verschoben · KI: \(Self.difference(ai, suggestion.position, calendar: calendar))"),
                  systemImage: "pencil")
                .font(.caption).foregroundStyle(.secondaryText)
        } else if let previous = suggestion.previousPosition {
            Label("geändert · war \(Self.difference(previous, suggestion.position, calendar: calendar))", systemImage: "arrow.triangle.2.circlepath")
                .font(.caption).foregroundStyle(.assistantAccent)
        }
    }

    /// The earlier position as far as it differs: "09:00", "30 min" or "Mi 18. 09:00 · 30 min".
    static func difference(_ old: SuggestionPosition, _ new: SuggestionPosition, calendar: Calendar) -> String {
        var parts: [String] = []
        if old.day != new.day || old.kind != new.kind {
            parts.append(SuggestionFacts.weekdayDay(old.day, calendar: calendar))
        }
        if let start = old.startMinutes, start != new.startMinutes || !parts.isEmpty { parts.append(DateText.time(minutes: start, calendar: calendar)) }
        if let minutes = old.minutes, minutes != new.minutes { parts.append(CapacityText.duration(minutes)) }
        return parts.isEmpty ? AIPlanner.positionText(old, calendar: calendar) : parts.joined(separator: " · ")
    }
}

/// Day, start and duration of a suggestion, changeable by hand; it stays a suggestion (mockup VM1).
struct SuggestionMoveSection: View {
    @Environment(AppEnvironment.self) private var environment
    let suggestion: PlanSuggestion
    @State private var error: String?

    private var calendar: Calendar { environment.planning.calendar }

    var body: some View {
        Section {
            if !suggestion.isMovement && !suggestion.isStudyBlock {
                DatePicker("Tag", selection: dayBinding, in: environment.planning.today.startDate(in: calendar)..., displayedComponents: .date)
            }
            if suggestion.kind == .block, let start = suggestion.startMinutes, let minutes = suggestion.minutes {
                DatePicker("Beginn", selection: startBinding(start), displayedComponents: .hourAndMinute)
                // Moving the suggestion plans again, so the typed value is applied when the field closes.
                if !suggestion.isMovement && !suggestion.isStudyBlock {
                    ValueStepper("Dauer", value: durationBinding(minutes), in: 15...(6 * 60), step: 15, kind: .durationMinutes,
                                 unit: "min", appliesWhileTyping: false, display: CapacityText.duration)
                }
            }
            if let ai = suggestion.aiPosition {
                Button {
                    Task {
                        await environment.planner.resetSuggestion(suggestion)
                        if suggestion.isRuleBased { await environment.dayPlanner.reassess(batchContaining: suggestion.id) }
                    }
                } label: {
                    Label(suggestion.isRuleBased
                          ? String(localized: "Zurück zum Vorschlag des Planers (\(AIPlanner.positionText(ai, calendar: calendar)))")
                          : String(localized: "Zurück zum Vorschlag der KI (\(AIPlanner.positionText(ai, calendar: calendar)))"),
                          systemImage: "arrow.uturn.backward")
                }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orangeText)
            }
        } header: {
            Text("Von Hand ändern").foregroundStyle(.secondaryText)
        } footer: {
            if !suggestion.isMovement && !suggestion.isStudyBlock && (suggestion.kind == .block || suggestion.kind == .move) {
                WrappingTextLabel.footnote("Ein anderer Tag macht aus dem Block eine Verschiebung. Es bleibt ein Vorschlag, bis du ihn übernimmst.")
            } else {
                WrappingTextLabel.footnote("Es bleibt ein Vorschlag, bis du ihn übernimmst.")
            }
        }
    }

    private var dayBinding: Binding<Date> {
        Binding(get: { suggestion.day.startDate(in: calendar) }, set: { date in
            move(day: PlanDay(date: date, calendar: calendar), start: nil, minutes: nil)
        })
    }

    private func startBinding(_ start: Int) -> Binding<Date> {
        let dayStart = suggestion.day.startDate(in: calendar)
        return Binding(get: { dayStart.addingTimeInterval(TimeInterval(start * 60)) }, set: { date in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            move(day: suggestion.day, start: minutes / 5 * 5, minutes: suggestion.minutes)
        })
    }

    private func durationBinding(_ minutes: Int) -> Binding<Int> {
        Binding(get: { minutes }, set: { move(day: suggestion.day, start: suggestion.startMinutes, minutes: $0) })
    }

    private func move(day: PlanDay, start: Int?, minutes: Int?) {
        Task {
            error = await environment.planner.moveSuggestion(suggestion, day: day, start: start, minutes: minutes)
            if suggestion.isRuleBased { await environment.dayPlanner.reassess(batchContaining: suggestion.id) }
        }
    }
}

/// Talking about the suggestion (mockups VK1, VA1): the exchange of this planning, the change card of the
/// last answer with "Rückgängig" and "Als Vorgabe merken", quick replies and the input line (`FollowUpBar`).
struct SuggestionConversation: View {
    @Environment(AppEnvironment.self) private var environment
    let suggestion: PlanSuggestion
    var isFocused: FocusState<Bool>.Binding
    /// Recording hides the decision bar like typing does (mockup SP6b).
    var isRecording: Binding<Bool> = .constant(false)
    @State private var rule: String?

    static var quickReplies: [String] { [String(localized: "Früher am Tag"), String(localized: "Anderer Tag"), String(localized: "Kürzer")] }

    private var planner: AIPlanner { environment.planner }
    private var batch: SuggestionBatch? {
        environment.planning.suggestionBatches.first { $0.suggestions.contains { $0.id == suggestion.id } }
    }
    private var isSending: Bool { planner.revisingID == suggestion.id }

    private var state: FollowUpState {
        if isSending { return .sending }
        if let error = planner.revisionError { return .failed(error) }
        return .ready
    }

    var body: some View {
        Section {
            FollowUpBar(availability: .available, state: state, place: .planning, quickReplies: Self.quickReplies,
                        placeholder: "Zum Vorschlag etwas sagen …", isFocused: isFocused, isRecording: isRecording,
                        sendIdentity: suggestion, onSend: { send($0) }) {
                ForEach(batch?.conversation ?? []) { message in
                    if message.role == .user {
                        Text(message.text)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .foregroundStyle(.secondaryText)
                    } else {
                        answer(message, isLast: message.id == batch?.conversation?.last?.id)
                    }
                }
            }
        } header: {
            AssistantDiscussionHeading()
        } footer: {
            WrappingTextLabel.footnote("Senden gibt diesen Vorschlag, die übrigen der Planung, deine Änderungen, deine Vorgaben und die Termine dieser Tage an ChatGPT.")
        }
        .alert("Als Vorgabe merken", isPresented: Binding(get: { rule != nil }, set: { if !$0 { rule = nil } })) {
            TextField("Vorgabe", text: Binding(get: { rule ?? "" }, set: { rule = $0 }))
            Button("Merken") { remember() }
            Button("Abbrechen", role: .cancel) { rule = nil }
        } message: {
            Text("Nenne, woran die KI die Aufgaben erkennt, z. B. „Aufgaben aus der Liste Studium nicht nach 18 Uhr“. Vorgaben gelten ohne Gewähr.")
        }
    }

    @ViewBuilder
    private func answer(_ message: SuggestionMessage, isLast: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let changes = message.changes ?? []
            Label(changes.isEmpty ? "Nichts geändert" : "\(changes.count) Vorschläge geändert",
                  systemImage: "sparkles")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.assistantAccent)
            ForEach(changes, id: \.self) { Text($0).font(.caption) }
            ForEach(message.rejected ?? [], id: \.self) { line in
                Label(line, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orangeText)
            }
            if !message.text.isEmpty {
                Text("„\(message.text)“").font(.caption).foregroundStyle(.assistantAccent)
            }
            if isLast {
                HStack(spacing: 12) {
                    if batch?.revisionUndo != nil && !changes.isEmpty {
                        Button("Rückgängig") {
                            guard let id = batch?.id else { return }
                            Task { await planner.undoRevision(of: id) }
                        }
                    }
                    if environment.settings.aiPlanningRules.count < AppSettings.maximumPlanningRules {
                        Button {
                            rule = lastComment
                        } label: {
                            Label("Als Vorgabe merken", systemImage: "plus")
                        }
                    }
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
        }
        .padding(.vertical, 2)
    }

    private var lastComment: String {
        batch?.conversation?.last { $0.role == .user }?.text ?? ""
    }

    private func send(_ comment: String) {
        let comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !comment.isEmpty, !isSending else { return }
        Task { await planner.revise(suggestion, comment: comment) }
    }

    private func remember() {
        let sentence = (rule ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        rule = nil
        guard !sentence.isEmpty else { return }
        environment.settings.aiPlanningRules.append(sentence)
    }
}

/// The task as a card (mockup VT1): priority, due date with distance, source, effort bar; the whole card
/// opens the editor.
struct TaskCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let task: TaskItem
    let facts: SuggestionFacts

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if typeSize.isAccessibilitySize {
                if let priority = facts.priority { PriorityMark(mark: priority) }
                if let due = facts.due {
                    let text = [due.text, facts.dueDistance].compactMap { $0 }.uniqued().joined(separator: " · ")
                    Label {
                        WrappingTextLabel(text: text, style: .caption1)
                    } icon: {
                        Image(systemName: "flag.fill").foregroundStyle(due.urgency.textColor)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    if let priority = facts.priority { PriorityMark(mark: priority) }
                    if let due = facts.due {
                        FactCapsule(text: [due.text, facts.dueDistance].compactMap { $0 }.uniqued().joined(separator: " · "),
                                    symbol: "flag.fill", urgency: due.urgency)
                    }
                    Spacer(minLength: 0)
                }
            }
            Text(([task.container.name] + task.subContainers.map(\.name)).joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondaryText)
            if let bar = facts.bar {
                EffortBar(bar: bar)
            } else if let effort = facts.effort {
                Text("Aufwand \(effort)").font(.caption).foregroundStyle(.secondaryText)
            }
            HStack {
                Text("Aufgabe öffnen").font(.subheadline)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondaryText)
            }
            .foregroundStyle(.tint)
        }
        .contentShape(Rectangle())
    }
}

/// Planned (green), this suggestion (blue) and open (grey) of the task's effort.
struct EffortBar: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let bar: SuggestionFacts.Bar

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout())
            layout {
                Text("Aufwand \(CapacityText.duration(bar.total))").font(.caption.weight(.semibold))
                if !typeSize.isAccessibilitySize { Spacer() }
                Text("danach \(CapacityText.duration(min(bar.total, bar.planned + bar.suggested))) von \(CapacityText.duration(bar.total)) geplant")
                    .font(.caption).foregroundStyle(.secondaryText)
            }
            GeometryReader { proxy in
                let total = CGFloat(max(bar.total, bar.planned + bar.suggested, 1))
                HStack(spacing: 1) {
                    Rectangle().fill(.green).frame(width: proxy.size.width * CGFloat(bar.planned) / total)
                    Rectangle().fill(.assistantAccent).frame(width: proxy.size.width * CGFloat(bar.suggested) / total)
                    Rectangle().fill(Color.secondary.opacity(0.25))
                }
                .clipShape(Capsule())
            }
            .frame(height: 6)
            WrappingTextLabel(text: [bar.planned > 0 ? String(localized: "\(CapacityText.duration(bar.planned)) eingeplant") : nil,
                  String(localized: "+\(CapacityText.duration(bar.suggested)) dieser Vorschlag"),
                  bar.open > 0 ? String(localized: "\(CapacityText.duration(bar.open)) offen") : nil].compactMap { $0 }.joined(separator: " · "),
                              style: .footnote, color: UIColor(Color.secondaryText))
        }
    }
}

/// The existing task editor as a sheet over another sheet (mockup VT1, "Aufgabe öffnen").
struct TaskEditorSheet: View {
    @Environment(AppEnvironment.self) private var environment
    let task: TaskItem

    var body: some View {
        if let provider = environment.taskList.provider(for: task.id.source) {
            TaskEditorView(item: task, provider: provider, calendar: environment.taskList.calendar, containers: [],
                           onDelete: { version in Task { await environment.taskList.delete(task.id, version: version) } },
                           planning: environment.planning) { saved, requested in
                environment.taskList.didSave(saved, requestedAssignees: requested)
                Task { await environment.planning.reload() }
            }
        }
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
