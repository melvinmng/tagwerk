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
                    LabeledContent("Projekte, Boards und Filter") {
                        if let ids = provider.selection { Text(verbatim: String(ids.count)) }
                        else { Text("Alle") }
                    }
                }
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
    @State private var selected: Set<String>
    @State private var all: Bool
    @State private var query = ""
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss

    init(provider: JiraTaskProvider) {
        self.provider = provider
        _all = State(initialValue: provider.selection == nil)
        _selected = State(initialValue: provider.selection ?? [])
    }

    var body: some View {
        List {
            Section {
                Toggle("Mir zugewiesene Vorgänge aus allen Projekten", isOn: $all)
            } footer: {
                Text("Ohne diese Option zählen die ausgewählten Projekte, Boards und Filter zusammen. Ein Vorgang erscheint nur einmal.")
            }
            if !all {
                ForEach(JiraScope.Kind.allCases, id: \.self) { kind in
                    Section {
                        let scopes = provider.catalog.scopes.filter {
                            $0.kind == kind && (query.isEmpty || $0.title.localizedStandardContains(query))
                        }
                        if provider.catalog.unavailable.contains(kind) {
                            Text("Diese Auswahl ist für deine Jira-Instanz gerade nicht verfügbar.").foregroundStyle(.secondaryText)
                        } else if scopes.isEmpty {
                            Text("Keine Einträge").foregroundStyle(.secondaryText)
                        } else if kind == .board && !provider.account.site.canReadBoardConfiguration {
                            Text("Ohne Zugriff auf die Board-Konfiguration zeigt Tagwerk den Status der Vorgänge. Die Board-Schätzung fehlt.")
                                .font(.footnote).foregroundStyle(.secondaryText)
                        }
                        ForEach(scopes) { entry in
                            Toggle(isOn: Binding(get: { selected.contains(entry.id) }, set: { include in
                                if include { selected.insert(entry.id) } else { selected.remove(entry.id) }
                            })) {
                                Text(verbatim: entry.title)
                            }
                        }
                    } header: { Text(kind.heading) }
                }
                let missing = selected.subtracting(provider.catalog.scopes.map(\.id))
                if !missing.isEmpty {
                    Button("Nicht verfügbare Einträge aus der Auswahl entfernen") { selected.subtract(missing) }
                }
            }
        }
        .searchable(text: $query)
        .navigationTitle("Jira")
        .refreshable { await environment.taskList.reload(only: [.jira]) }
        .onDisappear {
            JiraSelectionCommit.apply(all ? nil : selected, to: provider) {
                AppTelemetry.client.record(.sourcesJira)
                Task {
                    await environment.taskList.reload(only: [.jira])
                    await environment.projectProgress.reloadCatalog()
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                SheetToolbarButton(.done) { dismiss() }
            }
        }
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
