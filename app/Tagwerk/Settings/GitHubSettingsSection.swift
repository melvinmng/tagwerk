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
                NavigationLink("GitHub-Kontakte") { GitHubContactLinksPage() }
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
        if environment.isGitHubActive {
            SourceSelectionView(title: "Projekte", items: projectItems,
                                defaultSelection: environment.gitHub.defaultSelectedProjectIDs,
                                selection: $settings.selectedProjectIDs, source: .projects,
                                reloading: environment.taskList.loadingSources.contains(.github),
                                onReload: { Task { await environment.taskList.reload(only: [.github]) } })
        } else {
            Form { GitHubLoginView(model: environment.makeGitHubLoginModel()) }
                .navigationTitle("Projekte")
        }
    }

    private var projectItems: [ListInfo] {
        environment.gitHub.projects.map { ListInfo(id: $0.id, title: $0.title, colorHex: nil, kind: .other) }
    }
}

/// Address book links are snapshots and never participate in friend reminders.
enum GitHubContactLink: Codable, Equatable {
    case friend(UUID)
    case addressBook(identifier: String, name: String)

    @MainActor
    func resolve(in store: FriendsStore) -> (id: String, name: String)? {
        switch self {
        case .friend(let id):
            guard let friend = store.friend(id) else { return nil }
            return (friend.contactIdentifier.map { "contact:" + $0 } ?? "friend:" + id.uuidString, friend.displayName)
        case .addressBook(let identifier, let name):
            return ("contact:" + identifier, name)
        }
    }
}

extension AppSettings {
    var gitHubContactLinks: [String: GitHubContactLink] {
        get {
            guard let data = gitHubContactLinksData else { return [:] }
            let decoder = JSONDecoder()
            if let links = try? decoder.decode([String: GitHubContactLink].self, from: data) { return links }
            let previous = try? decoder.decode([String: UUID].self, from: data)
            return previous?.mapValues { .friend($0) } ?? [:]
        }
        set { gitHubContactLinksData = try? JSONEncoder().encode(newValue) }
    }
}

struct GitHubContactLinksPage: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let links = environment.settings.gitHubContactLinks
        let logins = environment.taskList.items.flatMap { $0.blockerLogins ?? [] }
        let handles = Set(logins.map { $0.lowercased() }).union(links.keys)
        Form {
            Section {
                if handles.isEmpty {
                    WrappingTextLabel(text: String(localized: "Keine zuständigen GitHub-Nutzer für offene Blockaden gefunden."))
                }
                ForEach(handles.sorted(), id: \.self) { handle in
                    let name = links[handle]?.resolve(in: environment.friendsStore)?.name
                    NavigationLink {
                        GitHubContactLinkPage(handle: handle)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            WrappingTextLabel(text: "@" + handle, bold: true)
                            if let name {
                                WrappingTextLabel(text: name, style: .subheadline,
                                                  color: UIColor(Color.secondaryText))
                            } else {
                                WrappingTextLabel(text: String(localized: "Kontakt wählen"), style: .subheadline,
                                                  color: UIColor(Color.accentColor))
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .accessibilityLabel(["@" + handle, name ?? String(localized: "Kontakt wählen")].joined(separator: ", "))
                }
            } footer: {
                WrappingTextLabel.footnote("Wähle für „Warte auf“ eine Person aus „Freunde“ oder aus deinen Kontakten. Die Zuordnung bleibt auf diesem Gerät.")
            }
        }
        .navigationTitle("GitHub-Kontakte")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct GitHubContactLinkPage: View {
    let handle: String
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var showsPicker = false
    @State private var missingName = false

    var body: some View {
        let current = environment.settings.gitHubContactLinks[handle]
        let people = environment.friendsStore.friends().sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
        Form {
            Section {
                if let resolved = current?.resolve(in: environment.friendsStore) {
                    Label {
                        WrappingTextLabel(text: resolved.name, bold: true)
                    } icon: {
                        Image(systemName: "person.crop.circle").accessibilityHidden(true)
                    }
                }
                Button {
                    missingName = false
                    showsPicker = true
                } label: {
                    FormActionLabel("Aus Kontakten auswählen …", systemImage: "person.crop.circle.badge.plus")
                }
                .accessibilityLabel("Aus Kontakten auswählen …")
                if missingName {
                    WrappingTextLabel(text: String(localized: "Dieser Kontakt hat keinen Namen. Wähle einen anderen Kontakt."),
                                      color: UIColor(Color.redText))
                }
                if current != nil {
                    Button("GitHub-Namen anzeigen") { select(nil) }
                }
            } footer: {
                WrappingTextLabel.footnote("Die Zuordnung gilt nur in Tagwerk. Für offene Abhängigkeiten gilt dein Standard zum Nachfassen.")
            }
            if !people.isEmpty {
                Section {
                    ForEach(people, id: \.id) { person in
                        FormSelectionRow(title: Text(person.displayName), isSelected: current == .friend(person.id)) {
                            select(.friend(person.id))
                        }
                    }
                } header: {
                    Text("Freunde").foregroundStyle(.secondaryText)
                }
            }
        }
        .navigationTitle("@" + handle)
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
        .sheet(isPresented: $showsPicker) {
            ContactSearchSheet(single: true, onFinish: { choice in
                showsPicker = false
                guard let contact = choice?.contacts.first else { return }
                environment.settings.gitHubContactLinks[handle] = .addressBook(identifier: contact.identifier, name: contact.givenName)
            }) {
                GitHubContactPicker { link in
                    showsPicker = false
                    guard let link else { missingName = true; return }
                    environment.settings.gitHubContactLinks[handle] = link
                } onCancel: { showsPicker = false }
            }
            .modifier(UITestAppearance())
        }
    }

    private func select(_ link: GitHubContactLink?) {
        environment.settings.gitHubContactLinks[handle] = link
        dismiss()
    }
}
