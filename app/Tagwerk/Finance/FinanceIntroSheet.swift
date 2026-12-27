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
                    DisclosurePoint("iphone", title: "Auf dem Gerät und optional in iCloud", detail: "Der iCloud-Abgleich umfasst auch deine Finanzen. Sicherungsdateien enthalten sie nur verschlüsselt.")
                    DisclosurePoint("eye.slash", title: "Für die KI unsichtbar", detail: "Assistent, Planung, Suche, Widgets und Siri sehen keine Finanzdaten.")
                    DisclosurePoint(lock.biometry.protectionSymbol, title: Self.protectionText(lock.biometry))
                    if !lock.canAuthenticate {
                        Label("Richte zuerst einen Code für dein iPhone ein.", systemImage: "exclamationmark.triangle")
                            .font(.footnote.weight(.medium)).foregroundStyle(.orangeText)
                    }
                    Button(action: onDone) {
                        Text("Verstanden").fontWeight(.semibold).frame(maxWidth: .infinity)
                    }
                    .primaryFormAction()
                    .controlSize(.large)
                    .accessibilityIdentifier(AccessibilityID.Finance.introDone)
                }
                .frame(maxWidth: 620, alignment: .leading)
                .padding()
            }
            .navigationTitle("Finanzen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel, action: onCancel) }
            }
        }
        .presentationDetents([.large])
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
