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
                LabeledContent("Angemeldet als", value: environment.gitHub.login ?? "…")
                NavigationLink(value: SettingsDestination.githubProjects) {
                    LabeledContent("Projekte", value: projectSummary)
                }
                NavigationLink("GitHub-Kontakte") { GitHubContactLinksPage() }
                Button("Abmelden", role: .destructive) {
                    Task { await (loginModel ?? environment.makeGitHubLoginModel()).signOut() }
                }
            } else if let loginModel {
                GitHubLoginView(model: loginModel)
            }
        } header: {
            Text("GitHub")
                .foregroundStyle(.secondaryText)
        } footer: {
            Text("Die Anmeldung erneuert sich automatisch. Ohne Nutzung läuft sie nach etwa 6 Monaten ab. Vollständig widerrufen: github.com → Settings → Applications → Authorized OAuth Apps.")
                .foregroundStyle(.secondaryText)
        }
        .task { if loginModel == nil { loginModel = environment.makeGitHubLoginModel() } }
        .onChange(of: settings.selectedProjectIDs) { _, _ in
            Task { await environment.taskList.reload() }
        }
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
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        @Bindable var settings = environment.settings
        SourceSelectionView(title: "Projekte", items: projectItems,
                            defaultSelection: environment.gitHub.defaultSelectedProjectIDs,
                            selection: $settings.selectedProjectIDs)
    }

    private var projectItems: [ListInfo] {
        environment.gitHub.projects.map { ListInfo(id: $0.id, title: $0.title, colorHex: nil, kind: .other) }
    }
}

/// Store only local IDs. Renames are reflected immediately and deleting a contact restores the login.
extension AppSettings {
    var gitHubContactLinks: [String: UUID] {
        get {
            guard let data = gitHubContactLinksData else { return [:] }
            return (try? JSONDecoder().decode([String: UUID].self, from: data)) ?? [:]
        }
        set { gitHubContactLinksData = try? JSONEncoder().encode(newValue) }
    }
}

private struct GitHubContactLinksPage: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let settings = environment.settings
        let people = environment.friendsStore.friends().sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
        let logins = environment.taskList.items.flatMap { $0.blockerLogins ?? [] }
        let handles = Set(logins.map { $0.lowercased() }).union(settings.gitHubContactLinks.keys)
        Form {
            Section {
                if handles.isEmpty {
                    Text("Keine zuständigen GitHub-Nutzer für offene Blockaden gefunden.")
                }
                ForEach(handles.sorted(), id: \.self) { handle in
                    Picker(selection: Binding<UUID?>(get: {
                        let linked = settings.gitHubContactLinks[handle]
                        return people.first { $0.id == linked }?.id
                    }, set: { settings.gitHubContactLinks[handle] = $0 })) {
                        Text("GitHub-Namen anzeigen").tag(nil as UUID?)
                        ForEach(people, id: \.id) { person in
                            Text(person.displayName).tag(Optional(person.id))
                        }
                    } label: {
                        Text(verbatim: "@" + handle)
                    }
                    .pickerStyle(.navigationLink)
                }
            } footer: {
                Text("Ordne GitHub-Namen unter „Warte auf“ einem Kontakt aus „Freunde“ zu. Die Zuordnung bleibt auf diesem Gerät.")
                    .foregroundStyle(.secondaryText)
            }
        }
        .navigationTitle("GitHub-Kontakte")
    }
}
