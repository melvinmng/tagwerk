import RemindersKit
import SwiftUI
import UIKit

/// First-launch setup (mockup 4): one step at a time, each can be skipped.
struct SetupView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var badgeDiameter: CGFloat = 26
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @Environment(AppEnvironment.self) private var environment
    @State private var model: SetupModel
    @State private var loginModel: GitHubLoginModel
    @State private var chatGPTSignIn: ChatGPTSignInModel
    let onFinish: () async -> Void

    init(model: SetupModel, loginModel: GitHubLoginModel, chatGPTSignIn: ChatGPTSignInModel,
         onFinish: @escaping () async -> Void) {
        _model = State(initialValue: model)
        _loginModel = State(initialValue: loginModel)
        _chatGPTSignIn = State(initialValue: chatGPTSignIn)
        self.onFinish = onFinish
    }

    var body: some View {
        NavigationStack {
            List {
                if model.phase == .modules {
                    moduleSelectionContent
                } else if let step = model.current {
                    let steps = model.visibleSteps
                    let number = (steps.firstIndex(of: step) ?? 0) + 1
                    Section {
                        stepHeader(step, number: number, total: steps.count)
                            .listRowSeparator(.hidden, edges: .bottom)
                        if step == .github {
                            GitHubLoginView(model: loginModel) { model.markSignedIn() }
                                .disabled(environment.jira.working || !environment.jira.sites.isEmpty)
                            if environment.jira.provider == nil {
                                JiraLoginContent()
                                    .disabled(!canStartJira)
                                    .onDisappear { environment.jira.cancelChoice() }
                                if let message = environment.jira.error {
                                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orangeText)
                                }
                            } else {
                                Button("Mit Jira fortfahren") { model.markSignedIn() }
                            }
                        } else if step == .chatGPT {
                            // Mockup T1: the privacy notice sits above the button, where the decision is made.
                            WrappingTextLabel(text: AIStatusMessage.privacyNotice, style: .subheadline)
                                .listRowSeparator(.hidden, edges: .bottom)
                            ChatGPTPlanNotice()
                            if let message = chatGPTSignIn.message { AIStatusRow(message: message) }
                            if chatGPTSignIn.isSigningIn {
                                HStack(spacing: 8) {
                                    ProgressView()
                                    Text("Anmeldung läuft …").foregroundStyle(.secondaryText)
                                }
                            } else {
                                primaryAction("Mit ChatGPT anmelden") {
                                    Task { if await chatGPTSignIn.signIn() { model.markSignedIn() } }
                                }
                            }
                        } else if step == .planCalendar {
                            planCalendarActions
                        } else if step == .calendar || step == .reminders {
                            deviceAccessActions(model.results[step] ?? .notDetermined)
                        } else {
                            primaryAction("Erlauben") { Task { await model.grant() } }
                        }
                        Button {
                            if step == .github {
                                loginModel.cancel()
                                environment.jira.cancelChoice()
                            }
                            model.skip()
                        } label: {
                            let granted = (step == .calendar || step == .reminders) && isDone(step)
                            (granted ? Text("Weiter") : Text("Überspringen")).frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderless)
                        .disabled(step == .github && environment.jira.working)
                        .listRowSeparator(.hidden, edges: .top)
                    } footer: {
                        WrappingTextLabel.footnote("Du kannst das später in den Einstellungen ändern.")
                    }
                    .disabled(model.busy)
                    if step == .reminders, let cloud = environment.cloud { CloudSection(cloud: cloud) }
                    Section {
                        DisclosureGroup("Alle Schritte") {
                            ForEach(Array(steps.enumerated()), id: \.element) { index, item in
                                stepRow(item, number: index + 1)
                            }
                        }
                    }
                    if step == .reminders {
                        Section {
                            NavigationLink {
                                TelemetrySettingsView()
                            } label: {
                                WrappingTextLabel(text: String(localized: "Tagwerk verbessern (freiwillig)"))
                            }
                            .accessibilityLabel(Text("Tagwerk verbessern (freiwillig)"))
                        }
                    }
                }
            }
            .onChange(of: phase, initial: true) { _, value in
                if value == .active { model.refreshDeviceAccess() }
            }
            .onChange(of: environment.deviceSources) { _, _ in model.refreshDeviceAccess() }
            .navigationTitle("Willkommen")
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
        }
        .interactiveDismissDisabled()
        .task {
            // The keychain is read after the setup appeared; an existing sign-in marks step 5 as done.
            if await chatGPTSignIn.isSignedIn() { model.noteChatGPTSignedIn() }
        }
        .onChange(of: environment.jira.provider != nil) { _, connected in
            if connected, model.current == .github { model.markSignedIn() }
        }
        .onChange(of: model.isFinished) { _, finished in
            if finished {
                AppTelemetry.client.record(.setupFinish)
                Task { await onFinish() }
            }
        }
    }

    @ViewBuilder
    private var moduleSelectionContent: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                WrappingTextLabel(text: String(localized: "Welche Bereiche möchtest du nutzen?"), style: .title2,
                                  identifier: "setup.modules", bold: true)
                    .accessibilityAddTraits(.isHeader)
                WrappingTextLabel(text: String(localized: "Planen, Aufgaben und deine Tagesroutinen sind bereits dabei. Weitere Bereiche kannst du jederzeit in den Einstellungen aktivieren."))
            }
            .padding(.vertical, 6)
        }

        ForEach(AppModule.Group.allCases) { group in
            Section {
                ForEach(AppModule.modules(in: group)) { module in
                    ModuleSelectionRow(module: module, isSelected: model.draftModules.contains(module)) {
                        model.toggleModule(module)
                    }
                }
            } header: {
                Text(group.title)
                    .foregroundStyle(.secondaryText)
            }
        }

        Section {
            primaryAction(model.draftModules.isEmpty ? "Mit den Grundlagen starten" : "Mit Auswahl fortfahren") {
                model.confirmModules()
            }
            .accessibilityIdentifier("setup.modules.continue")
        }

        if let cloud = environment.cloud {
            CloudSection(cloud: cloud)
        }

        Section {
            NavigationLink {
                TelemetrySettingsView()
            } label: {
                WrappingTextLabel(text: String(localized: "Tagwerk verbessern (freiwillig)"))
            }
            .accessibilityLabel(Text("Tagwerk verbessern (freiwillig)"))
        }
    }

    private var canStartJira: Bool {
        switch loginModel.phase {
        case .idle, .failed: true
        default: false
        }
    }

    private func stepHeader(_ step: SetupStep, number: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: step.symbol)
                    .font(.title2.weight(.medium))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(step == .chatGPT ? Color.assistantAccent : Color.accentColor)
                    .frame(width: 48, height: 48)
                    .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 7) {
                    Text("Schritt \(number) von \(total)")
                        .font(.subheadline.weight(.medium)).foregroundStyle(.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    ProgressView(value: Double(number), total: Double(total))
                        .accessibilityHidden(true)
                }
            }
            WrappingTextLabel(text: step.title, style: .title2, identifier: "setup.title.\(number)", bold: true)
                .accessibilityAddTraits(.isHeader)
            WrappingTextLabel(text: step.explanation)
        }
        .padding(.vertical, 8)
    }

    private func primaryAction(_ title: LocalizedStringKey, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title).fontWeight(.semibold)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .primaryFormAction()
    }

    @ViewBuilder private func deviceAccessActions(_ state: AccessState) -> some View {
        switch state {
        case .fullAccess:
            Text("Erlaubt").foregroundStyle(.secondaryText)
        case .notDetermined:
            primaryAction("Erlauben") { Task { await model.grant() } }
        case .restricted:
            Text("Eingeschränkt")
        case .denied, .writeOnly:
            primaryAction("Einstellungen öffnen") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        }
    }

    @ViewBuilder private var planCalendarActions: some View {
        if model.calendarFailed {
            Label("Kalender konnte nicht eingerichtet werden. Bitte erneut versuchen.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orangeText)
        }
        if model.access == .fullAccess {
            primaryAction("Kalender „Tagwerk“ anlegen") { Task { await model.grant() } }
        } else {
            Text("Für Zeitblöcke braucht Tagwerk vollen Kalenderzugriff.")
            if model.access == .restricted {
                Text("Kalenderzugriff ist auf diesem Gerät eingeschränkt.")
            } else if model.access == .notDetermined {
                primaryAction("Kalenderzugriff erlauben") { Task { await model.grant() } }
            } else {
                primaryAction("Einstellungen öffnen") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
        }
    }

    private func stepRow(_ step: SetupStep, number: Int) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(isDone(step) ? Color.green : Color.secondary.opacity(0.2))
                if isDone(step) {
                    Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.black)
                } else if model.skipped.contains(step) {
                    Image(systemName: "arrow.turn.up.right")
                } else {
                    Text("\(number)").font(.caption)
                }
            }
            .frame(width: badgeDiameter, height: badgeDiameter)
            let stacked = typeSize >= .xxLarge
            let layout = stacked
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Text(step.title).frame(maxWidth: .infinity, alignment: .leading)
                stepState(step)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("setup.overview.\(number)")
    }

    private func stepState(_ step: SetupStep) -> some View {
        Group {
            if step == model.current { Text("Aktuell").bold() }
            else if model.skipped.contains(step) { Text("Übersprungen") }
            else if isDone(step) { Text("Erledigt") }
            else if model.results[step] != nil { Text(step.notDoneLabel) }
            else { Text("Offen") }
        }
        .font(.caption)
        .foregroundStyle(.secondaryText)
    }

    private func isDone(_ step: SetupStep) -> Bool {
        model.results[step] == .fullAccess
    }
}
