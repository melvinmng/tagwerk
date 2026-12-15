import SwiftUI
import TagwerkCore

/// What stands in place of every finance page while the area is locked: the lock symbol, a sentence and the button that asks the
/// device owner. It holds no figure, title or count.
struct FinanceLockedView: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondaryText)
                    .accessibilityHidden(true)
                Text("Finanzen sind gesperrt").font(.headline).multilineTextAlignment(.center)
                Text(Self.hint(environment.financeLock.biometry))
                    .font(.subheadline).foregroundStyle(.secondaryText).multilineTextAlignment(.center)
                Button { Task { _ = await environment.financeLock.unlock() } } label: {
                    Text("Entsperren").fontWeight(.semibold).frame(minWidth: 200, minHeight: 28)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier(AccessibilityID.Finance.unlock)
                Text("Bleibt offen, bis du Tagwerk verlässt.")
                    .font(.footnote).foregroundStyle(.secondaryText).multilineTextAlignment(.center)
            }
            .padding()
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemBackground))
        .navigationTitle("Finanzen")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The wording follows what the device offers first.
    static func hint(_ biometry: DeviceBiometry) -> LocalizedStringKey {
        switch biometry {
        case .faceID: "Entsperre mit Face ID oder dem Gerätecode."
        case .touchID: "Entsperre mit Touch ID oder dem Gerätecode."
        case .opticID: "Entsperre mit Optic ID oder dem Gerätecode."
        case .none: "Entsperre mit dem Gerätecode."
        }
    }
}
