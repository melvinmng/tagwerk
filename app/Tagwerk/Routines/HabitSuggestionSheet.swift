import SwiftUI
import TagwerkCore

/// Shows missing suggestions and previews which ones will need a manual check.
struct HabitSuggestionSheet: View {
    let model: HabitsModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss
    @State private var suggestions: [HabitSuggestion] = []
    @State private var selected: Set<String> = []
    @State private var isLoaded = false

    var body: some View {
        let chosen = suggestions.filter { selected.contains($0.key) }
        let plan = HabitSuggestions.plan(selected: chosen, existing: model.habits)
        NavigationStack {
            Form {
                Section {
                    ForEach(suggestions) { suggestion in
                        Button {
                            if selected.contains(suggestion.key) { selected.remove(suggestion.key) } else { selected.insert(suggestion.key) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selected.contains(suggestion.key) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(suggestion.key) ? Color.accentColor : Color.secondaryText)
                                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                    .accessibilityHidden(true)
                                if !typeSize.isAccessibilitySize {
                                    Image(systemName: suggestion.symbol)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 23, height: 23)
                                        .frame(width: 28)
                                        .foregroundStyle(.secondaryText)
                                        .accessibilityHidden(true)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    WrappingTextLabel(text: suggestion.name)
                                    if let note = note(for: suggestion, in: plan), note != suggestion.name {
                                        WrappingTextLabel(text: note, style: .caption1, color: UIColor(Color.secondaryText))
                                    }
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected.contains(suggestion.key) ? .isSelected : [])
                    }
                } header: {
                    Text("\(selected.count) von \(suggestions.count) ausgewählt")
                        .foregroundStyle(.secondaryText)
                } footer: {
                    WrappingTextLabel.footnote("Jede automatische Quelle gilt für eine Gewohnheit. Ist sie schon vergeben, hakst du die neue Gewohnheit von Hand ab.")
                }
            }
            .navigationTitle("Gewohnheiten auswählen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.apply) {
                        model.adopt(chosen)
                        dismiss()
                    }
                    .disabled(chosen.isEmpty)
                }
            }
            .onAppear {
                guard !isLoaded else { return }
                isLoaded = true
                // The names are read now, so they follow the language of this moment.
                suggestions = model.missingSuggestions
                selected = Set(suggestions.map(\.key))
            }
        }
    }

    /// Shows the automatic source or explains why the habit will be checked manually.
    private func note(for suggestion: HabitSuggestion, in plan: HabitSuggestions.Plan) -> String? {
        if let adoption = plan.adoptions.first(where: { $0.suggestion.key == suggestion.key }) {
            if adoption.fellBackToManual {
                return String(localized: "Quelle schon vergeben: Du hakst sie von Hand ab.")
            }
            if suggestion.source != .manual { return HabitText.sourceTitle(suggestion.source) }
        }
        return nil
    }
}
