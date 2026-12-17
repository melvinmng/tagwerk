import SwiftUI
import TagwerkCore
import TagwerkFinance

/// The pages of the finance area. All of them hang on the one case `TasksDestination.finance`, so one shell (`FinancePageView`)
/// decides about the lock for every page.
enum FinancePage: Hashable {
    /// Net worth and accounts.
    case overview
    /// The history of one account.
    case account(UUID)
    case calculators
    case calculator(FinanceCalculationKind, saved: UUID?)
    case loanSchedule([LoanRow])
    case recurring
    case forecast
    case goals
}

/// The shell around every page of the area: the page itself while the area is open, the lock screen while it is locked, a notice
/// while the module is off (an old path in the stack), and an opaque cover while the app is not active, so the app switcher
/// shows no amount. Sheets of the pages are attached inside the page, so locking closes them with it.
struct FinancePageView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @State private var checkedOnEntry = false
    let page: FinancePage

    private var balanceRequest: UUID? {
        page == .overview ? environment.financeTasks.balanceEntryAwaitingAuthorization : nil
    }

    var body: some View {
        let isOn = environment.settings.financeEnabled
        let lock = environment.financeLock
        ZStack {
            if !isOn {
                FinanceSwitchedOffView()
            } else if lock.isConcealed {
                FinanceLockedView()
            } else {
                content.toolbar {
                    // The lock button is on every page, so a deep page closes the area as well.
                    if lock.isActive {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { lock.lockNow() } label: { Label("Jetzt sperren", systemImage: "lock.fill") }
                                .accessibilityIdentifier(AccessibilityID.Finance.lockButton)
                        }
                    }
                }
            }
        }
        .overlay { if isOn, lock.isActive, scenePhase != .active { LockCoverView() } }
        // A locked area asks once when it appears; a failed or cancelled check leaves the lock screen standing. Locking by hand or
        // returning from the background does not ask again: the button "Entsperren" does.
        .task(id: balanceRequest) {
            if let balanceRequest {
                checkedOnEntry = true
                await environment.financeTasks.authorizeBalanceEntry(balanceRequest)
                return
            }
            guard !checkedOnEntry, scenePhase == .active else { return }
            checkedOnEntry = true
            guard isOn, lock.isConcealed else { return }
            _ = await lock.unlock()
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .overview: FinanceOverviewPage()
        case .account(let id): FinanceAccountPage(accountID: id)
        case .calculators: FinanceCalculatorsPage()
        case .calculator(let kind, let saved): FinanceCalculatorPage(kind: kind, saved: saved)
        case .loanSchedule(let rows): LoanScheduleView(rows: rows)
        case .recurring: FinanceRecurringPage()
        case .forecast: FinanceForecastPage()
        case .goals: FinanceGoalsPage()
        }
    }
}

/// What an old path in the stack shows after the module was switched off.
struct FinanceSwitchedOffView: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "eurosign.circle")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondaryText)
                    .accessibilityHidden(true)
                Text("Finanzen sind ausgeschaltet").font(.headline).multilineTextAlignment(.center)
                Text("Du kannst sie in den Einstellungen einschalten.")
                    .font(.subheadline).foregroundStyle(.secondaryText).multilineTextAlignment(.center)
                Button("Einstellungen öffnen") {
                    environment.openSettings(SettingsTarget(path: SettingsDestination.finance.path, anchor: nil))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding()
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemBackground))
        .navigationTitle("Finanzen")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier(AccessibilityID.Finance.switchedOff)
    }
}
