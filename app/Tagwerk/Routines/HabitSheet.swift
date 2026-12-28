import SwiftUI
import TagwerkCore

/// Create or edit a habit (design §7.2): name, symbol, what fulfils it, days per week, start, pause, delete.
struct HabitSheet: View {
    @Environment(AppEnvironment.self) private var environment
    let model: HabitsModel
    let habit: Habit?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var symbol = HabitText.symbols[0]
    @State private var source = HabitSource.manual
    @State private var daysPerWeek = 7
    @State private var start = Date()
    @State private var isPaused = false
    @State private var confirmsDeletion = false
    @State private var isLoaded = false

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !trimmedName.isEmpty && (habit != nil || model.canAddHabit) }
    private var sources: [HabitSource] { [.manual, .movement, .water, .workout, .steps, .eveningClosed, .journal, .bibleStudy] }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(form: "Name", text: $name)
                        .onChange(of: name) { _, value in
                            if value.count > HabitRules.nameLimit { name = String(value.prefix(HabitRules.nameLimit)) }
                        }
                } header: {
                    Text("Name").foregroundStyle(.secondaryText)
                }
                Section {
                    ValueStepper("Tage pro Woche", value: $daysPerWeek, in: 1...7) { "\($0)" }
                    DatePicker("Zählt ab", selection: $start, in: startRange, displayedComponents: .date)
                } footer: {
                    Text("7 bedeutet täglich. Quote: erfüllte Tage ÷ Zieltage, höchstens 100 %. Serie bei weniger als 7: Wochen in Folge mit erreichtem Ziel.")
                        .foregroundStyle(.secondaryText)
                }
                Section {
                    let taken = model.takenSources(excluding: habit?.id)
                    ForEach(sources, id: \.self) { candidate in
                        let title = HabitText.sourceTitle(candidate)
                        let subtitle = HabitText.sourceSubtitle(candidate)
                        FormSelectionButton(isSelected: source == candidate, action: { source = candidate }) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(title).fixedSize(horizontal: false, vertical: true)
                                if let subtitle {
                                    Text(subtitle).font(.footnote).foregroundStyle(.secondaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .multilineTextAlignment(.leading)
                        }
                        .accessibilityLabel(title)
                        .accessibilityValue(subtitle ?? "")
                        .disabled(taken.contains(candidate))
                    }
                } header: {
                    Text("Erfüllt durch").foregroundStyle(.secondaryText)
                } footer: {
                    Text(HabitText.sourceFooter).foregroundStyle(.secondaryText)
                }
                Section {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 8) {
                        ForEach(HabitText.symbols, id: \.self) { candidate in
                            Button { symbol = candidate } label: {
                                Image(systemName: candidate)
                                    .font(.title3)
                                    .frame(width: 44, height: 44)
                                    .background(symbol == candidate ? Color.accentColor.opacity(0.2) : Color.clear, in: .rect(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(HabitText.symbolName(candidate))
                            .accessibilityAddTraits(symbol == candidate ? .isSelected : [])
                        }
                    }
                } header: {
                    Text("Symbol").foregroundStyle(.secondaryText)
                }
                if habit != nil {
                    Section {
                        Toggle("Pausieren", isOn: $isPaused)
                        Button("Gewohnheit löschen", role: .destructive) { confirmsDeletion = true }
                    } footer: {
                        Text("Pausierte Tage zählen weder in die Quote noch brechen sie eine Serie.")
                            .foregroundStyle(.secondaryText)
                    }
                } else if !model.canAddHabit {
                    Section {} footer: {
                        Text("Höchstens \(HabitRules.maximumActive) aktive Gewohnheiten. Pausiere oder lösche eine, um eine neue anzulegen.")
                            .foregroundStyle(.secondaryText)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(habit == nil ? "Neue Gewohnheit" : "Gewohnheit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { SheetToolbarButton(.done, action: save).disabled(!canSave) }
            }
            .confirmationDialog("Gewohnheit löschen?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
                Button("Löschen", role: .destructive) {
                    if let habit { model.delete(habit.id, undo: environment.undo) }
                    dismiss()
                }
            } message: {
                Text("Die Gewohnheit und ihre Häkchen werden gelöscht.")
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.large])
    }

    private var startRange: ClosedRange<Date> {
        HabitStartDateSelection.range(existing: habit?.start, today: model.today, calendar: model.calendar)
    }

    private func load() {
        guard !isLoaded else { return }
        isLoaded = true
        let calendar = model.calendar
        start = HabitStartDateSelection.initial(existing: habit?.start, today: model.today, calendar: calendar)
        guard let habit else { return }
        name = habit.name
        symbol = habit.symbol
        source = habit.source
        daysPerWeek = habit.daysPerWeek
        isPaused = habit.pausedSince != nil
    }

    private func save() {
        let day = PlanDay(date: start, calendar: model.calendar)
        var value = habit ?? Habit(name: trimmedName, symbol: symbol, order: model.habits.count, start: day)
        value.name = trimmedName
        value.symbol = symbol
        value.source = source
        value.daysPerWeek = daysPerWeek
        value.start = day
        model.save(value)
        if habit != nil, isPaused != (habit?.pausedSince != nil) { model.setPaused(value.id, isPaused) }
        dismiss()
    }
}

/// Keeps an existing start selectable even when it lies outside the current evaluation window.
enum HabitStartDateSelection {
    static func initial(existing: PlanDay?, today: PlanDay, calendar: Calendar) -> Date {
        (existing ?? today).startDate(in: calendar)
    }

    static func range(existing: PlanDay?, today: PlanDay, calendar: Calendar) -> ClosedRange<Date> {
        let windowStart = HabitRules.window(today: today, calendar: calendar).lowerBound
        let lower = min(existing ?? windowStart, windowStart)
        let upper = max(existing ?? today, today)
        return lower.startDate(in: calendar)...upper.startDate(in: calendar)
    }
}
