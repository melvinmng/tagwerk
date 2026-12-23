import SwiftUI
import TagwerkFinance

struct FinanceCalculatorsPage: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let store = environment.financeStore
        let saved = store.calculations()

        List {
            Section {
                ForEach(FinanceCalculationKind.allCases, id: \.self) { kind in
                    Button { open(kind) } label: {
                        FormActionLabel(verbatim: kind.title, systemImage: kind.symbol)
                    }
                    .accessibilityIdentifier("financeCalculator.open.\(kind.rawValue)")
                }
            } header: {
                Text("Rechner").foregroundStyle(.secondaryText)
            }

            Section {
                if saved.isEmpty {
                    Text("Noch keine gespeicherten Rechnungen").foregroundStyle(.secondaryText)
                }
                ForEach(saved, id: \.id) { calculation in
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
