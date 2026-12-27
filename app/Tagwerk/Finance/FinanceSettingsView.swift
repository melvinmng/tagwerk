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
    static func lockTitle(_ biometry: DeviceBiometry) -> LocalizedStringResource {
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
                WrappingToggle("Finanzen verwenden", isOn: Binding(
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
                WrappingTextLabel(text: String(localized: "Bei aktiviertem iCloud-Abgleich werden auch Finanzen synchronisiert. Die KI-Funktionen, Widgets und die Suche sehen sie nicht."),
                                  style: .footnote)
            }

            Section {
                WrappingToggle(Self.lockTitle(lock.biometry), isOn: Binding(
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
                WrappingToggle("In die Sicherung aufnehmen", isOn: $settings.financeInBackup)
                    .accessibilityIdentifier(AccessibilityID.Finance.settingsInBackup)
                NavigationLink { BackupEncryptionView() } label: {
                    AdaptiveValueRow {
                        WrappingTextLabel(text: String(localized: "Verschlüsselung der Sicherung"))
                    } value: {
                        WrappingTextLabel(text: Self.summary(enabled: settings.backupEncryptionEnabled),
                                          color: UIColor(Color.secondaryText), compact: true)
                    }
                }
                .accessibilityIdentifier(AccessibilityID.Finance.settingsEncryption)
            } header: {
                Text("Sicherung").foregroundStyle(.secondaryText)
            } footer: {
                if !settings.backupEncryptionEnabled {
                    WrappingTextLabel.footnote("Finanzdaten werden nur in einer verschlüsselten Sicherung gesichert. Solange die Verschlüsselung aus ist, fehlen sie in der Datei.")
                }
            }

            if settings.financeEnabled {
                FinanceForecastSettingsSection()
                FinanceTaxSettingsSection()
            }

            if settings.financeEnabled { FinanceTasksSettingsSection() }

            Section {
                Button(role: .destructive) { asksToDeleteAll = true } label: {
                    FormActionLabel("Alle Finanzdaten löschen", systemImage: "trash", destructive: true)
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

/// The values the forecast starts from. They are amounts, and the page stands outside the lock of the area, so they show only while
/// the area is unlocked; with the lock on, a button asks for the check first. An opaque cover hides them in the app switcher.
struct FinanceForecastSettingsSection: View {
    var title: LocalizedStringKey = "Prognose"

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let lock = environment.financeLock
        Section {
            if lock.isConcealed {
                Button { Task { _ = await lock.unlock() } } label: { Label("Entsperren, um die Werte zu sehen", systemImage: "lock") }
                    .accessibilityIdentifier(AccessibilityID.Finance.settingsUnlockValues)
            } else {
                FinanceForecastFields()
            }
        } header: {
            Text(title).foregroundStyle(.secondaryText)
        } footer: {
            Text("Die Werte sind Schätzungen. Der Mindestpuffer ist das Geld, das du nicht ausgeben willst.")
                .foregroundStyle(.secondaryText)
        }
        .overlay {
            if lock.isActive, scenePhase != .active { LockCoverView() }
        }
    }
}

/// The three fields of the forecast values. Typed text is written back as soon as it is an amount; an empty field means 0.
private struct FinanceForecastFields: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var spending = ""
    @State private var buffer = ""
    @State private var didLoad = false

    var body: some View {
        @Bindable var bindable = environment.settings
        Group {
            MoneyField(title: Text("Variable Ausgaben je Monat"), text: $spending, prompt: "0,00",
                       identifier: AccessibilityID.Finance.settingsVariableSpending)
            ValueStepper("Spanne der Schätzung", value: $bindable.financeVariableMarginPercent, in: 5...50, buttonStep: 5) {
                "\($0) %"
            }
            .accessibilityIdentifier(AccessibilityID.Finance.settingsMargin)
            MoneyField(title: Text("Mindestpuffer"), text: $buffer, prompt: "0,00", identifier: AccessibilityID.Finance.settingsBuffer)
            if let suggestion = environment.finance.variableSpendingSuggestion {
                Text("≈ Aus deinen Ständen: etwa \(FinanceText.forecastAmount(suggestion, estimate: true)) je Monat")
                    .font(.footnote).foregroundStyle(.secondaryText)
                Button("Übernehmen") {
                    environment.finance.adoptVariableSpendingSuggestion()
                    spending = FinanceText.fieldText(bindable.financeVariableSpendingCents)
                }
                .accessibilityIdentifier("financeForecast.adoptSpending")
            }
        }
        .onAppear(perform: load)
        .onChange(of: spending) { _, text in write(text) { bindable.financeVariableSpendingCents = $0 } }
        .onChange(of: buffer) { _, text in write(text) { bindable.financeBufferCents = $0 } }
    }

    private var settings: AppSettings { environment.settings }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        spending = settings.financeVariableSpendingCents == 0 ? "" : FinanceText.fieldText(settings.financeVariableSpendingCents)
        buffer = settings.financeBufferCents == 0 ? "" : FinanceText.fieldText(settings.financeBufferCents)
    }

    /// An empty field is 0; an amount below 0 or unreadable text changes nothing.
    private func write(_ text: String, apply: (Int) -> Void) {
        guard didLoad else { return }
        if text.trimmingCharacters(in: .whitespaces).isEmpty { apply(0); return }
        if let cents = MoneyField.cents(from: text, allowsNegative: false) { apply(cents) }
    }
}
