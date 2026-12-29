import SwiftUI
import TagwerkCore

/// "Künftig immer" rules for merging placeholder or identical events; each can be deleted.
struct MergeRulesView: View {
    @Environment(AppEnvironment.self) private var environment
    let model: PlanningModel
    @State private var rules: [(key: String, title: String, calendar: String, merges: Bool)] = []
    @State private var searchText = ""

    var body: some View {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let visibleRules = query.isEmpty ? rules : rules.filter { rule in
            rule.title.localizedStandardContains(query) || rule.calendar.localizedStandardContains(query)
        }
        List {
            if !visibleRules.isEmpty {
                Section {
                    ForEach(visibleRules, id: \.key) { rule in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Image(systemName: rule.merges ? "square.stack.3d.up" : "rectangle.split.2x1")
                                .foregroundStyle(Color.accentColor)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                WrappingTextLabel(text: String(localized: "„\(rule.title)“ aus „\(rule.calendar)“"), bold: true)
                                WrappingTextLabel(text: rule.merges ? String(localized: "wird immer zusammengefasst")
                                                                   : String(localized: "bleibt immer getrennt"),
                                                  style: .subheadline, color: UIColor(Color.secondaryText))
                            }
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button("Löschen", role: .destructive) { delete(rule.key) }
                        }
                    }
                } footer: {
                    WrappingTextLabel.footnote("Entstehen über „Künftig immer“ auf einer Vorschlagskarte. Nach dem Löschen fragt Tagwerk wieder.")
                }
            }
        }
        .overlay {
            if visibleRules.isEmpty && !query.isEmpty {
                ContentUnavailableView {
                    Label("Keine passenden Regeln", systemImage: "magnifyingglass")
                        .foregroundStyle(.primary)
                } description: {
                    WrappingTextLabel(text: String(localized: "Ändere den Suchbegriff oder leere das Suchfeld."),
                                      color: UIColor(Color.secondaryText), alignment: .center)
                        .frame(maxWidth: 420)
                }
            } else if rules.isEmpty {
                ContentUnavailableView {
                    Label("Keine Regeln", systemImage: "square.stack.3d.up")
                        .foregroundStyle(.primary)
                } description: {
                    WrappingTextLabel(text: String(localized: "Bei doppelten Terminen fragt Tagwerk, ob du sie zusammenfassen möchtest. Mit „Künftig immer“ speicherst du deine Wahl hier."),
                                      color: UIColor(Color.secondaryText), alignment: .center)
                        .frame(maxWidth: 420)
                }
            }
        }
        .adaptiveListSearch(text: $searchText, prompt: Text("Titel oder Kalender"))
        .autocorrectionDisabled()
        .undoCapsuleHost(.sheet)
        .navigationTitle("Zusammenfassen-Regeln")
        .navigationBarTitleDisplayMode(.inline)
        .task { rules = model.mergeRules() }
    }

    private func delete(_ key: String) {
        Task {
            await model.deleteMergeRule(key: key, undo: environment.undo) { rules = model.mergeRules() }
            rules = model.mergeRules()
        }
    }
}
