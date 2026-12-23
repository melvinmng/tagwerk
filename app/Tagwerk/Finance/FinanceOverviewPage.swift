import SwiftUI
import TagwerkCore

/// "Finanzen": the page that the row in "Aufgaben" opens. The head names the net worth with the day of the balances; the section
/// "Konten" lists the accounts. The lock button in the bar closes the area at once.
struct FinanceOverviewPage: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var sheet: Sheet?
    @Environment(\.scenePhase) private var scenePhase

    private var readyBalanceEntry: UUID? {
        guard scenePhase == .active, sheet == nil else { return nil }
        return environment.financeTasks.balanceEntryReady
    }

    private enum Sheet: Identifiable {
        case newAccount, balances
        var id: Self { self }
    }

    var body: some View {
        let model = environment.finance
        let lines = model.accountLines
        let snapshot = model.forecastSnapshot
        List {
            if model.hasStaleBalances {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Die Stände sind über einen Monat alt.", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orangeText)
                            .accessibilityIdentifier(AccessibilityID.Finance.staleHint)
                        if let day = model.balancesDay {
                            Text("Stände vom \(FinanceText.shortDate(day, calendar: model.calendar))")
                                .font(.footnote).foregroundStyle(.secondaryText)
                        }
                        Button { sheet = .balances } label: { Label("Stände eintragen", systemImage: "square.and.pencil") }
                            .buttonStyle(.bordered)
                            .foregroundStyle(.orangeText)
                            .accessibilityIdentifier(AccessibilityID.Finance.staleHintButton)
                    }
                    .padding(.vertical, 4)
                    FinanceBalanceTaskAction()
                }.listRowBackground(Color.orange.opacity(0.12))
            }
            if let snapshot {
                Section { FinanceForecastOverviewHead(model: model, snapshot: snapshot) }
            } else {
                Section {
                    Text("Frei bis Monatsende").font(.subheadline)
                    Text("Erfasse einen Stand für ein liquides Konto, um die Prognose zu sehen.")
                        .font(.footnote).foregroundStyle(.secondaryText)
                }
            }

            if model.hasBalances { head(model) }

            Section {
                if lines.isEmpty {
                    emptyState
                } else {
                    Button { sheet = .balances } label: { Label {
                            WrappingTextLabel(text: String(localized: "Stände eintragen"))
                        } icon: {
                            Image(systemName: "square.and.pencil")
                        } }
                        .accessibilityIdentifier(AccessibilityID.Finance.balances)
                    ForEach(lines) { line in
                        FinanceAccountRow(line: line, calendar: model.calendar) {
                            environment.pluginPath.append(.finance(.account(line.id)))
                        }
                    }
                    Button { sheet = .newAccount } label: { Label("Konto hinzufügen", systemImage: "plus.circle") }
                        .accessibilityIdentifier(AccessibilityID.Finance.addAccount)
                }
            } header: {
                WrappingTextLabel(text: String(localized: "Konten"), style: .headline)
            }

            Section {
                Button {
                    environment.pluginPath.append(.finance(.calculators))
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Rechner")
                            let savedCount = model.store.calculations().count
                            Text(savedCount == 1 ? "5 Rechner · 1 gespeicherte Rechnung" : "5 Rechner · \(savedCount) gespeicherte Rechnungen")
                                .font(.footnote).foregroundStyle(.secondaryText)
                        }
                    } icon: { Image(systemName: "plus.forwardslash.minus") }
                }
                .accessibilityIdentifier("finance.calculators")
            }
            FinanceForecastOverviewLinks(snapshot: snapshot)
        }
        .navigationTitle("Finanzen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AddToolbarButton(title: "Konto hinzufügen", identifier: "financeOverview.addAccount.toolbar") {
                    sheet = .newAccount
                }
            }
        }
        .onChange(of: readyBalanceEntry, initial: true) { _, request in
            guard let request, environment.financeTasks.takeBalanceEntry(request) else { return }
            sheet = .balances
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .newAccount: FinanceAccountSheet(accountID: nil)
            case .balances: FinanceBalancesSheet()
            }
        }
    }

    /// "Vermögen", the amount and the day of the balances; from `staleAfterDays` on a notice with text and symbol.
    private func head(_ model: FinanceModel) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                WrappingTextLabel(text: String(localized: "Vermögen"), style: .subheadline)
                FinanceHeadlineAmount(cents: model.netWorthCents)
                    .accessibilityIdentifier(AccessibilityID.Finance.netWorth)
                if !model.hasStaleBalances, let day = model.balancesDay {
                    WrappingTextLabel(text: String(localized: "Stände vom \(FinanceText.shortDate(day, calendar: model.calendar))"),
                                      style: .footnote)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "banknote").font(.largeTitle).foregroundStyle(.secondaryText).accessibilityHidden(true)
            Text("Noch keine Konten").font(.headline).accessibilityIdentifier(AccessibilityID.Finance.emptyState)
            Text("Trage deine Konten mit ihrem Stand ein, dann zeigt Tagwerk dein Vermögen.")
                .font(.subheadline).foregroundStyle(.secondaryText).multilineTextAlignment(.center)
            Button { sheet = .newAccount } label: { Text("Konto hinzufügen") }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier(AccessibilityID.Finance.emptyAddAccount)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}
