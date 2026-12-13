import SwiftUI
import TagwerkCore

/// "Finanzen": the page that the row in "Aufgaben" opens. The lock button in the bar closes the area at once.
struct FinanceOverviewPage: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let lock = environment.financeLock
        List {
            Section {
                EmptyView()
            } header: {
                Text("Konten").foregroundStyle(.secondaryText)
            }
        }
        .navigationTitle("Finanzen")
        .toolbar {
            if lock.isActive {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { lock.lockNow() } label: { Label("Jetzt sperren", systemImage: "lock.fill") }
                        .accessibilityIdentifier(AccessibilityID.Finance.lockButton)
                }
            }
        }
    }
}
