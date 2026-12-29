import Contacts
import ContactsUI
import SwiftUI

/// The search index lives only while the sheet is open. Fetch pictures and birthdays
/// only for the people explicitly selected for import.
private struct ContactRow: Identifiable, Sendable {
    let id: String
    let name: String
    let organization: String

    var company: String? { organization.isEmpty || organization == name ? nil : organization }

    func matches(_ terms: [Substring]) -> Bool {
        terms.allSatisfy { name.localizedStandardContains(String($0)) || organization.localizedStandardContains(String($0)) }
    }
}

private enum ContactDirectory {
    static func names() throws -> [ContactRow] {
        let keys = [CNContactIdentifierKey, CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey]
        let request = CNContactFetchRequest(keysToFetch: keys as [CNKeyDescriptor])
        request.sortOrder = .userDefault
        var rows: [ContactRow] = []
        try CNContactStore().enumerateContacts(with: request) { contact, _ in
            guard let parts = PickedContactMapper.nameParts(contact) else { return }
            let name = [parts.given, parts.family].filter { !$0.isEmpty }.joined(separator: " ")
            rows.append(ContactRow(id: contact.identifier, name: name, organization: contact.organizationName))
        }
        return rows
    }

    static func selected(_ ids: Set<String>) throws -> PickedContacts {
        let keys = [CNContactIdentifierKey, CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey,
                    CNContactThumbnailImageDataKey, CNContactBirthdayKey]
        let contacts = try CNContactStore().unifiedContacts(matching: CNContact.predicateForContacts(withIdentifiers: Array(ids)),
                                                           keysToFetch: keys as [CNKeyDescriptor])
        let picked = contacts.compactMap(PickedContactMapper.map)
        return PickedContacts(contacts: picked, withoutName: ids.count - picked.count)
    }
}

struct ContactSearchSheet<Fallback: View>: View {
    var single = false
    let onFinish: (PickedContacts?) -> Void
    @ViewBuilder let fallback: () -> Fallback
    @State private var rows: [ContactRow] = []
    @State private var selected = Set<String>()
    @State private var showsSelectedOnly = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""
    @State private var loading = true
    @State private var limited = false
    @State private var manageAccess = false
    @State private var useSystemPicker = false
    @State private var saving = false
    @State private var samples: PickedContacts?

    private var results: [ContactRow] {
        if showsSelectedOnly { return rows.filter { selected.contains($0.id) } }
        let terms = query.split(whereSeparator: \.isWhitespace)
        return terms.isEmpty ? rows : rows.filter { $0.matches(terms) }
    }

    var body: some View {
        if useSystemPicker {
            fallback().ignoresSafeArea()
        } else {
            NavigationStack {
                VStack(spacing: 0) {
                    if !showsSelectedOnly {
                        searchField
                    }
                    if !single {
                        selectionControls
                    }
                    List {
                        if limited {
                            Button("Weitere Kontakte freigeben") { manageAccess = true }
                        }
                        if loading {
                            ProgressView()
                        } else {
                            let matches = results
                            if matches.isEmpty {
                                if showsSelectedOnly {
                                    Text("Keine Kontakte ausgewählt")
                                } else {
                                    Text("Keine Kontakte gefunden")
                                }
                            }
                            ForEach(matches) { row in
                                Button { choose(row) } label: {
                                    HStack {
                                        if !single {
                                            Image(systemName: selected.contains(row.id) ? "checkmark.circle.fill" : "circle")
                                                .accessibilityHidden(true)
                                        }
                                        VStack(alignment: .leading) {
                                            WrappingTextLabel(text: row.name)
                                            if let company = row.company {
                                                WrappingTextLabel(text: company, style: .subheadline,
                                                                  color: UIColor(named: "TextSecondary") ?? .secondaryLabel)
                                            }
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel([row.name, row.company].compactMap { $0 }.joined(separator: ", "))
                                .accessibilityAddTraits(selected.contains(row.id) ? .isSelected : [])
                            }
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
                .navigationTitle("Kontakte")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetToolbarButton(.cancel) { onFinish(nil) }
                    }
                    if !single {
                        ToolbarItem(placement: .confirmationAction) {
                            SheetToolbarButton(.done) { Task { await finish() } }
                                .disabled(selected.isEmpty || saving)
                                .accessibilityIdentifier("contacts.confirm")
                        }
                    }
                }
                .disabled(saving)
                .contactAccessPicker(isPresented: $manageAccess) { _ in Task { await load() } }
                .task { await load() }
            }
        }
    }

    private var searchField: some View {
        HStack {
            Image(systemName: "magnifyingglass")
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(.secondaryText)
                .accessibilityHidden(true)
            ZStack(alignment: .leading) {
                if query.isEmpty {
                    WrappingTextLabel(text: typeSize.isAccessibilitySize ? String(localized: "Suchen") : String(localized: "Kontakte suchen"),
                                      color: UIColor(Color.secondaryText))
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
                TextField("", text: $query)
                    .font(.body)
                    .frame(minHeight: 44)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityLabel("Kontakte suchen")
                    .accessibilityIdentifier("contacts.search")
            }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Label("Löschen", systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly).minimumTapTarget()
                }
                .accessibilityIdentifier("contacts.clear")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, query.isEmpty ? 14 : 2)
        .padding(.vertical, typeSize.isAccessibilitySize ? 6 : 1)
        .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 19))
        .padding(.horizontal)
    }

    private var selectionControls: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(selected.count) ausgewählt")
                .font(.subheadline)
                .foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("contacts.selectionCount")
            WrappingToggle("Nur ausgewählte", isOn: $showsSelectedOnly)
                .frame(minHeight: 44)
                .accessibilityIdentifier("contacts.selectedOnly")
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private func choose(_ row: ContactRow) {
        if single {
            onFinish(PickedContacts(contacts: [PickedContact(identifier: row.id, givenName: row.name)]))
        } else if !selected.insert(row.id).inserted {
            selected.remove(row.id)
        }
    }

    private func load() async {
        #if DEBUG && targetEnvironment(simulator)
        if UITestMode.isFriendsRequested {
            let data = DemoData.fixedPickedContacts()
            samples = data
            rows = data.contacts.map { ContactRow(id: $0.identifier, name: $0.givenName + " " + $0.familyName, organization: "") }
            loading = false
            return
        }
        #endif
        do {
            if CNContactStore.authorizationStatus(for: .contacts) == .notDetermined {
                _ = try await CNContactStore().requestAccess(for: .contacts)
            }
            let status = CNContactStore.authorizationStatus(for: .contacts)
            guard status == .authorized || status == .limited else { useSystemPicker = true; return }
            limited = status == .limited
            let names = try await Task.detached(priority: .userInitiated) { try ContactDirectory.names() }.value
            guard !Task.isCancelled else { return }
            rows = names
            selected.formIntersection(names.map(\.id))
            loading = false
        } catch { useSystemPicker = true }
    }

    private func finish() async {
        saving = true
        defer { saving = false }
        let ids = selected
        if let samples {
            onFinish(PickedContacts(contacts: samples.contacts.filter { ids.contains($0.identifier) }))
            return
        }
        do {
            let choice = try await Task.detached(priority: .userInitiated) { try ContactDirectory.selected(ids) }.value
            onFinish(choice)
        } catch { useSystemPicker = true }
    }
}
