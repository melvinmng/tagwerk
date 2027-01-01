import SwiftUI
import TagwerkCore

/// "Finanzen": the page that the row in "Aufgaben" opens. The head names the net worth with the day of the balances; the section
/// "Konten" lists the accounts. The lock button in the bar closes the area at once.
struct FinanceOverviewPage: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var sheet: Sheet?
    @State private var showsArchivedAccounts = false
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
        let archivedLines = model.archivedAccountLines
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
            Section {
                if let snapshot {
                    FinanceForecastOverviewHead(model: model, snapshot: snapshot)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Frei bis Monatsende").font(.subheadline)
                        Text("Erfasse einen Stand für ein liquides Konto, um die Prognose zu sehen.")
                            .font(.footnote).foregroundStyle(.secondaryText)
                    }
                }
                if model.hasBalances { netWorth(model) }
            }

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
                    ForEach(lines) { accountRow($0).groupedListRow() }
                    Button { sheet = .newAccount } label: { Label("Konto hinzufügen", systemImage: "plus.circle") }
                        .accessibilityIdentifier(AccessibilityID.Finance.addAccount)
                }
            } header: {
                WrappingTextLabel(text: String(localized: "Konten"), style: .headline)
            }

            if !archivedLines.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showsArchivedAccounts) {
                        ForEach(archivedLines) { accountRow($0).groupedListRow() }
                    } label: {
                        Text("Archivierte Konten (\(archivedLines.count))")
                            .accessibilityIdentifier(AccessibilityID.Finance.archivedSection)
                    }
                }
            }

            Section {
                Button {
                    environment.pluginPath.append(.finance(.calculators))
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Rechner")
                            let savedCount = model.store.calculationCount
                            Text(savedCount == 1 ? "5 Rechner · 1 gespeicherte Rechnung" : "5 Rechner · \(savedCount) gespeicherte Rechnungen")
                                .font(.footnote).foregroundStyle(.secondaryText)
                        }
                    } icon: { Image(systemName: "plus.forwardslash.minus") }
                }
                .accessibilityIdentifier("finance.calculators")
            }
            FinanceForecastOverviewLinks(snapshot: snapshot)
        }
        .contentMargins(.top, 8, for: .scrollContent)
        .listSectionSpacing(.compact)
        .navigationTitle("Finanzen")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AddToolbarButton(title: "Konto hinzufügen", identifier: "financeOverview.addAccount.toolbar") {
                    sheet = .newAccount
                }
            }
        }
        .onChange(of: archivedLines.isEmpty) { _, isEmpty in
            if isEmpty { showsArchivedAccounts = false }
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

    private func accountRow(_ line: FinanceModel.AccountLine) -> some View {
        FinanceAccountRow(line: line, calendar: environment.finance.calendar) {
            environment.pluginPath.append(.finance(.account(line.id)))
        }
    }

    /// Keep the total and its date together without giving it the weight of the spendable amount.
    private func netWorth(_ model: FinanceModel) -> some View {
        AdaptiveValueRow {
            VStack(alignment: .leading, spacing: 3) {
                WrappingTextLabel(text: String(localized: "Vermögen"), style: .subheadline, bold: true)
                if !model.hasStaleBalances, let day = model.balancesDay {
                    WrappingTextLabel(text: String(localized: "Stände vom \(FinanceText.shortDate(day, calendar: model.calendar))"),
                                      style: .footnote, color: UIColor(Color.secondaryText))
                }
            }
        } value: {
            FinanceHeadlineAmount(cents: model.netWorthCents, identifier: AccessibilityID.Finance.netWorth, prominent: false)
        }
        .padding(.vertical, 4)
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
