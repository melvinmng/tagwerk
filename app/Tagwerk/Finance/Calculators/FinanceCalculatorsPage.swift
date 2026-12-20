import SwiftUI
import TagwerkFinance

struct FinanceCalculatorsPage: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let store = environment.financeStore
        let saved = store.calculations()

        List {
            Section("Rechner") {
                ForEach(FinanceCalculationKind.allCases, id: \.self) { kind in
                    Button { open(kind) } label: {
                        Label { Text(verbatim: kind.title) } icon: { Image(systemName: kind.symbol) }
                    }
                    .accessibilityIdentifier("financeCalculator.open.\(kind.rawValue)")
                }
            }

            Section("Gespeichert") {
                if saved.isEmpty {
                    Text("Noch keine gespeicherten Rechnungen").foregroundStyle(.secondaryText)
                }
                ForEach(saved, id: \.id) { calculation in
                    Button { open(calculation.kind, saved: calculation.id) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: calculation.title)
                            HStack {
                                Text(verbatim: calculation.kind.title)
                                Text(calculation.createdAt, format: .dateTime.day().month().year())
                            }
                            .font(.footnote).foregroundStyle(.secondaryText)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) { store.deleteCalculation(calculation.id) } label: {
                            Label("Löschen", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .navigationTitle("Rechner")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func open(_ kind: FinanceCalculationKind, saved: UUID? = nil) {
        environment.pluginPath.append(.finance(.calculator(kind, saved: saved)))
    }
}
