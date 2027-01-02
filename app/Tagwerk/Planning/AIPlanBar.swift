import AIKit
import SwiftUI
import TagwerkCore

/// The AI planning bar (mockups V1, Y1/Y2, Z1, Z3): one row group that appears as the foot of the day's
/// capacity card and as a flat card under the header in week and month. Nothing is sent without a tap (§8.4).
struct AIPlanBar: View {
    @Environment(AppEnvironment.self) private var environment
    let scope: PlanScope
    /// Neighbour pages render before the model adopts their date.
    var displayedDay: PlanDay?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsResult = false
    /// The planning whose suggestions are talked about at once (task E2).
    @State private var discussedBatch: UUID?
    /// Set in the preview of a neighbour page: the open suggestions of that day.
    @Environment(\.dayPageExtras) private var pageExtras

    private var planner: AIPlanner { environment.planner }
    private var planning: PlanningModel { environment.planning }
    /// Only the results of this kind of plan: the day shows the day plan, week and month the period plan.
    private var batches: [SuggestionBatch] {
        (pageExtras?.suggestionBatches ?? planning.suggestionBatches)
            .filter { ($0.scope == .day) == (scope == .day) && $0.origin == .ai }
    }
    private var suggestions: [PlanSuggestion] { batches.flatMap(\.suggestions) }
    private var unscheduledCount: Int { batches.reduce(0) { $0 + $1.unscheduled.count } }
    private var riskCount: Int { batches.reduce(0) { $0 + $1.risks.count } }
    private var warnings: [DayPlanWarning] { batches.flatMap(\.warnings) }

    /// Hidden when the whole period lies in the past.
    var isVisible: Bool { pageExtras != nil || planning.days.contains { !$0.isPast } }

