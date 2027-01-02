import Foundation
import GitHubKit
import SwiftUI

/// "GitHub" section of the settings: login state, project choice and sign-out.
struct GitHubSettingsSection: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var loginModel: GitHubLoginModel?

    var body: some View {
        Section {
            if environment.isGitHubActive {
                LabeledContent("Angemeldet als") {
                    Text(verbatim: environment.gitHub.login ?? "…").foregroundStyle(.secondaryText)
                }
                NavigationLink(value: SettingsDestination.githubProjects) {
                    AdaptiveValueRow {
                        Text("Projekte")
                    } value: {
                        Text(verbatim: projectSummary).foregroundStyle(.secondaryText)
                    }
                }
                .accessibilityIdentifier("github.selection")
                if environment.jira.provider == nil {
                    NavigationLink("GitHub-Kontakte") { RemoteContactLinksPage() }
                }
                Button("Abmelden", role: .destructive) {
                    Task { await (loginModel ?? environment.makeGitHubLoginModel()).signOut() }
                }
                .accessibilityIdentifier("github.signOut")
            } else if let loginModel {
                let session = environment.gitHubSession
                if let deletion = session.pendingDeletion {
                    let warning = String(localized: "Lokal abgemeldet. GitHub-Zugangsdaten sind möglicherweise noch im Schlüsselbund gespeichert.")
                    Text(verbatim: warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("github.deletionWarning")
                        .onAppear { AccessibilityNotification.Announcement(warning).post() }
                    if session.retryFailed {
                        let failure = String(localized: "Die Zugangsdaten konnten erneut nicht gelöscht werden. Versuche es später noch einmal.")
                        Text(verbatim: failure)
                            .foregroundStyle(.redText)
                            .fixedSize(horizontal: false, vertical: true)
                            .onAppear { AccessibilityNotification.Announcement(failure).post() }
                    }
                    Button("GitHub-Zugangsdaten erneut löschen") {
                        Task { await session.retryDeletion(deletion) }
                    }
                    .disabled(session.isRetrying)
                    .accessibilityIdentifier("github.retryDeletion")
                }
                GitHubLoginView(model: loginModel)
            }
        } header: {
            Text("Remote · GitHub")
                .foregroundStyle(.secondaryText)
        } footer: {
            Text("Die Anmeldung erneuert sich automatisch. Ohne Nutzung läuft sie nach etwa 6 Monaten ab. Vollständig widerrufen: github.com → Settings → Applications → Authorized OAuth Apps.")
                .foregroundStyle(.secondaryText)
        }
        .task { if loginModel == nil { loginModel = environment.makeGitHubLoginModel() } }
    }

    private var projectSummary: String {
        RemoteSelection.summary(environment.settings.selectedProjectIDs.map(Set.init))
    }
}

struct GitHubProjectsPage: View {
    var preferredIDs: Set<String> = []
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        if environment.isGitHubActive {
            let settings = environment.settings
            let session = environment.gitHub.account
            let key = selectionKey
            let selection = RemoteSelection(active: settings.selectedProjectIDs.map(Set.init),
                                            remembered: key.flatMap { settings.rememberedSelection(for: $0) })
            let group = RemoteSelectionPage.Group(id: "github", title: String(localized: "Projekte"), entries: projectItems)
            RemoteSelectionPage(source: .github, groups: [group], selection: selection, canEdit: key != nil, currentAvailableIDs: {
                guard environment.isGitHubActive, environment.gitHub.account == session,
                      key == selectionKey else { return nil }
                return isDemo ? [DemoGitHubTaskProvider.projectID] : Set(environment.gitHub.projects.map(\.id))
            }) {
                await environment.taskList.reload(only: [.github])
            } commit: { original, draft in
                guard environment.isGitHubActive, environment.gitHub.account == session,
                      settings.selectedProjectIDs.map(Set.init) == original.active else { return }
                if let key { settings.rememberSelection(draft.manual, for: key) }
                guard draft.active != original.active else { return }
                AppTelemetry.client.record(.sourcesGithub)
                settings.selectedProjectIDs = draft.active?.sorted()
                Task {
                    await environment.taskList.reload(only: [.github])
                    await environment.projectProgress.reloadCatalog()
                }
            }
            .id(session)
            .id(key)
        } else {
            Form { GitHubLoginView(model: environment.makeGitHubLoginModel()) }
                .navigationTitle("Projekte")
        }
    }

    private var selectionKey: String? {
        isDemo ? "github:demo" : environment.gitHub.viewerID.map { "github:" + $0 }
    }

    private var isDemo: Bool { environment.taskList.provider(for: .github) is DemoGitHubTaskProvider }

    private var projectItems: [RemoteSelectionPage.Entry] {
        if isDemo {
            return [.init(id: DemoGitHubTaskProvider.projectID, title: "Beispiel-Projekt")]
        }
        return environment.gitHub.projects.sorted { preferredIDs.contains($0.id) && !preferredIDs.contains($1.id) }
            .map { .init(id: $0.id, title: $0.title) }
    }
}
