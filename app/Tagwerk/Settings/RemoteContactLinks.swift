import Foundation
import SwiftUI
import TagwerkCore

/// Address book links stay on this device. The encoded cases also read the original GitHub links.
enum RemoteContactLink: Codable, Equatable {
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
    var remoteContactLinks: [String: RemoteContactLink] {
        get {
            decodedSettings.contacts.value(for: gitHubContactLinksData) { data in
                guard let data else { return [:] }
                let decoder = JSONDecoder()
                if let links = try? decoder.decode([String: RemoteContactLink].self, from: data) { return links }
                let previous = try? decoder.decode([String: UUID].self, from: data)
                return previous?.mapValues { .friend($0) } ?? [:]
            }
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { gitHubContactLinksData = data }
        }
    }

    /// Keep writes from older GitHub-only controls scoped to that service.
    var gitHubContactLinks: [String: RemoteContactLink] {
        get { remoteContactLinks.filter { !$0.key.contains(":") } }
        set {
            let other = remoteContactLinks.filter { $0.key.contains(":") }
            remoteContactLinks = other.merging(newValue.filter { !$0.key.contains(":") }) { stored, _ in stored }
        }
    }
}

/// A handle and a local contact are independent identities. Only the user's explicit link joins them.
struct RemoteContactAccount: Identifiable, Equatable {
    let id: String
    let source: TaskSource
    let name: String
    var reference: String?

    var label: String {
        let service = source == .jira ? "Jira" : "GitHub"
        return [service, name, reference].compactMap { $0 }.joined(separator: " · ")
    }

    static func jiraKey(cloud: String, accountID: String) -> String? {
        guard UUID(uuidString: cloud) != nil, !accountID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let site = cloud.lowercased()
        return "jira:\(site):" + JiraAccount.namespace(cloud: site, accountID: accountID)
    }

    /// Keep the native label visible when choosing a remote write target.
    static func label(_ native: String, contact: String?) -> String {
        guard let contact, contact.caseInsensitiveCompare(native) != .orderedSame else { return native }
        return "\(contact) · \(native)"
    }

