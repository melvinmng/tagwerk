import GitHubKit
import SwiftUI
import TagwerkCore

/// The sheet "Warte auf …": whom the task waits for, when to follow up and what for. It writes only the mark; nothing is sent to the
/// source, so there is no version conflict with it.
struct WaitingSheet: View {
    @State private var model: WaitingSheetModel
    @Environment(AppEnvironment.self) private var environment

    init(model: WaitingSheetModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.headTitle).font(.headline)
                        if let detail = model.headDetail {
                            Text(detail).font(.subheadline).foregroundStyle(.secondaryText)
                        }
                    }
                    if let skipped = model.skippedText {
                        Label(skipped, systemImage: "arrow.trianglehead.2.clockwise").font(.footnote).foregroundStyle(.secondaryText)
                    }
                } header: {
                    Text("Warte auf …")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(.isHeader)
                }

                WaitingFormSections(model: model)

                if !model.chosenDayText.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Nachfassen", systemImage: "bell.badge").font(.subheadline)
                        Text(model.chosenDayText).font(.title2.bold())
                        if !model.personName.isEmpty { Text(model.personName).font(.headline) }
                    }.listRowBackground(Color.teal.opacity(0.12))
                }
                WaitingPlanningSection(model: model)

                Section {
                    Text(model.footer).font(.footnote).foregroundStyle(.secondaryText)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { environment.waiting.sheet = nil } label: {
                        Label("Abbrechen", systemImage: "xmark").labelStyle(.iconOnly)
                    }
                    .accessibilityLabel("Abbrechen")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        let model = self.model
                        Task { await environment.waiting.save(model.draft, for: model.tasks, deleteFutureBlocks: model.deletesBlocks) }
                    } label: {
                        Label("Sichern", systemImage: "checkmark").labelStyle(.iconOnly)
                    }
                    .accessibilityLabel("Sichern")
                    .accessibilityIdentifier(AccessibilityID.Waiting.sheetSave)
                }
            }
        }
        .modifier(UITestAppearance())
        .presentationDetents([.large])
    }
}

/// The section "Planung": which planned day goes away and whether the future time blocks are deleted. Only when saving puts a task to
/// rest that is planned.
struct WaitingPlanningSection: View {
    @Bindable var model: WaitingSheetModel

    var body: some View {
        if model.showsPlanning {
            Section("Planung") {
                if let planned = model.plannedDaysText {
                    Label(planned, systemImage: "calendar.badge.minus")
                        .accessibilityIdentifier(AccessibilityID.Waiting.sheetPlanning)
                }
                if let blocks = model.futureBlocksText {
                    Toggle(blocks, isOn: $model.deleteFutureBlocks)
                        .accessibilityIdentifier(AccessibilityID.Waiting.sheetFutureBlocks)
                }
            }
        }
    }
}

/// The sections "Zuständig", "Nachfassen am" and "Worauf" of a form: shared by the sheet and the task editor, so both ask the same way.
struct WaitingFormSections: View {
    @Bindable var model: WaitingSheetModel
    @State private var showsDatePicker: Bool
    @State private var pickedDate: Date
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize

    init(model: WaitingSheetModel) {
        self.model = model
        let isDate: Bool
        if case let .date(day) = model.choice { isDate = day >= model.earliestDay } else { isDate = false }
        _showsDatePicker = State(initialValue: isDate)
        _pickedDate = State(initialValue: model.pickedDate.startDate(in: model.calendar))
    }

