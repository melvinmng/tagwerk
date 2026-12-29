import Foundation
import GitHubKit
import RemindersKit
import SwiftUI

/// "GitHub" section of the settings: login state, project choice and sign-out.
struct GitHubSettingsSection: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var loginModel: GitHubLoginModel?

    var body: some View {
        @Bindable var settings = environment.settings
        Section {
            if environment.isGitHubActive {
                LabeledContent("Angemeldet als") {
                    Text(verbatim: environment.gitHub.login ?? "…").foregroundStyle(.secondaryText)
                }
                NavigationLink(value: SettingsDestination.githubProjects) {
                    LabeledContent("Projekte") { Text(verbatim: projectSummary).foregroundStyle(.secondaryText) }
                }
                if environment.jira.provider == nil {
                    NavigationLink("GitHub-Kontakte") { RemoteContactLinksPage() }
                }
                Button("Abmelden", role: .destructive) {
                    Task { await (loginModel ?? environment.makeGitHubLoginModel()).signOut() }
                }
            } else if let loginModel {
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
        let all = environment.gitHub.projects
        guard !all.isEmpty else { return "–" }
        let selected = environment.settings.selectedProjectIDs.map(Set.init) ?? environment.gitHub.defaultSelectedProjectIDs
        let count = selected.intersection(all.map(\.id)).count
        return String(localized: "\(count) von \(all.count)")
    }
}

/// The page "Projekte" of the GitHub settings: which projects the task lists show.
struct GitHubProjectsPage: View {
    var preferredIDs: Set<String> = []
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        @Bindable var settings = environment.settings
        if environment.isGitHubActive {
            SourceSelectionView(title: "Projekte", items: projectItems,
                                defaultSelection: environment.gitHub.defaultSelectedProjectIDs,
                                selection: $settings.selectedProjectIDs, source: .projects,
                                reloading: environment.taskList.loadingSources.contains(.github),
                                onReload: { Task { await environment.taskList.reload(only: [.github]) } })
                .onChange(of: settings.selectedProjectIDs) { _, _ in
                    Task { await environment.taskList.reload(only: [.github]) }
                }
        } else {
            Form { GitHubLoginView(model: environment.makeGitHubLoginModel()) }
                .navigationTitle("Projekte")
        }
    }

    private var projectItems: [ListInfo] {
        environment.gitHub.projects.sorted { preferredIDs.contains($0.id) && !preferredIDs.contains($1.id) }
            .map { ListInfo(id: $0.id, title: $0.title, colorHex: nil, kind: .other) }
    }
}
