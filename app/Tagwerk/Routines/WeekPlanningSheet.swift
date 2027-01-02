import SwiftUI
import TagwerkCore

/// The guided weekly planning (#164): five steps with "Weiter" and "Zurück", every step optional. The reflection of the
/// reviewed week is saved when the step changes and when the sheet closes; nothing is sent from here.
struct WeekPlanningSheet: View {
    @State private var model: WeekPlanningModel
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    init(model: WeekPlanningModel) {
        _model = State(initialValue: model)
    }

    private var weekTitle: String {
        let start = model.step == .review || model.step == .reflection ? model.reviewedWeek : model.plannedWeek
        return WeekReview.title(weekStart: start, calendar: model.calendar)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TimelineView(.everyMinute) { context in
                    stepList
                        .onChange(of: model.step, initial: true) { _, step in
                            if step == .deadlines || step == .plan { refreshCapacity() }
                        }
                        .onChange(of: context.date) { _, _ in refreshCapacity() }
                        .onChange(of: environment.planning.pendingClearToken) { _, _ in refreshCapacity() }
                }
                navigation
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Wochenplanung")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.close) { close() } }
            }
            .task { await model.load() }
            .safeAreaInset(edge: .top) { ReflectionFailureBar(model: model.weekReview) }
        }
        .interactiveDismissDisabled(model.weekReview.hasUnsavedReflection)
    }

    private var stepList: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    StepBar(number: model.stepNumber, count: model.stepCount)
                    Text(weekTitle).font(.footnote.weight(.semibold)).foregroundStyle(.secondaryText)
                    Text(model.stepTitle).font(.title2.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(Self.stepSubtitle(number: model.stepNumber, count: model.stepCount, next: model.nextStepTitle))
                        .font(.subheadline).foregroundStyle(.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
            switch model.step {
            case .review: reviewSteps
            case .reflection:
                WeekReflectionFields(reflection: Bindable(model.weekReview).reflection, inPlanning: true)
                    .disabled(!model.weekReview.canEditReflection)
            case .deadlines: deadlineSteps
            case .plan: planSteps
            case .habits: habitSteps
            }
        }
        .id(model.step)
        .alert("Hinweis", isPresented: Binding(get: { model.assignmentError != nil }, set: { if !$0 { model.assignmentError = nil } })) {
            Button("OK") { model.assignmentError = nil }
        } message: { Text(model.assignmentError ?? "") }
    }

    private var navigation: some View {
        ActionGridLayout {
            if !model.isFirstStep {
                Button { model.back() } label: { Text("Zurück").frame(maxWidth: .infinity) }
                    .secondaryFormAction()
                    .tint(.primary)
            }
            if model.isLastStep {
                Button(action: finish) { Text("Fertig").frame(maxWidth: .infinity) }
                    .primaryFormAction()
            } else {
                Button { model.next() } label: { Text("Weiter").frame(maxWidth: .infinity) }
                    .primaryFormAction()
            }
        }
        .disabled(model.isAssigning)
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(Color(uiColor: .systemBackground))
    }

    @discardableResult
    private func close() -> Bool {
        guard model.close() else { return false }
        environment.routines.closeSheet()
        return true
    }

    /// "Fertig": the planning is done, so the card "Wochenplanung" in "Planen" stays away for today (RO15b).
    private func finish() {
        guard close() else { return }
        environment.routines.hideWeekPlanningCardToday()
    }

    // MARK: 1 Review

    @ViewBuilder
    private var reviewSteps: some View {
        let review = model.weekReview
        Section {
            if let result = review.review {
                WeekSummaryRows(review: result, model: review)
            } else {
                ProgressView()
            }
            ForEach(review.habitSummaries) { summary in
                HStack {
                    Label(summary.habit.name, systemImage: summary.habit.symbol)
                    Spacer()
                    Text(WeekReflectionSections.countText(summary)).monospacedDigit().foregroundStyle(.secondaryText)
                }
            }
        } footer: {
            Text("Diese Übersicht ist schreibgeschützt. Tagwerk sendet sie nicht an ChatGPT.").foregroundStyle(.secondaryText)
        }
        Section {
            Button {
                if close() { environment.router.open(.review) }
            } label: {
                HStack {
                    Text("Ganzen Wochenrückblick öffnen")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .tint(.primary)
        }
    }

    private func refreshCapacity() {
        guard !model.isAssigning, model.step == .plan || model.step == .deadlines else { return }
        Task { await model.reloadDeadlines() }
    }

    private var capacityFailure: some View {
        Section {
            Text("Die Kapazität konnte nicht berechnet werden. Prüfe die Aufwandswerte.")
                .fixedSize(horizontal: false, vertical: true)
            Button("Erneut versuchen") { Task { await model.reloadDeadlines() } }
        }
    }

    // MARK: 3 Deadlines

    @ViewBuilder
    private var deadlineSteps: some View {
        if model.overview == nil && !model.capacityFailed {
            ProgressView()
        } else {
            if model.capacityFailed { capacityFailure }
            loadedDeadlines
        }
    }

    @ViewBuilder
    private var loadedDeadlines: some View {
        let entries = model.deadlines
        let overdue = entries.filter { $0.status != .upcoming }
        let upcoming = entries.filter { $0.status == .upcoming }
        if !overdue.isEmpty {
            Section { deadlineRows(overdue) } header: {
                Text("Überfällig").foregroundStyle(.secondaryText)
            }
        }
        Section {
            if upcoming.isEmpty {
                Text("Keine weiteren Fälligkeiten.").foregroundStyle(.secondaryText)
            } else {
                deadlineRows(upcoming)
            }
        } header: {
            if !overdue.isEmpty { Text(weekTitle).foregroundStyle(.secondaryText) }
        } footer: {
            Text("Aufgaben mit Fälligkeit in dieser Woche oder früher, dazu die Deadlines aus deinen Kalendern.")
                .foregroundStyle(.secondaryText)
        }
    }

    private func deadlineRows(_ entries: [WeekPlanningModel.Deadline]) -> some View {
        ForEach(entries.indices, id: \.self) { index in
            let entry = entries[index]
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Label(entry.title, systemImage: entry.isEvent ? "flag.fill" : "checklist")
                    .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                    Text(Self.dayText(entry.day, calendar: model.calendar, locale: locale))
                    if let time = entry.time {
                        Text(DateText.time(time, calendar: model.calendar, locale: locale))
                    } else if !entry.isEvent {
                        Text("Ohne Uhrzeit")
                    }
                    if entry.status == .overdueToday {
                        Text("Heute überfällig").foregroundStyle(.orangeText)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: 4 Plan

    @ViewBuilder
    private var planSteps: some View {
        if let overview = model.overview {
            WeekCapacitySections(overview: overview, model: model)
        } else if model.capacityFailed {
            capacityFailure
        } else {
            ProgressView()
        }
        Section {
            Button {
                openPlanWeek()
            } label: {
                HStack {
                    Label("Wochenansicht öffnen", systemImage: "calendar")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .disabled(!model.isLoaded || model.isAssigning)
            .accessibilityIdentifier(AccessibilityID.WeekPlanning.openCalendar)
            .tint(.primary)
        } footer: {
            Text("In der Wochenansicht kannst du selbst planen oder den KI-Plan starten. Beim Öffnen wird nichts gesendet.")
                .foregroundStyle(.secondaryText)
        }
    }

    private func openPlanWeek() {
        if model.openPlanWeek() { environment.routines.closeSheet() }
    }

    // MARK: 5 Habits and appointments

    @ViewBuilder
    private var habitSteps: some View {
        Section {
            WeekPlanningChecklist(reflection: Bindable(model.weekReview).reflection)
                .disabled(!model.weekReview.canEditReflection)
        }
        let habits = environment.habits.habits.filter { $0.pausedSince == nil }
        Section {
            if habits.isEmpty { Text("Keine aktive Gewohnheit.").foregroundStyle(.secondaryText) }
            ForEach(habits) { habit in Label(habit.name, systemImage: habit.symbol) }
            NavigationLink("Gewohnheiten bearbeiten") { HabitListView(model: environment.habits) }
        } header: {
            Text("Gewohnheiten").foregroundStyle(.secondaryText)
        }
    }

    // MARK: Texts

    /// "Schritt 2 von 5".
    static func stepText(number: Int, count: Int) -> String {
        String(localized: "Schritt \(number) von \(count)")
    }

    /// "Schritt 2 von 5 · danach: Fälligkeiten der neuen Woche"; on the last step only "Schritt 5 von 5".
    static func stepSubtitle(number: Int, count: Int, next: String?) -> String {
        guard let next else { return stepText(number: number, count: count) }
        return String(localized: "Schritt \(number) von \(count) · danach: \(next)")
    }

    /// "Mo. 23.11."
    static func dayText(_ day: PlanDay, calendar: Calendar, locale: Locale = .current) -> String {
        DateText.shortWeekday(day, calendar: calendar, locale: locale) + " " + DateText.numericDay(day, calendar: calendar, locale: locale)
    }
}

/// Five segments, one per step: the steps up to the current one are filled (RO12b). Decoration; the value is on the heading.
private struct StepBar: View {
    let number: Int
    let count: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...max(1, count), id: \.self) { index in
                Capsule().fill(index <= number ? Color.accentColor : Color(.systemFill)).frame(height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}