    /// Do not offer a blind choice between indistinguishable Jira names. Issue rows can add a visible issue key.
    static func candidates(_ choices: [JiraChoice], in project: JiraScope, viewer: JiraAccount) -> [Self] {
        guard project.kind == .project, project.cloud == viewer.site.id else { return [] }
        let names = Dictionary(grouping: choices, by: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        return names.compactMap { name, matches -> Self? in
            guard !name.isEmpty, matches.count == 1, let user = matches.first, user.id != viewer.accountID,
                  let id = jiraKey(cloud: project.cloud, accountID: user.id) else { return nil }
            return Self(id: id, source: .jira, name: user.name, reference: project.key)
        }.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }

    static func candidates(_ logins: [String], viewer: String?) -> [Self] {
        let handles = Set(logins.map { $0.lowercased() })
        return handles.sorted().compactMap { login in
            guard !login.isEmpty, !login.contains(":"), login != viewer?.lowercased() else { return nil }
            return Self(id: login, source: .github, name: "@" + login)
        }
    }

    static func accounts(in items: [TaskItem], links: [String: RemoteContactLink], includeGitHub: Bool,
                         githubViewer: String?, jira: JiraAccount?) -> [Self] {
        var accounts: [String: Self] = [:]
        if includeGitHub {
            let viewer = githubViewer?.lowercased()
            var handles = Set(links.keys.filter { !$0.contains(":") })
            for task in items where task.id.source == .github {
                handles.formUnion(((task.assignees ?? []) + (task.blockerLogins ?? [])).map { $0.lowercased() })
            }
            for handle in handles where !handle.isEmpty && !handle.contains(":") && handle.lowercased() != viewer {
                accounts[handle] = Self(id: handle, source: .github, name: "@" + handle)
            }
        }
        if let jira {
            let prefix = "jira:\(jira.site.id):"
            let viewerKey = prefix + jira.namespace
            for key in links.keys where key.hasPrefix(prefix) && key != viewerKey {
                accounts[key] = Self(id: key, source: .jira, name: String(localized: "Jira-Konto außerhalb der Liste"))
            }
            for task in items where task.id.source == .jira && task.id.rawValue.hasPrefix(jira.site.id + ":") {
                for id in task.assignees ?? [] {
                    guard let key = jiraKey(cloud: jira.site.id, accountID: id), key != viewerKey,
                          let name = task.assigneeNames[id] else { continue }
                    accounts[key] = Self(id: key, source: .jira, name: name, reference: task.jiraKey)
                }
                for (index, key) in task.blockerContactKeys.enumerated() {
                    guard let key, key.hasPrefix(prefix), key != viewerKey, let names = task.blockerLogins,
                          names.indices.contains(index) else { continue }
                    let refs = task.openBlockerReferences ?? []
                    let reference = refs.indices.contains(index) && refs[index] != names[index] ? refs[index] : nil
                    accounts[key] = Self(id: key, source: .jira, name: names[index], reference: reference)
                }
            }
        }
        return accounts.values.sorted {
            let order = $0.label.localizedStandardCompare($1.label)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    struct Group: Identifiable {
        let id: String
        let name: String
        let link: RemoteContactLink
        var accounts: [RemoteContactAccount]
    }

    @MainActor
    static func grouped(_ accounts: [Self], links: [String: RemoteContactLink], friends: FriendsStore) -> [Group] {
        var groups: [String: Group] = [:]
        for account in accounts {
            guard let link = links[account.id], let person = link.resolve(in: friends) else { continue }
            let group = Group(id: person.id, name: person.name, link: link, accounts: [])
            groups[person.id, default: group].accounts.append(account)
        }
        return groups.values.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}

struct RemoteContactRowsFilter {
    let available: [RemoteContactAccount]
    let groups: [RemoteContactAccount.Group]

    var isEmpty: Bool { available.isEmpty && groups.isEmpty }

    init(accounts: [RemoteContactAccount], groups: [RemoteContactAccount.Group], query: String) {
        let terms = query.split { $0.isWhitespace || $0 == "·" }.map(String.init)
        func matches(_ account: RemoteContactAccount, person: String? = nil) -> Bool {
            terms.allSatisfy { term in
                person?.localizedStandardContains(term) == true || account.label.localizedStandardContains(term)
            }
        }

        // Classify before filtering so a hidden link can never become an available account.
        let linked = Set(groups.flatMap { $0.accounts.map(\.id) })
        available = accounts.filter { !linked.contains($0.id) && matches($0) }
        self.groups = groups.compactMap { group in
            var result = group
            result.accounts = group.accounts.filter { matches($0, person: group.name) }
            return result.accounts.isEmpty ? nil : result
        }
    }
}

struct RemoteContactLinksPage: View {
    @Environment(AppEnvironment.self) private var environment

    private struct Session: Hashable {
        let github: UUID?
        let jira: String?
    }

    var body: some View {
        let links = environment.settings.remoteContactLinks
        let jira = environment.jira.provider?.account
        let github = environment.isGitHubActive
        let accounts = RemoteContactAccount.accounts(in: environment.taskList.items, links: links,
            includeGitHub: github, githubViewer: environment.gitHub.login, jira: jira)
        let groups = RemoteContactAccount.grouped(accounts, links: links, friends: environment.friendsStore)
        RemoteContactList(accounts: accounts, groups: groups)
            .id(Session(github: github ? environment.gitHub.account : nil, jira: jira?.namespace))
    }
}

private struct RemoteContactList: View {
    let accounts: [RemoteContactAccount]
    let groups: [RemoteContactAccount.Group]
    @Environment(AppEnvironment.self) private var environment
    @State private var query = ""

    private var title: String {
        switch (environment.isGitHubActive, environment.jira.provider != nil) {
        case (true, false): String(localized: "GitHub-Kontakte")
        case (false, true): String(localized: "Jira-Kontakte")
        default: String(localized: "Remote-Kontakte")
        }
    }

    var body: some View {
        let rows = RemoteContactRowsFilter(accounts: accounts, groups: groups, query: query)
        Form {
            Section {
                if accounts.isEmpty {
                    WrappingTextLabel(text: String(localized: "Keine zugeordneten Konten oder zuständigen Personen gefunden."))
                } else if rows.isEmpty {
                    Text("Keine Treffer für „\(query)“.").foregroundStyle(.secondaryText)
                }
                ForEach(rows.available) { account in
                    row(account, groups: groups)
                }
            } header: {
                if !rows.available.isEmpty {
                    Text("Nicht zugeordnet").foregroundStyle(.secondaryText)
                }
            } footer: {
                WrappingTextLabel.footnote("Mehrere GitHub- und Jira-Konten können zu derselben Person gehören. Die Zuordnung gilt nur auf diesem Gerät.")
            }
            ForEach(rows.groups) { group in
                Section {
                    ForEach(group.accounts) { account in
                        row(account, groups: groups, person: group.name)
                    }
                } header: {
                    Text(verbatim: group.name).foregroundStyle(.secondaryText)
                }
            }
            if environment.isGitHubActive || environment.jira.provider?.catalog.projects.isEmpty == false {
                NavigationLink("Weitere Konten suchen") { RemoteContactDirectory(groups: groups) }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Person oder Konto filtern")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ account: RemoteContactAccount, groups: [RemoteContactAccount.Group], person: String? = nil) -> some View {
        NavigationLink {
            RemoteContactLinkPage(account: account, groups: groups)
        } label: {
            WrappingTextLabel(text: account.label, bold: true)
        }
        .accessibilityLabel(Text(verbatim: [account.label, person].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityHint("Kontakt wählen")
    }
}

struct RemoteContactLinkPage: View {
    let account: RemoteContactAccount
    let groups: [RemoteContactAccount.Group]
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var showsPicker = false
    @State private var missingName = false

    var body: some View {
        let current = environment.settings.remoteContactLinks[account.id]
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
                    Button("Zuordnung entfernen") { select(nil) }
                }
            } footer: {
                WrappingTextLabel.footnote("Du änderst nur die Anzeige in Tagwerk. Die Zuweisung im Projekt bleibt unverändert.")
            }
            if !groups.isEmpty {
                Section {
                    ForEach(groups) { group in
                        Button { select(group.link) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                WrappingTextLabel(text: group.name, bold: true)
                                WrappingTextLabel(text: group.accounts.map(\.label).joined(separator: ", "), style: .subheadline,
                                                  color: UIColor(Color.secondaryText))
                            }
                        }
                        .accessibilityLabel(Text(verbatim: group.name))
                        .accessibilityValue(Text(verbatim: group.accounts.map(\.label).joined(separator: ", ")))
                    }
                } header: {
                    Text("Bereits verknüpft").foregroundStyle(.secondaryText)
                }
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
        .navigationTitle(account.name)
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
        .sheet(isPresented: $showsPicker) {
            ContactSearchSheet(single: true, onFinish: { choice in
                showsPicker = false
                guard let contact = choice?.contacts.first else { return }
                environment.settings.remoteContactLinks[account.id] = .addressBook(identifier: contact.identifier, name: contact.givenName)
            }) {
                RemoteContactPicker { link in
                    showsPicker = false
                    guard let link else { missingName = true; return }
                    environment.settings.remoteContactLinks[account.id] = link
                } onCancel: { showsPicker = false }
            }
            .modifier(UITestAppearance())
        }
    }

    private func select(_ link: RemoteContactLink?) {
        environment.settings.remoteContactLinks[account.id] = link
        dismiss()
    }
}
