import SwiftUI
import TagwerkCore

/// The sheet at the first switching on of the module: three statements about where the data stay, and "Verstanden". Cancelling
/// leaves the module switched off.
struct FinanceIntroSheet: View {
    @Environment(AppEnvironment.self) private var environment
    let onDone: () -> Void
    let onCancel: () -> Void

    var body: some View {
        let lock = environment.financeLock
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Image(systemName: "eurosign.circle.fill").font(.system(size: 44)).foregroundStyle(.tint)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                    point("iphone", "Bleibt auf diesem iPhone", "Die Daten liegen nur in Tagwerk. In der Sicherung stehen sie nur verschlüsselt.")
                    point("eye.slash", "Für die KI unsichtbar", "Assistent, Planung, Suche, Widgets und Siri sehen keine Finanzdaten.")
                    point("faceid", Self.protectionText(lock.biometry), nil)
                    if !lock.canAuthenticate {
                        Text("Richte zuerst einen Code für dein iPhone ein.").font(.footnote).foregroundStyle(.secondaryText)
                    }
                    Button(action: onDone) {
                        Text("Verstanden").fontWeight(.semibold).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier(AccessibilityID.Finance.introDone)
                }
                .padding()
            }
            .navigationTitle("Finanzen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen", action: onCancel) }
            }
        }
        .presentationDetents([.large])
    }

    private func point(_ symbol: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey?) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                if let detail { Text(detail).font(.footnote).foregroundStyle(.secondaryText) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The third statement follows what the device offers first.
    static func protectionText(_ biometry: DeviceBiometry) -> LocalizedStringKey {
        switch biometry {
        case .faceID: "Geschützt mit Face ID oder Gerätecode"
        case .touchID: "Geschützt mit Touch ID oder Gerätecode"
        case .opticID: "Geschützt mit Optic ID oder Gerätecode"
        case .none: "Geschützt mit dem Gerätecode"
        }
    }
}
