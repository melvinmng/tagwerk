import SwiftUI

/// Settings → Routinen und Module → Module verwalten.
struct ModulesSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var alarmBlockedAlert = false
    @State private var dataKeptNotice: AppModule?
    @State private var showFinanceIntro = false

    private var modules: ModuleController { environment.modules }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if let noticeModule = modules.disabledRouteNotice {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(String(localized: noticeModule.title)) ist deaktiviert.")
                                .font(.headline)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Du kannst den Bereich hier wieder aktivieren.")
                                .font(.subheadline)
                                .foregroundStyle(.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 2)
                    }
                }

                Section {
                    Text("Planen, Aufgaben, Tagesroutinen, Fokus und Gewohnheiten sind immer aktiv. Alle weiteren Bereiche kannst du jederzeit ein- oder ausblenden. Beim Ausschalten bleiben deine gespeicherten Daten erhalten.")
                        .font(.subheadline)
                        .foregroundStyle(.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ForEach(AppModule.Group.allCases) { group in
                    Section {
                        ForEach(AppModule.modules(in: group)) { module in
                            moduleRow(module)
                                .id(module)
                        }
                    } header: {
                        Text(group.title)
                            .foregroundStyle(.secondaryText)
                    }
                }
            }
            .opaqueNavigationBar()
            .navigationTitle("Module verwalten")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if let target = modules.focusedModule {
                    withAnimation { proxy.scrollTo(target, anchor: .center) }
                    modules.focusedModule = nil
                }
            }
            .onChange(of: modules.focusedModule) { _, target in
                guard let target else { return }
                withAnimation { proxy.scrollTo(target, anchor: .center) }
                modules.focusedModule = nil
            }
            .alert("Aktive Wecker vorhanden", isPresented: $alarmBlockedAlert) {
                Button("Wecker verwalten") {
                    environment.requestedTab = 4
                    environment.pluginPath = []
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Mindestens ein Wecker ist noch aktiv. Schalte aktive Wecker zuerst im Wecker-Bereich aus, bevor du das Modul ausblendest.")
            }
            .alert("Daten bleiben erhalten", isPresented: Binding(
                get: { dataKeptNotice != nil },
                set: { if !$0 { dataKeptNotice = nil } }
            )) {
                Button("OK", role: .cancel) { dataKeptNotice = nil }
            } message: {
                if let module = dataKeptNotice {
                    Text("„\(String(localized: module.title))“ wird ausgeblendet. Deine gespeicherten Einträge bleiben erhalten und stehen beim erneuten Aktivieren wieder bereit.")
                }
            }
            .sheet(isPresented: $showFinanceIntro) {
                NavigationStack {
                    List {
                        Section {
                            Text("Finanzen bleiben lokal auf deinem Gerät (und optional verschlüsselt in Sicherungen sowie in deiner privaten iCloud). Inhalte werden nie an ChatGPT oder die globale Suche übergeben.")
                                .font(.body)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Section {
                            Button("Finanzen aktivieren") {
                                _ = modules.setEnabled(true, for: .finance, allowFinanceBypass: true)
                                environment.settings.financeIntroShown = true
                                showFinanceIntro = false
                            }
                            .primaryFormAction()
                        }
                    }
                    .navigationTitle("Finanzen")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Abbrechen") { showFinanceIntro = false }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func moduleRow(_ module: AppModule) -> some View {
        let isOn = modules.isEnabled(module)
        let hasData = modules.hasData(for: module)
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(
                get: { modules.isEnabled(module) },
                set: { next in handleToggle(next, for: module, hadData: hasData) }
            )) {
                ModuleRowLabel(module: module, showDataBadge: hasData && !isOn)
            }
            .accessibilityIdentifier("settings.module.\(module.rawValue)")

            if let destination = module.settingsDestination, (isOn || module == .finance) {
                NavigationLink(value: destination) {
                    Text("Einstellungen für \(String(localized: module.title))")
                        .font(.footnote)
                        .foregroundStyle(.secondaryText)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func handleToggle(_ next: Bool, for module: AppModule, hadData: Bool) {
        let outcome = modules.setEnabled(next, for: module)
        switch outcome {
        case .applied:
            if !next && hadData {
                dataKeptNotice = module
            }
        case .blockedByActiveAlarm:
            alarmBlockedAlert = true
        case .requiresFinanceIntro:
            showFinanceIntro = true
        }
    }
}

/// Shared accessible label for a module row in both Onboarding and Settings.
struct ModuleRowLabel: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let module: AppModule
    var showDataBadge = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: module.symbol)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 32, height: 32)
                    .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(module.title)
                    .font(.body.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                Text(module.subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if showDataBadge {
                    Text("Daten vorhanden")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondaryText)
                }
            }
        }
    }
}

/// Selectable row used during onboarding module selection.
struct ModuleSelectionRow: View {
    let module: AppModule
    let isSelected: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(alignment: .center, spacing: 12) {
                ModuleRowLabel(module: module)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondaryText)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(module.title))
        .accessibilityHint(Text(module.subtitle))
        .accessibilityValue(isSelected ? Text("Ausgewählt") : Text("Nicht ausgewählt"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
        .accessibilityIdentifier("setup.module.\(module.rawValue)")
    }
}
