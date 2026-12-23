import RemindersKit
import SwiftUI
import UIKit

/// First-launch setup (mockup 4): one step at a time, each can be skipped.
struct SetupView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var badgeDiameter: CGFloat = 26
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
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
                if let step = model.current {
                    let steps = SetupStep.allCases
                    let number = (steps.firstIndex(of: step) ?? 0) + 1
                    Section {
                        VStack(alignment: .leading, spacing: 12) {
                            ProgressView(value: Double(number), total: Double(steps.count)) {
                                Text("Schritt \(number) von \(steps.count)")
                                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondaryText)
                            }
                            Text(step.title)
                                .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("setup.title.\(number)")
                            Text(step.explanation).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, 8)
                        .listRowSeparator(.hidden, edges: .bottom)
                        if step == .github {
                            GitHubLoginView(model: loginModel) { model.markSignedIn() }
                        } else if step == .chatGPT {
                            // Mockup T1: the privacy notice sits above the button, where the decision is made.
                            Text(AIStatusMessage.privacyNotice)
                            if let message = chatGPTSignIn.message { AIStatusRow(message: message) }
                            if chatGPTSignIn.isSigningIn {
                                HStack(spacing: 8) {
                                    ProgressView()
                                    Text("Anmeldung läuft …").foregroundStyle(.secondaryText)
                                }
                            } else {
                                Button("Mit ChatGPT anmelden") {
                                    Task { if await chatGPTSignIn.signIn() { model.markSignedIn() } }
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        } else if step == .planCalendar {
                            planCalendarActions
                        } else {
                            Button("Erlauben") { Task { await model.grant() } }
                                .buttonStyle(.borderedProminent)
                        }
                        Button("Überspringen") {
                            if step == .github { loginModel.cancel() }
                            model.skip()
                        }
                    } footer: {
                        Text("Du kannst das später in den Einstellungen ändern.")
                    }
                    .disabled(model.busy)
                    Section {
                        DisclosureGroup("Alle Schritte") {
                            ForEach(Array(steps.enumerated()), id: \.element) { index, item in
                                stepRow(item, number: index + 1)
                            }
                        }
                    }
                }
            }
            .onChange(of: phase) { _, value in
                if value == .active { model.refreshCalendarAccess() }
            }
            .navigationTitle("Willkommen")
        }
        .interactiveDismissDisabled()
        .task {
            // The keychain is read after the setup appeared; an existing sign-in marks step 5 as done.
            if await chatGPTSignIn.isSignedIn() { model.noteChatGPTSignedIn() }
        }
        .onChange(of: model.isFinished) { _, finished in
            if finished { Task { await onFinish() } }
        }
    }

    @ViewBuilder private var planCalendarActions: some View {
        if model.calendarFailed {
            Label("Kalender konnte nicht eingerichtet werden. Bitte erneut versuchen.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orangeText)
        }
        if model.access == .fullAccess {
            Button("Kalender „Tagwerk“ anlegen") { Task { await model.grant() } }
                .buttonStyle(.borderedProminent)
        } else {
            Text("Für Zeitblöcke braucht Tagwerk vollen Kalenderzugriff.")
            if model.access == .restricted {
                Text("Kalenderzugriff ist auf diesem Gerät eingeschränkt.")
            } else if model.access == .notDetermined {
                Button("Kalenderzugriff erlauben") { Task { await model.grant() } }
            } else {
                Button("Einstellungen öffnen") {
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
