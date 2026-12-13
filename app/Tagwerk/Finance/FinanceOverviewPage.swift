import SwiftUI
import TagwerkCore

/// "Finanzen": the page that the row in "Aufgaben" opens. The head names the net worth with the day of the balances; the section
/// "Konten" lists the accounts. The lock button in the bar closes the area at once.
struct FinanceOverviewPage: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsAccountSheet = false

    var body: some View {
        let model = environment.finance
        let lock = environment.financeLock
        let lines = model.accountLines
        List {
            if model.hasBalances { head(model) }

            Section {
                if lines.isEmpty {
                    emptyState
                } else {
                    ForEach(lines) { line in
                        FinanceAccountRow(line: line, calendar: model.calendar)
                    }
                    Button { showsAccountSheet = true } label: { Label("Konto hinzufügen", systemImage: "plus.circle") }
                        .accessibilityIdentifier(AccessibilityID.Finance.addAccount)
                }
            } header: {
                Text("Konten").foregroundStyle(.secondaryText)
            }
        }
        .navigationTitle("Finanzen")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsAccountSheet) { FinanceAccountSheet(accountID: nil) }
        .toolbar {
            if lock.isActive {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { lock.lockNow() } label: { Label("Jetzt sperren", systemImage: "lock.fill") }
                        .accessibilityIdentifier(AccessibilityID.Finance.lockButton)
                }
            }
        }
    }

    /// "Vermögen", the amount and the day of the balances; from `staleAfterDays` on a notice with text and symbol.
    private func head(_ model: FinanceModel) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("Vermögen").font(.subheadline).foregroundStyle(.secondaryText)
                Text(FinanceText.amount(model.netWorthCents))
                    .font(.largeTitle.bold().monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(FinanceText.spokenAmount(model.netWorthCents))
                    .accessibilityIdentifier(AccessibilityID.Finance.netWorth)
                if let day = model.balancesDay {
                    Text("Stände vom \(FinanceText.shortDate(day, calendar: model.calendar))")
                        .font(.footnote).foregroundStyle(.secondaryText)
                }
                if model.hasStaleBalances {
                    Label("Die Stände sind über einen Monat alt.", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orangeText)
                        .accessibilityIdentifier(AccessibilityID.Finance.staleHint)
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
            Button { showsAccountSheet = true } label: { Text("Konto hinzufügen") }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier(AccessibilityID.Finance.emptyAddAccount)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}