    var body: some View {
        if isVisible {
            VStack(alignment: .leading, spacing: 8) {
                content
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(isPeriodPanel ? 12 : 0)
            .background(isPeriodPanel ? Color(.secondarySystemGroupedBackground) : .clear,
                        in: RoundedRectangle(cornerRadius: 16))
            .sheet(isPresented: $showsResult) { PlanResultSheet(scope: scope).modifier(UITestAppearance()) }
            .sheet(item: Binding(get: { discussedBatch.map(DiscussedBatch.init) }, set: { discussedBatch = $0?.id })) { batch in
                PlanBatchConversationSheet(batchID: batch.id).modifier(UITestAppearance())
            }
        }
    }

    /// The idle period action is its own surface. Only messages and multi-row results need a panel.
    private var isPeriodPanel: Bool {
        scope != .day && environment.ai.isSignedIn && (planner.state != .idle || planner.notice != nil || !batches.isEmpty)
    }

    private var statusLayout: AnyLayout {
        typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
    }

    @ViewBuilder
    private var content: some View {
        if !environment.ai.isSignedIn {
            Button {
                environment.openSettings(.ai)
            } label: {
                PlanningChoiceLabel(title: String(localized: "Für die KI-Planung anmelden"),
                                    symbol: "sparkles", ink: .assistantAccent)
            }
            .buttonStyle(PlanningChoiceStyle(tone: .assistant))
            .accessibilityLabel("Für die KI-Planung anmelden")
            .accessibilityHint("Öffnet die KI-Einstellungen.")
            .accessibilityIdentifier("planning.signIn")
        } else if planner.isPlanning {
            statusLayout {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(Self.progressText(scope)).foregroundStyle(.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { planner.cancel() } label: {
                    Text("Abbrechen").frame(minHeight: 44)
                }
            }
        } else {
            if case .failed(let message) = planner.state {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orangeText)
            }
            if let notice = planner.notice {
                Text(notice).foregroundStyle(.secondaryText)
            }
            if suggestions.isEmpty && unscheduledCount == 0 && riskCount == 0 && warnings.isEmpty && !batches.contains(where: { !($0.waitingKeys ?? []).isEmpty }) {
                actions(retry: isFailed)
            } else {
                summary
                actions(retry: isFailed)
            }
        }
    }

    private var isFailed: Bool {
        if case .failed = planner.state { return true }
        return false
    }

    /// "✦ 2 Vorschläge · 1 h 45   Verwerfen" and the orange line for left-out tasks and risks.
    @ViewBuilder
    private var summary: some View {
        if let text = batches.compactMap(\.summary).last {
            Label(text, systemImage: "sparkles").font(.subheadline).foregroundStyle(.primary)
        }
        ForEach(Array(warnings.enumerated()), id: \.offset) { _, warning in
            let text = DayPlanText.warning(warning) { key in suggestions.first { $0.taskKey == key }?.title ?? key }
            Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.orangeText)
        }
        // In the day, longer hours and moves are rows of the bar (mockup AO1); the grid shows the blocks.
        if scope == .day {
            if let plan = planning.days.first(where: { $0.day == planning.anchor }) {
                ForEach(batches.filter { $0.days.contains(plan.day) }) { batch in
                    DayWaitingPreview(batch: batch, plan: plan)
                }
            }
            ForEach(suggestions.filter { $0.kind == .dayChange }) { suggestion in
                SuggestionRow(suggestion: suggestion)
            }
            let moves = suggestions.filter { $0.kind == .move }
            if !moves.isEmpty {
                // The moves themselves sit at their task rows in the panel (proposal §5).
                let relieved = moves.compactMap { move in
                    planning.taskList.items.first { $0.id.key == move.taskKey }
                        .map { $0.estimateMinutes ?? planning.defaultTaskMinutes }
                }.reduce(0, +)
                Label("\(moves.count) verschieben · \(CapacityText.duration(relieved)) entlastet", systemImage: "arrow.uturn.right")
                    .foregroundStyle(.assistantAccent)
            }
        }
        statusLayout {
            if suggestions.isEmpty {
                Label("Keine Vorschläge", systemImage: "sparkles")
                    .foregroundStyle(.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Button { showsResult = true } label: {
                    HStack(spacing: 8) {
                        Label(suggestionText, systemImage: "sparkles")
                            .fontWeight(.semibold)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.right").font(.caption).accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.assistantAccent)
                .accessibilityLabel(suggestionText)
                .accessibilityHint("Öffnet das Ergebnis der Planung")
                .accessibilityIdentifier("planning.results")
            }
            Button {
                Task { await planner.dismissAll(scope: scope) }
            } label: {
                Text("Verwerfen").frame(minHeight: 44)
            }
            .foregroundStyle(.secondaryText)
        }
        if unscheduledCount + riskCount > 0 {
            Button {
                showsResult = true
            } label: {
                HStack {
                    Label(leftOutText, systemImage: "exclamationmark.triangle").foregroundStyle(.orangeText)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondaryText)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func actions(retry: Bool) -> some View {
        if suggestions.contains(where: { $0.kind == .dayChange }) {
            Text("„Alle übernehmen“ übernimmt zuerst die längere Arbeitszeit.").font(.caption).foregroundStyle(.secondaryText)
        }
        if !suggestions.isEmpty {
            Button {
                Task { await planner.acceptAll(scope: scope) }
            } label: {
                Label("Alle übernehmen (\(suggestions.count))", systemImage: "checkmark")
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .primaryFormAction()
            ActionGridLayout {
                Button("Neu planen") { start() }
                    .buttonStyle(PlanningChoiceStyle())
                if let batch = batches.max(by: { $0.createdAt < $1.createdAt }) {
                    Button("Alle Vorschläge besprechen") { discussedBatch = batch.id }
                        .buttonStyle(PlanningChoiceStyle(tone: .assistant))
                }
            }
        } else if retry {
            Button("Erneut versuchen") { Task { await planner.retry() } }
                .buttonStyle(.borderedProminent)
        } else {
            let day = displayedDay ?? planning.anchor
            let title = DayPanelText.planTitle(scope: scope, day: day, today: planning.today,
                                               leftCount: planning.leftovers(on: day).count,
                                               calendar: planning.calendar)
            Button(action: start) {
                PlanningChoiceLabel(title: title, symbol: "sparkles", ink: .assistantAccent)
            }
            .buttonStyle(PlanningChoiceStyle(tone: .assistant))
            .accessibilityLabel(title)
            .accessibilityIdentifier("planning.assistant.\(scope.rawValue)")
        }
    }

    private func start() {
        planner.notice = nil
        planner.start(scope: scope, anchor: planning.anchor)
    }

    private var suggestionText: String {
        let minutes = suggestions.compactMap(\.minutes).reduce(0, +)
        let count = String(localized: "\(suggestions.count) Vorschläge")
        return minutes > 0 ? "\(count) · \(CapacityText.duration(minutes))" : count
    }

    private var leftOutText: String {
        var parts: [String] = []
        if unscheduledCount > 0 { parts.append(String(localized: "\(unscheduledCount) nicht eingeplant")) }
        if riskCount > 0 { parts.append(String(localized: "\(riskCount) Risiken")) }
        return parts.joined(separator: " · ")
    }

    static func actionName(_ scope: PlanScope) -> String {
        switch scope {
        case .day: String(localized: "Tag")
        case .week: String(localized: "Woche")
        case .month: String(localized: "Monat")
        }
    }

    /// The button that starts planning: a whole sentence per scope, so that translations can inflect it.
    nonisolated static func planTitle(_ scope: PlanScope) -> String {
        switch scope {
        case .day: String(localized: "Mit KI planen")
        case .week: String(localized: "Woche mit KI planen")
        case .month: String(localized: "Monat mit KI planen")
        }
    }

    static func progressText(_ scope: PlanScope) -> String {
        switch scope {
        case .day: String(localized: "ChatGPT plant den Tag …")
        case .week: String(localized: "ChatGPT plant die Woche …")
        case .month: String(localized: "ChatGPT plant den Monat …")
        }
    }
}

/// Result sheet (mockups Z1, VE1): open suggestions as rows with their facts, left-out tasks with
/// priority, due date and open effort, and risks. A suggestion opens as the next page of the sheet.
struct PlanResultSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let scope: PlanScope
    @State private var path: [PlanSuggestion] = []
    @State private var editing: TaskItem?

    private var batches: [SuggestionBatch] {
        environment.planning.suggestionBatches.filter { ($0.scope == .day) == (scope == .day) && $0.origin == .ai }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                let suggestions = batches.flatMap(\.suggestions)
                if !suggestions.isEmpty {
                    Section {
                        ForEach(suggestions) { suggestion in
                            SuggestionRow(suggestion: suggestion, onOpen: { path.append(suggestion) }, reasonLines: 3)
                                .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
                        }
                    } header: {
                        Text("Vorschläge").foregroundStyle(.secondaryText)
                    }
                }
                let unscheduled = batches.flatMap(\.unscheduled)
                if !unscheduled.isEmpty {
                    Section {
                        ForEach(unscheduled, id: \.taskKey) { entry in
                            UnscheduledRow(entry: entry) { editing = $0 }
                        }
                    } header: {
                        Text("Nicht eingeplant").foregroundStyle(.secondaryText)
                    }
                }
                let risks = batches.flatMap(\.risks)
                if !risks.isEmpty {
                    Section {
                        ForEach(risks, id: \.self) { risk in
                            Label(risk, systemImage: "exclamationmark.triangle").foregroundStyle(.orangeText)
                        }
                    } header: {
                        Text("Risiken").foregroundStyle(.secondaryText)
                    }
                }
            }
            .navigationTitle("Ergebnis der Planung")
            .opaqueNavigationBar()
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: PlanSuggestion.self) { suggestion in
                SuggestionDetail(suggestion: suggestion, onDone: { path.removeAll() })
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { SheetToolbarButton(.done) { dismiss() } }
            }
        }
        .sheet(item: $editing) { TaskEditorSheet(task: $0) }
    }
}

/// A left-out task (mockup VE1): title with P mark, due date and open effort, reason; a tap opens the task.
struct UnscheduledRow: View {
    @Environment(AppEnvironment.self) private var environment
    let entry: UnscheduledTask
    var day: PlanDay? = nil
    var onOpen: ((TaskItem) -> Void)? = nil

    var body: some View {
        if let onOpen, let task = environment.planning.taskList.items.first(where: { $0.id.key == entry.taskKey }) {
            Button { onOpen(task) } label: { content(opensTask: true) }
                .buttonStyle(.plain)
        } else {
            content(opensTask: false)
        }
    }

    private func content(opensTask: Bool) -> some View {
        let facts = environment.planning.facts(for: entry, on: day)
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                WrappingTextLabel(text: entry.title, style: .headline)
                let details = [facts.priority?.text, facts.moveTarget?.text, facts.due?.text, facts.effort].compactMap { $0 }
                if !details.isEmpty {
                    WrappingTextLabel(text: details.joined(separator: " · "), style: .subheadline)
                }
                WrappingTextLabel(text: entry.reason, style: .subheadline, color: UIColor(Color.secondaryText))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if opensTask {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondaryText).accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Short texts for suggestions.
enum SuggestionText {
    static func symbol(_ suggestion: PlanSuggestion) -> String {
        switch suggestion.kind {
        case .dayChange: "clock.badge"
        case .move: "arrow.uturn.right"
        case .block, .assignment: suggestion.isMovement ? "figure.walk" : (suggestion.isRuleBased ? "list.bullet.indent" : "sparkles")
        }
    }

    /// "Mi 09:00 bis 20:00 arbeiten", "Blumen gießen → Do 19." or the task title.
    static func title(_ suggestion: PlanSuggestion, calendar: Calendar) -> String {
        switch suggestion.kind {
        case .move:
            "\(suggestion.title) → \(suggestion.day.startDate(in: calendar).formatted(.dateTime.weekday(.abbreviated).day()))"
        case .dayChange, .block, .assignment:
            suggestion.title
        }
    }

    @MainActor
    static func detail(_ suggestion: PlanSuggestion, planning: PlanningModel) -> String {
        switch suggestion.kind {
        case .dayChange:
            guard let start = suggestion.startMinutes, let end = suggestion.endMinutes else { return String(localized: "Vorschlag") }
            let current = planning.workHours(on: suggestion.day)?.minutes ?? 0
            let added = (end - start) - current
            return current == 0 ? String(localized: "Vorschlag · freier Tag · \(CapacityText.duration(end - start))")
                : String(localized: "Vorschlag · +\(CapacityText.duration(max(0, added))) · nur an diesem Tag")
        case .move:
            return [String(localized: "Vorschlag · verschieben"), due(suggestion, planning: planning)].compactMap { $0 }.joined(separator: " · ")
        case .block, .assignment:
            var parts = [String(localized: "Vorschlag")]
            if let start = suggestion.startMinutes { parts.append(DateText.time(minutes: start, calendar: planning.calendar)) }
            if let minutes = suggestion.minutes { parts.append(CapacityText.duration(minutes)) }
            if let due = due(suggestion, planning: planning) { parts.append(due) }
            return parts.joined(separator: " · ")
        }
    }

    /// "fällig 20.11." / "überfällig seit 15.11." for the suggestion's task, if it has a due date.
    @MainActor
    static func due(_ suggestion: PlanSuggestion, planning: PlanningModel) -> String? {
        guard let due = planning.taskList.items.first(where: { $0.id.key == suggestion.taskKey })?.due else { return nil }
        let day = PlanDay(due)
        let text = day.startDate(in: planning.calendar).formatted(.dateTime.day().month(.twoDigits))
        return day < planning.today ? String(localized: "überfällig seit \(text)") : String(localized: "fällig \(text)")
    }

    /// A block whose longer day is still open (mockup AB1).
    @MainActor
    static func isWaiting(_ suggestion: PlanSuggestion, planning: PlanningModel) -> Bool {
        guard let change = suggestion.dependsOn else { return false }
        return planning.suggestionBatches.contains { $0.suggestions.contains { $0.id == change } }
    }

    /// Lists group suggestions by day. The result sheet mixes days, so it needs the date as well as the actual slot.
    static func placement(_ suggestion: PlanSuggestion, includeDay: Bool, calendar: Calendar, locale: Locale = .current) -> String? {
        guard suggestion.kind == .block || suggestion.kind == .assignment else { return nil }
        var parts: [String] = []
        if includeDay {
            let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                .weekday(.abbreviated).day().month(.abbreviated)
            parts.append(suggestion.day.startDate(in: calendar).formatted(style))
        }
        if let times = times(suggestion, calendar: calendar, locale: locale) {
            parts.append("\(times.from)–\(times.to)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func times(_ suggestion: PlanSuggestion, calendar: Calendar, locale: Locale = .current) -> (from: String, to: String)? {
        guard let start = suggestion.startMinutes else { return nil }
        if suggestion.kind == .dayChange {
            guard let end = suggestion.endMinutes else { return nil }
            return (DateText.time(minutes: start, calendar: calendar, locale: locale),
                    DateText.time(minutes: end == 24 * 60 ? 0 : end, calendar: calendar, locale: locale))
        }
        // Match block creation: the start is a local clock reading, the duration is elapsed time.
        guard let minutes = suggestion.minutes else { return nil }
        let from = suggestion.day.date(wallMinutes: start, calendar: calendar)
        let to = from.addingTimeInterval(TimeInterval(minutes) * 60)
        return (DateText.time(from, calendar: calendar, locale: locale),
                DateText.time(to, calendar: calendar, locale: locale))
    }

    /// Head line of the sheet: "Vorschlag · Mi 18. Nov. · 18:00 bis 18:45", "von Mi 18. nach Fr 20.".
    static func sheetWhen(_ suggestion: PlanSuggestion, calendar: Calendar) -> String {
        let style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).day().month(.abbreviated)
        let date = suggestion.day.startDate(in: calendar).formatted(style)
        switch suggestion.kind {
        case .move:
            let to = SuggestionFacts.weekdayDay(suggestion.day, calendar: calendar)
            guard let from = suggestion.fromDay else { return String(localized: "nach \(to)") }
            let origin = SuggestionFacts.weekdayDay(from, calendar: calendar)
            return String(localized: "von \(origin) nach \(to)")
        case .dayChange, .block, .assignment:
            guard let times = times(suggestion, calendar: calendar) else { return String(localized: "Vorschlag · \(date)") }
            return String(localized: "Vorschlag · \(date) · \(times.from) bis \(times.to)")
        }
    }

    /// VoiceOver text of a grid block.
    static func accessibility(_ suggestion: PlanSuggestion, facts: SuggestionFacts, time: String) -> String {
        [String(localized: "Vorschlag"), suggestion.title, time, facts.priority?.text, facts.due?.text, facts.effort]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// "Mi 18.11. · 14:00 · 45 min" for blocks, "Do 19.11." for work days.
    static func when(_ suggestion: PlanSuggestion, calendar: Calendar) -> String {
        let date = suggestion.day.startDate(in: calendar)
        var parts = [date.formatted(.dateTime.weekday(.abbreviated).day().month(.twoDigits))]
        if let start = suggestion.startMinutes { parts.append(DateText.time(minutes: start, calendar: calendar)) }
        if let minutes = suggestion.minutes { parts.append(CapacityText.duration(minutes)) }
        return parts.joined(separator: " · ")
    }
}

/// Identifies the planning of the sheet "Alle Vorschläge besprechen".
private struct DiscussedBatch: Identifiable {
    let id: UUID
}