    var body: some View {
        Section {
            if model.isGitHubFollowUp {
                Text(model.personName.isEmpty ? String(localized: "Offene GitHub-Abhängigkeit") : model.personName)
                    .accessibilityIdentifier(AccessibilityID.Waiting.sheetPerson)
            } else {
                TextField("Name", text: $model.personName)
                    .accessibilityIdentifier(AccessibilityID.Waiting.sheetPerson)
                    .onChange(of: model.personName) { _, _ in model.personTextChanged() }
            }
            let suggestions = model.isGitHubFollowUp ? [] : self.suggestions
            if !suggestions.isEmpty {
                WaitingChips {
                    ForEach(suggestions, id: \.self) { suggestion in
                        Button { model.pick(suggestion) } label: { chip(suggestion.name, isSelected: false) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(suggestion.name)
                            .accessibilityIdentifier(AccessibilityID.Waiting.suggestion(suggestion.name))
                    }
                }
            }
        } header: {
            if model.isGitHubFollowUp {
                Text("GitHub").foregroundStyle(.secondaryText)
            } else {
                Text("Zuständig (optional)").foregroundStyle(.secondaryText)
            }
        }

        Section {
            WaitingChips {
                ForEach(model.quickChoices) { quick in
                    let isSelected = model.isSelected(quick)
                    Button { select(quick) } label: { chip(quick.title, isSelected: isSelected) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(quick.title)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityIdentifier(AccessibilityID.Waiting.followUpChoice(quick.key))
                }
            }
            if showsDatePicker {
                DatePicker("Datum", selection: $pickedDate, in: model.earliestDay.startDate(in: model.calendar)...,
                           displayedComponents: .date)
                    .environment(\.calendar, model.calendar)
                    .onChange(of: pickedDate) { _, date in
                        model.choice = .date(PlanDay(date: date, calendar: model.calendar))
                    }
            }
            if !model.chosenDayText.isEmpty {
                WrappingTextLabel(text: model.chosenDayText, style: .headline)
            }
            WrappingTextLabel(text: model.hint, style: .footnote, color: UIColor(named: "TextSecondary") ?? .secondaryLabel)
        } header: {
            Text("Nachfassen am").foregroundStyle(.secondaryText)
        }

        Section {
            TextField("Worauf wartest du?", text: $model.note)
        } header: {
            Text("Worauf (optional)").foregroundStyle(.secondaryText)
        }
    }

    private func select(_ quick: WaitingSheetModel.QuickChoice) {
        switch quick.choice {
        case .date:
            showsDatePicker = true
            model.choice = .date(PlanDay(date: pickedDate, calendar: model.calendar))
        default:
            showsDatePicker = false
            model.choice = quick.choice
        }
    }

    /// Names used before, friends and the other assignees, narrowed by what is typed. Friends are read here, on the device only.
    private var suggestions: [WaitingPersonSuggestions.Suggestion] {
        let assignees = model.tasks.count == 1 ? (model.tasks[0].assignees ?? []) : []
        let viewer = (environment.taskList.provider(for: .github) as? GitHubTaskProvider)?.login
        return WaitingPersonSuggestions.make(
            recent: environment.waitingStore.recentPersonNames(limit: WaitingPersonSuggestions.limit),
            friends: environment.friendsStore.friends().map { (id: $0.id, name: $0.displayName) },
            assignees: assignees, viewer: viewer, query: model.personName)
    }

    private func chip(_ text: String, isSelected: Bool) -> some View {
        HStack(spacing: 4) {
            if isSelected { Image(systemName: "checkmark").font(.caption.weight(.bold)).accessibilityHidden(true) }
            if typeSize.isAccessibilitySize {
                WrappingTextLabel(text: text, style: .subheadline)
            } else {
                Text(text).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .background(Capsule().fill(isSelected ? Color.accentColor.opacity(0.18) : Color(.tertiarySystemFill)))
        .overlay(Capsule().strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5))
        .contentShape(Capsule())
    }
}

/// Lays the chips side by side and in rows; at the large text sizes one below the other.
private struct WaitingChips<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(ProjectBoardFlowLayout(spacing: 8))
        layout { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The sheet "Warte auf …", the date picker of "Nachfassen verschieben" and the question after "Antwort erhalten" for every place
/// without a row of its own. Applied once, at the root of the app.
private struct WaitingPresentations: ViewModifier {
    @Environment(AppEnvironment.self) private var environment

    func body(content: Content) -> some View {
        let waiting = environment.waiting
        content
            .sheet(item: Bindable(waiting).sheet) { request in
                WaitingSheet(model: waiting.makeSheetModel(for: request))
            }
            .sheet(item: Bindable(waiting).moveDateRequest) { task in
                moveDateSheet(for: task)
            }
            .confirmationDialog(answerTitle, isPresented: answerIsPresented, titleVisibility: .visible) {
                if let task = waiting.answerPrompt?.task { WaitingAnswerButtons(task: task) }
            }
    }

    private func moveDateSheet(for task: TaskItem) -> some View {
        let calendar = environment.planning.calendar
        return BulkDateSheet(title: "Nachfassen am", calendar: calendar) { date in
            let day = PlanDay(date: date, calendar: calendar)
            Task { await environment.waiting.moveFollowUp(task, to: day) }
        }
    }

    private var answerTitle: String {
        guard let task = environment.waiting.answerPrompt?.task else { return "" }
        return WaitingModel.answerQuestion(for: task)
    }

    private var answerIsPresented: Binding<Bool> {
        Binding(
            get: { environment.waiting.answerPrompt?.surface == .other },
            set: { if !$0, environment.waiting.answerPrompt?.surface == .other { environment.waiting.answerPrompt = nil } })
    }
}

extension View {
    func waitingPresentations() -> some View {
        modifier(WaitingPresentations())
    }
}
