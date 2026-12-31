import SwiftUI
import TagwerkCore

struct JiraSettingsSection: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var confirmingSignOut = false

    var body: some View {
        let connection = environment.jira
        Section {
            if let provider = connection.provider {
                LabeledContent("Angemeldet als") { Text(verbatim: provider.account.displayName) }
                LabeledContent("Instanz") { Text(verbatim: provider.account.site.name) }
                if let grant = provider.account.site.grant, !grant.write {
                    Text("Jira ist nur zum Lesen verbunden. Du kannst Vorgänge auf diesem Gerät planen.")
                        .font(.footnote).foregroundStyle(.secondaryText)
                }
                NavigationLink {
                    JiraSelectionView(provider: provider)
                } label: {
                    AdaptiveValueRow {
                        Text("Projekte, Boards und Filter")
                    } value: {
                        Text(verbatim: RemoteSelection.summary(provider.selection)).foregroundStyle(.secondaryText)
                    }
                }
                .accessibilityIdentifier("jira.selection")
                if !environment.isGitHubActive {
                    NavigationLink("Jira-Kontakte") { RemoteContactLinksPage() }
                }
                Button("Bei Jira abmelden", role: .destructive) { confirmingSignOut = true }
                    .confirmationDialog("Bei Jira abmelden?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
                        Button("Abmelden", role: .destructive) { Task { await environment.deactivateJira() } }
                    } message: {
                        Text("Die zwischengespeicherten Jira-Vorgänge werden von diesem Gerät entfernt.")
                    }
            } else {
                JiraLoginContent()
                    .onDisappear { connection.cancelChoice() }
            }
            if let message = connection.error {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orangeText)
            }
        } header: {
            Text("Remote · Jira").foregroundStyle(.secondaryText)
        } footer: {
            Text("Tagwerk speichert deine Jira-Anmeldung im Schlüsselbund dieses Geräts und erneuert sie automatisch. Bei Atlassian kannst du den Zugriff unter „Verbundene Apps“ widerrufen.")
                .foregroundStyle(.secondaryText)
        }
    }
}

struct JiraLoginContent: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showsService = false

    var body: some View {
        let connection = environment.jira
        if connection.working {
            ProgressView("Jira wird verbunden …")
        } else if connection.sites.isEmpty {
            if let origin = connection.serviceOrigin {
                Button("Mit Jira anmelden") {
                    Task { await connection.start(in: environment.taskList) }
                }
                .accessibilityIdentifier("jira.signIn")
                .disabled(connection.retryUnlock)
                Text(verbatim: origin.host() ?? "").font(.footnote).foregroundStyle(.secondaryText)
            }
            Button { showsService = true } label: {
                if connection.isConfigured { Text("Anmeldedienst ändern") }
                else { Text("Jira-Anmeldung einrichten") }
            }
            .accessibilityIdentifier("jira.service")
            .disabled(connection.retryUnlock)
            .sheet(isPresented: $showsService) {
                JiraServiceSetup(connection: connection)
            }
        } else {
            Text("Instanz wählen").font(.headline)
            ForEach(connection.sites) { site in
                Button {
                    Task { await connection.select(site, in: environment.taskList) }
                } label: {
                    VStack(alignment: .leading) {
                        Text(verbatim: site.name)
                        Text(verbatim: site.url.host() ?? "").font(.caption).foregroundStyle(.secondaryText)
                    }
                }
            }
            Button("Abbrechen", role: .cancel) { connection.cancelChoice() }
        }
    }
}

extension JiraScope.Kind {
    var heading: String {
        switch self {
        case .project: String(localized: "Projekte")
        case .board: String(localized: "Boards")
        case .filter: String(localized: "Gespeicherte Filter")
        }
    }
}

struct JiraSelectionView: View {
    let provider: JiraTaskProvider
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let key = "jira:" + provider.account.namespace
        let selection = RemoteSelection(active: provider.selection, remembered: environment.settings.rememberedSelection(for: key))
        RemoteSelectionPage(source: .jira, groups: JiraScope.Kind.allCases.map(group), selection: selection, currentAvailableIDs: {
            guard environment.jira.provider === provider, provider.api.session.active,
                  provider.catalog.incomplete.isEmpty else { return nil }
            return Set(provider.catalog.scopes.map(\.id))
        }) {
            provider.invalidateDirectory()
            await environment.taskList.reload(only: [.jira])
        } commit: { original, draft in
            guard environment.jira.provider === provider, provider.api.session.active,
                  provider.selection == original.active else { return }
            environment.settings.rememberSelection(draft.manual, for: key)
            JiraSelectionCommit.apply(draft.active, to: provider) {
                AppTelemetry.client.record(.sourcesJira)
                Task {
                    await environment.taskList.reload(only: [.jira])
                    await environment.projectProgress.reloadCatalog()
                }
            }
        }
        .id(ObjectIdentifier(provider))
    }

    private func group(_ kind: JiraScope.Kind) -> RemoteSelectionPage.Group {
        let entries = provider.catalog.scopes.filter { $0.kind == kind }.map {
            RemoteSelectionPage.Entry(id: $0.id, title: $0.title)
        }
        var notice: String?
        if provider.catalog.unavailable.contains(kind) {
            notice = String(localized: "Diese Auswahl ist für deine Jira-Instanz gerade nicht verfügbar.")
        } else if kind == .board && !entries.isEmpty && !provider.account.site.canReadBoardConfiguration {
            notice = String(localized: "Ohne Zugriff auf die Board-Konfiguration zeigt Tagwerk den Status der Vorgänge. Die Board-Schätzung fehlt.")
        }
        return .init(id: kind.rawValue, title: kind.heading, entries: entries, notice: notice)
    }
}

@MainActor
enum JiraSelectionCommit {
    static func apply(_ selection: Set<String>?, to provider: JiraTaskProvider, reload: () -> Void) {
        guard selection != provider.selection else { return }
        provider.choose(selection)
        reload()
    }
}
