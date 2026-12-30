import SwiftUI
import TagwerkFinance

struct FinanceCalculatorsPage: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var searchText = ""

    var body: some View {
        let store = environment.financeStore
        let saved = store.calculations()
        let filtered = saved.filter { calculationMatchesSearch($0, query: searchText) }

        List {
            Section {
                ForEach(FinanceCalculationKind.allCases, id: \.self) { kind in
                    Button { open(kind) } label: {
                        FormActionLabel(verbatim: kind.title, systemImage: kind.symbol)
                    }
                    .accessibilityIdentifier("financeCalculator.open.\(kind.rawValue)")
                }
            }

            Section {
                HStack {
                    WrappingFieldPrompt("Gespeicherte Rechnungen suchen", isEmpty: searchText.isEmpty) {
                        TextField("", text: $searchText)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .submitLabel(.search)
                            .accessibilityIdentifier("financeCalculator.search")
                    }
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill").minimumTapTarget()
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Suche leeren")
                        .accessibilityIdentifier("financeCalculator.clearSearch")
                    }
                }
                if saved.isEmpty {
                    Text("Noch keine gespeicherten Rechnungen").foregroundStyle(.secondaryText)
                }
                if !saved.isEmpty && filtered.isEmpty {
                    Text("Keine passenden Rechnungen").foregroundStyle(.secondaryText)
                }
                ForEach(filtered, id: \.id) { calculation in
                    Button { open(calculation.kind, saved: calculation.id) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            WrappingTextLabel(text: calculation.title, style: .headline)
                            AdaptiveValueRow {
                                WrappingTextLabel(text: calculation.kind.title, style: .footnote, color: UIColor(Color.secondaryText))
                            } value: {
                                Text(calculation.createdAt, format: .dateTime.day().month().year())
                                    .font(.footnote).foregroundStyle(.secondaryText)
                            }
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) { store.deleteCalculation(calculation.id, undo: environment.undo) } label: {
                            Label("Löschen", systemImage: "trash")
                        }
                    }
                }
            } header: {
                Text("Gespeichert").foregroundStyle(.secondaryText)
            }
        }
        .navigationTitle("Rechner")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func open(_ kind: FinanceCalculationKind, saved: UUID? = nil) {
        environment.pluginPath.append(.finance(.calculator(kind, saved: saved)))
    }
}

func calculationMatchesSearch(_ calculation: FinanceCalculationRecord, query: String) -> Bool {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !term.isEmpty else { return true }
    return calculation.title.localizedCaseInsensitiveContains(term)
        || calculation.kind.title.localizedCaseInsensitiveContains(term)
}
