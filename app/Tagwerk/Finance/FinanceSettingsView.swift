import SwiftUI
import TagwerkCore

/// Einstellungen › Finanzen: the switch of the module, the lock, the backup and the way to delete everything. The page stands in
/// the settings, outside the lock of the area, so it shows no amount.
struct FinanceSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showsIntro = false
    @State private var showsEncryptionPrompt = false
    /// The sheet was confirmed and the question about the encryption follows as soon as it is gone.
    @State private var asksAfterIntro = false
    @State private var showsEncryptionPage = false
    @State private var asksToDeleteAll = false

    /// Right side of the row in the settings list: "Ein" or "Aus".
    static func summary(enabled: Bool) -> String {
        enabled ? String(localized: "Ein") : String(localized: "Aus")
    }

    /// The wording of the lock switch follows what the device offers first.
    static func lockTitle(_ biometry: DeviceBiometry) -> LocalizedStringKey {
        switch biometry {
        case .faceID: "Finanzen mit Face ID schützen"
        case .touchID: "Finanzen mit Touch ID schützen"
        case .opticID: "Finanzen mit Optic ID schützen"
        case .none: "Finanzen mit Gerätecode schützen"
        }
    }

    var body: some View {
        @Bindable var settings = environment.settings
        let model = environment.finance
        let lock = environment.financeLock
        Form {
            Section {
                Toggle("Finanzen verwenden", isOn: Binding(
                    get: { settings.financeEnabled },
                    set: { wantsOn in
                        if !wantsOn {
                            model.disable()
                        } else if model.requestEnable() == .needsIntro {
                            showsIntro = true
                        }
                    }))
                    .accessibilityIdentifier(AccessibilityID.Finance.settingsEnabled)
            } footer: {
                Text("Finanzen bleiben auf diesem iPhone. Die KI-Funktionen, Widgets und die Suche sehen sie nicht.")
                    .foregroundStyle(.secondaryText)
            }

            Section {
                Toggle(Self.lockTitle(lock.biometry), isOn: Binding(
                    get: { settings.financeLockEnabled && lock.canAuthenticate },
                    set: { wantsOn in Task { _ = await lock.setEnabled(wantsOn) } }))
                    .disabled(!lock.canAuthenticate)
                    .accessibilityIdentifier(AccessibilityID.Finance.settingsLock)
            } header: {
                Text("Schutz").foregroundStyle(.secondaryText)
            } footer: {
                if !lock.canAuthenticate {
                    Text("Ohne Gerätecode lässt sich nichts sperren.").foregroundStyle(.secondaryText)
                }
            }

            Section {
                Toggle("In die Sicherung aufnehmen", isOn: $settings.financeInBackup)
                    .accessibilityIdentifier(AccessibilityID.Finance.settingsInBackup)
                NavigationLink { BackupEncryptionView() } label: {
                    LabeledContent("Verschlüsselung der Sicherung",
                                   value: Self.summary(enabled: settings.backupEncryptionEnabled))
                }
                .accessibilityIdentifier(AccessibilityID.Finance.settingsEncryption)
            } header: {
                Text("Sicherung").foregroundStyle(.secondaryText)
            } footer: {
                if !settings.backupEncryptionEnabled {
                    Text("Finanzdaten werden nur in einer verschlüsselten Sicherung gesichert. Solange die Verschlüsselung aus ist, fehlen sie in der Datei.")
                        .foregroundStyle(.secondaryText)
                }
            }

            Section {
                Button(role: .destructive) { asksToDeleteAll = true } label: {
                    Label("Alle Finanzdaten löschen", systemImage: "trash").foregroundStyle(.redText)
                }
                .accessibilityIdentifier(AccessibilityID.Finance.settingsDeleteAll)
            }
        }
        .navigationTitle("Finanzen")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showsEncryptionPage) { BackupEncryptionView() }
        .sheet(isPresented: $showsIntro, onDismiss: {
            // The question comes only after the sheet is gone: two presentations at once would drop one of them.
            if asksAfterIntro {
                asksAfterIntro = false
                showsEncryptionPrompt = true
            }
        }, content: {
            FinanceIntroSheet(onDone: {
                model.completeIntro()
                asksAfterIntro = model.needsEncryptionPrompt
                showsIntro = false
            }, onCancel: { showsIntro = false })
        })
        .alert("Sicherung verschlüsseln?", isPresented: $showsEncryptionPrompt) {
            Button("Verschlüsselung einrichten") {
                model.markEncryptionPromptShown()
                showsEncryptionPage = true
            }
            .accessibilityIdentifier(AccessibilityID.Finance.encryptionSetUp)
            Button("Nicht jetzt", role: .cancel) { model.markEncryptionPromptShown() }
                .accessibilityIdentifier(AccessibilityID.Finance.encryptionNotNow)
        } message: {
            Text("Finanzdaten werden nur in einer verschlüsselten Sicherung gesichert. Die Verschlüsselung ist gerade aus.")
        }
        .confirmationDialog("Alle Finanzdaten löschen?", isPresented: $asksToDeleteAll, titleVisibility: .visible) {
            Button("Alle löschen", role: .destructive) { Task { _ = await model.deleteAll() } }
                .accessibilityIdentifier(AccessibilityID.Finance.settingsDeleteAllConfirm)
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Konten, Stände, Posten, Sparziele und Rechnungen werden gelöscht. Die Schalter bleiben, wie sie sind.")
        }
    }
}
