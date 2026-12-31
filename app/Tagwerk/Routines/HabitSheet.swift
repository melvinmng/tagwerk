import SwiftUI
import TagwerkCore

/// Create or edit a habit (design §7.2): name, symbol, what fulfils it, days per week, start, pause, delete.
struct HabitSheet: View {
    @Environment(AppEnvironment.self) private var environment
    let model: HabitsModel
    private var habit: Habit? { draft.original }
    @Environment(\.dismiss) private var dismiss
    @State private var draft: HabitSheetDraft
    @State private var confirmsDeletion = false
    @State private var confirmsDiscard = false
    @State private var showsStaleOriginal = false
    @State private var conflictingOwner: Habit?

    init(model: HabitsModel, habit: Habit?) {
        self.model = model
        _draft = State(initialValue: HabitSheetDraft(habit: habit, today: model.today, calendar: model.calendar))
    }

    private var sources: [HabitSource] { [.manual, .movement, .water, .workout, .steps, .eveningClosed, .journal, .bibleStudy, .reading] }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(form: "Name", text: $draft.values.name)
                        .onChange(of: draft.values.name) { _, value in
                            if value.count > HabitRules.nameLimit { draft.values.name = String(value.prefix(HabitRules.nameLimit)) }
                        }
                } header: {
                    Text("Name").foregroundStyle(.secondaryText)
                }
                Section {
                    ValueStepper("Tage pro Woche", value: $draft.values.daysPerWeek, in: 1...7) { "\($0)" }
                    DatePicker("Zählt ab", selection: $draft.startDate, in: startRange, displayedComponents: .date)
                } footer: {
                    Text("7 bedeutet täglich. Quote: erfüllte Tage ÷ Zieltage, höchstens 100 %. Serie bei weniger als 7: Wochen in Folge mit erreichtem Ziel.")
                        .foregroundStyle(.secondaryText)
                }
                Section {
                    let owners = model.sourceOwners(excluding: habit?.id)
                    ForEach(sources, id: \.self) { candidate in
                        let title = HabitText.sourceTitle(candidate)
                        let owner = owners[candidate]
                        let subtitle = HabitText.sourceSubtitle(candidate, owner: owner)
                        FormSelectionButton(isSelected: draft.values.source == candidate, action: { draft.values.source = candidate }) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title).fixedSize(horizontal: false, vertical: true)
                                if let subtitle {
                                    Text(subtitle).font(.footnote).foregroundStyle(.secondaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .multilineTextAlignment(.leading)
                        }
                        .accessibilityIdentifier("habit.source.\(candidate.rawValue)")
                        .accessibilityLabel(title)
                        .accessibilityValue(subtitle ?? "")
                        .disabled(owner != nil)
                    }
                } header: {
                    Text("Erfüllt durch").foregroundStyle(.secondaryText)
                } footer: {
                    Text(HabitText.sourceFooter).foregroundStyle(.secondaryText)
                }
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 8) {
                        ForEach(HabitText.symbols, id: \.self) { candidate in
                            Button { draft.values.symbol = candidate } label: {
                                Image(systemName: candidate)
                                    .font(.title3)
                                    .frame(width: 44, height: 44)
                                    .background(draft.values.symbol == candidate ? Color.accentColor.opacity(0.2) : Color.clear, in: .rect(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(HabitText.symbolName(candidate))
                            .accessibilityAddTraits(draft.values.symbol == candidate ? .isSelected : [])
                        }
                    }
                } header: {
                    Text("Symbol").foregroundStyle(.secondaryText)
                }
                if habit != nil {
                    Section {
                        Toggle("Pausieren", isOn: $draft.values.isPaused)
                            .accessibilityIdentifier("habit.pause")
                        Button("Gewohnheit löschen", role: .destructive) { confirmsDeletion = true }
                    } footer: {
                        Text("Pausierte Tage zählen weder in die Quote noch brechen sie eine Serie.")
                            .foregroundStyle(.secondaryText)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(habit == nil ? "Neue Gewohnheit" : "Gewohnheit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) {
                        if draft.hasChanges { confirmsDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) { SheetToolbarButton(.done, action: save).disabled(draft.trimmedName.isEmpty) }
            }
            .alert("Gewohnheit nicht gespeichert", isPresented: $showsStaleOriginal) {
                Button("Weiterbearbeiten", role: .cancel) {}
            } message: {
                Text("Die Gewohnheit wurde inzwischen geändert oder gelöscht. Deine Eingaben bleiben im Formular. Kopiere sie bei Bedarf, bevor du den Entwurf verwirfst.")
            }
            .alert("Erfüllt durch", isPresented: Binding(
                get: { conflictingOwner != nil },
                set: { if !$0 { conflictingOwner = nil } }
            ), presenting: conflictingOwner) { _ in
                Button("Weiterbearbeiten", role: .cancel) {}
            } message: { owner in
                Text(HabitText.sourceTitle(owner.source) + "\n" + HabitText.sourceReservation(owner))
            }
            .confirmationDialog("Gewohnheit löschen?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
                Button("Löschen", role: .destructive) {
                    if let habit { model.delete(habit.id, undo: environment.undo) }
                    dismiss()
                }
            } message: {
                Text("Die Gewohnheit und ihre Häkchen werden gelöscht.")
            }
        }
        .interactiveDismissDisabled(draft.hasChanges)
        .alert("Änderungen verwerfen?", isPresented: $confirmsDiscard) {
            Button("Weiterbearbeiten", role: .cancel) {}
            Button("Verwerfen", role: .destructive) { dismiss() }
        }
        .presentationDetents([.large])
    }

    private var startRange: ClosedRange<Date> {
        HabitStartDateSelection.range(existing: habit?.start, today: model.today, calendar: model.calendar)
    }

    private func save() {
        switch draft.save(in: model) {
        case .saved: dismiss()
        case .staleOriginal: showsStaleOriginal = true
        case .sourceTaken(let owner): conflictingOwner = owner
        }
    }
}

struct HabitSheetDraft {
    struct Values: Equatable {
        var name: String
        var symbol: String
        var source: HabitSource
        var daysPerWeek: Int
        var start: PlanDay
        var isPaused: Bool
    }

    let original: Habit?
    private let calendar: Calendar
    private let initial: Values
    var values: Values

    init(habit: Habit?, today: PlanDay, calendar: Calendar) {
        original = habit
        self.calendar = calendar
        initial = Values(name: habit?.name ?? "", symbol: habit?.symbol ?? HabitText.symbols[0],
                         source: habit?.source ?? .manual, daysPerWeek: habit?.daysPerWeek ?? 7,
                         start: habit?.start ?? today, isPaused: habit?.pausedSince != nil)
        values = initial
    }

    var hasChanges: Bool { values != initial }

    var trimmedName: String { values.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    @MainActor
    func save(in model: HabitsModel) -> HabitsModel.SaveResult {
        var value = original ?? Habit(name: trimmedName, symbol: values.symbol, order: model.habits.count, start: values.start)
        value.name = trimmedName
        value.symbol = values.symbol
        value.source = values.source
        value.daysPerWeek = values.daysPerWeek
        value.start = values.start
        let result = model.save(value, replacing: original)
        guard result == .saved else { return result }
        if let original, values.isPaused != (original.pausedSince != nil) { model.setPaused(value.id, values.isPaused) }
        return .saved
    }

    // Only the calendar day is editable, regardless of the time the picker supplies.
    var startDate: Date {
        get { values.start.startDate(in: calendar) }
        set { values.start = PlanDay(date: newValue, calendar: calendar) }
    }
}

/// Keeps an existing start selectable even when it lies outside the current evaluation window.
enum HabitStartDateSelection {
    static func range(existing: PlanDay?, today: PlanDay, calendar: Calendar) -> ClosedRange<Date> {
        let windowStart = HabitRules.window(today: today, calendar: calendar).lowerBound
        let lower = min(existing ?? windowStart, windowStart)
        let upper = max(existing ?? today, today)
        return lower.startDate(in: calendar)...upper.startDate(in: calendar)
    }
}
