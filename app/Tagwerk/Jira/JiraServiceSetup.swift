import SwiftUI

/// The template contains deployment files only. It never includes a device address, login or credential.
struct JiraServiceSetup: View {
    let connection: JiraConnection
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var checking = false
    @State private var checked: JiraServiceCheck?
    @State private var failed = false
    @State private var confirmsTrust = false
    @State private var checkTask: Task<Void, Never>?

    static var template: URL? { Bundle.main.url(forResource: "Tagwerk-Jira", withExtension: "zip") }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(
                        "HTTPS-Adresse", text: $address,
                        prompt: Text(verbatim: "https://login.example.org").foregroundStyle(.secondaryText)
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .accessibilityLabel("HTTPS-Adresse")
                    .accessibilityIdentifier("jira.service.address")
                    .onChange(of: address) {
                        checkTask?.cancel()
                        checked = nil
                        checking = false
                        failed = false
                    }
                    if checking {
                        ProgressView("Dienst wird geprüft …")
                    } else {
                        Button("Dienst prüfen", action: check)
                            .accessibilityIdentifier("jira.service.check")
                            .disabled(JiraOAuth.origin(address) == nil)
                    }
                    if failed {
                        Text("Dienst nicht bestätigt. Prüfe Adresse, Netzwerk, Rückrufadresse und Berechtigungen.")
                            .foregroundStyle(.orangeText)
                    }
                } header: {
                    Text("Anmeldedienst").foregroundStyle(.secondaryText)
                } footer: {
                    Text("Verwende die HTTPS-Adresse deines Anmeldedienstes ohne Pfad. Die Adresse deines Jira-Projekts ist dafür ungeeignet.")
                        .foregroundStyle(.secondaryText)
                }
                if let checked {
                    Section {
                        Label("Dienst erreichbar", systemImage: "checkmark.circle")
                        Text(verbatim: checked.origin.absoluteString).textSelection(.enabled)
                        Text("Jira-Profil und Vorgänge lesen, Sitzung erneuern")
                        if checked.grant.boards { Text("Boards lesen") }
                        if checked.grant.write { Text("Jira-Vorgänge bearbeiten") }
                        if checked.grant.boardConfiguration {
                            Text("Zusätzliche Berechtigung für Board-Konfigurationen").foregroundStyle(.orangeText)
                        }
                        Button("Diesen Dienst verwenden") { confirmsTrust = true }
                            .accessibilityIdentifier("jira.service.use")
                    } header: {
                        Text("Angefragte Rechte").foregroundStyle(.secondaryText)
                    } footer: {
                        Text("Der Dienst tauscht Anmeldecodes aus und erneuert Tokens. Nutze nur einen Betreiber, dem du vertraust. Melde dich ausschließlich bei Atlassian an.")
                            .foregroundStyle(.secondaryText)
                    }
                    .alert("Diesem Anmeldedienst vertrauen?", isPresented: $confirmsTrust) {
                        Button("Verwenden") {
                            guard self.checked == checked, JiraOAuth.origin(address) == checked.origin else { return }
                            connection.useService(checked)
                            dismiss()
                        }
                        Button("Abbrechen", role: .cancel) {}
                    } message: {
                        Text(verbatim: checked.origin.absoluteString)
                    }
                }
                Section {
                    Text("1. Verwende den Dienst deiner Organisation oder richte die Vorlage auf einem eigenen HTTPS-Server ein.")
                    Text("2. Hinterlege die Rückrufadresse beim Betreiber der Atlassian-Integration. Das Client-Secret bleibt auf dem Server.")
                    Text(verbatim: JiraOAuth.origin(address)?.appending(path: "callback").absoluteString ?? "https://login.example.org/callback")
                        .font(.footnote.monospaced()).textSelection(.enabled)
                    Text("3. Prüfe den Dienst hier. Melde dich anschließend mit deinem persönlichen Atlassian-Konto an und wähle deine Jira-Instanz.")
                    if let template = Self.template {
                        ShareLink(item: template) {
                            Label("Servervorlage und Anleitung teilen", systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("jira.service.template")
                    }
                } header: {
                    Text("Eigenen Dienst einrichten").foregroundStyle(.secondaryText)
                }
                if connection.hasCustomService {
                    Button("Eigene Adresse entfernen", role: .destructive) {
                        connection.useService(nil)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Jira-Anmeldung")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            }
            .onAppear { if address.isEmpty { address = connection.serviceOrigin?.absoluteString ?? "" } }
            .onDisappear { checkTask?.cancel() }
        }
    }

    private func check() {
        guard !checking else { return }
        let candidate = address
        checking = true
        failed = false
        checked = nil
        checkTask = Task {
            let result = try? await connection.checkService(candidate)
            guard !Task.isCancelled, candidate == address else { return }
            checking = false
            checked = result
            failed = result == nil
        }
    }
}
