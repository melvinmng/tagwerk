import SwiftUI
import TagwerkCore

/// All habits, paused ones too (design §7.1 "Bearbeiten"): sorting, creating, opening the sheet.
struct HabitListView: View {
    let model: HabitsModel
    @State private var sheet: Habit?
    @State private var creating = false
    @State private var adoptingSuggestions = false
    @State private var searchText = ""
    @State private var editMode: EditMode = .inactive

    private var search: HabitListSearch {
        HabitListSearch(habits: model.habits, query: searchText)
    }

    var body: some View {
        let search = self.search
        List {
            Section {
                Text("\(model.todayCounter?.total ?? 0) aktiv")
                Button { creating = true } label: { FormActionLabel("Gewohnheit anlegen", systemImage: "plus.circle") }
                if !model.missingSuggestions.isEmpty {
                    Button { adoptingSuggestions = true } label: { FormActionLabel("Gewohnheiten auswählen", systemImage: "checklist") }
                }
            }
            Section {
                if search.results.isEmpty && !search.query.isEmpty {
                    ContentUnavailableView.search(text: search.query)
                        .listRowBackground(Color.clear)
                }
                ForEach(search.results) { habit in
                    Button { sheet = habit } label: {
                        HStack(spacing: 12) {
                            Image(systemName: habit.symbol).frame(width: 28).foregroundStyle(.secondaryText)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(habit.name)
                                Text(caption(habit)).font(.caption).foregroundStyle(.secondaryText)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .tint(.primary)
                    .accessibilityLabel(Text(verbatim: habit.name))
                    .groupedListRow()
                    .accessibilityValue(Text(verbatim: caption(habit, includeActive: true)))
                    .accessibilityActions { pauseButton(for: habit) }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        pauseButton(for: habit).tint(.indigo)
                    }
                }
                .onMove(perform: search.canReorder ? { from, to in moveHabits(from: from, to: to) } : nil)
            }
        }
        .environment(\.editMode, $editMode)
        .onChange(of: search.canReorder) { _, canReorder in
            if !canReorder { editMode = .inactive }
        }
        .scrollDismissesKeyboard(.interactively)
        .adaptiveListSearch(text: $searchText, prompt: Text("Name oder Quelle"))
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .navigationTitle("Gewohnheiten")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if search.canReorder { EditButton().environment(\.editMode, $editMode) }
        }
        .sheet(item: $sheet) { habit in HabitSheet(model: model, habit: habit) }
        .sheet(isPresented: $creating) { HabitSheet(model: model, habit: nil) }
        .sheet(isPresented: $adoptingSuggestions) { HabitSuggestionSheet(model: model) }
    }

    private func pauseButton(for habit: Habit) -> some View {
        let paused = habit.pausedSince != nil
        return Button { model.setPaused(habit.id, !paused) } label: {
            paused ? Label("Fortsetzen", systemImage: "play.circle") : Label("Pausieren", systemImage: "pause.circle")
        }
    }

    /// "Täglich · Wasserziel erreicht · pausiert".
    private func caption(_ habit: Habit, includeActive: Bool = false) -> String {
        var parts = [HabitText.rhythm(habit.daysPerWeek)]
        if habit.source != .manual { parts.append(HabitText.sourceTitle(habit.source)) }
        if habit.pausedSince != nil {
            parts.append(String(localized: "pausiert"))
        } else if includeActive && HabitRules.isActive(habit, on: model.today, today: model.today) {
            parts.append(String(localized: "Aktiv"))
        }
        return parts.joined(separator: " · ")
    }

    private func moveHabits(from source: IndexSet, to destination: Int) {
        // A drag started before the first keystroke can finish after the filter changed.
        guard search.canReorder else { return }
        var ids = model.habits.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        model.reorder(ids)
    }
}
