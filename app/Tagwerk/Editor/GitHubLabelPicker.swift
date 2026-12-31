import GitHubKit
import SwiftUI

@MainActor
protocol LabelPickerSource: AnyObject {
    var account: UUID { get }
    var offlineSince: Date? { get }
    var login: String? { get }
    func repositoryLabels(_ repository: String, session: UUID, refresh: Bool) async throws -> [RepositoryLabel]
    func changeRepositoryLabel(_ change: RepositoryLabelChange, repository: String, session: UUID) async throws -> [RepositoryLabel]
}

extension GitHubTaskProvider: LabelPickerSource {}

struct GitHubLabelPicker: View {
    let source: any LabelPickerSource
    let repository: String
    let selection: [String]
    let creating: Bool
    let readOnly: Bool
    let measuresUsage: Bool
    let toggle: @MainActor (RepositoryLabel, Bool, UUID) async throws -> Void
    let deleted: @MainActor (RepositoryLabel) async throws -> Void
    @State private var session: UUID?
    @State private var presented = false
    @State private var query = ""
    @State private var labels: [RepositoryLabel] = []
    @State private var loading = false
    @State private var writing = false
    @State private var message: String?

    private var writable: Bool { !readOnly && source.offlineSince == nil && source.account == session && source.login != nil }

    var body: some View {
        Button {
            if measuresUsage { AppTelemetry.client.record(.labelsOpen) }
            presented = true
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Labels")
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondaryText)
                }
                ForEach(selection, id: \.self) { name in
                    LabelChip(name: name, hex: labels.first { $0.name == name }?.color)
                }
            }
        }
        .accessibilityIdentifier("github.labels")
        .task(id: repository) {
            session = source.account
            await load(refresh: false)
        }
        .onChange(of: source.account) { _, _ in
            presented = false
            labels = []
            session = nil
        }
        .sheet(isPresented: $presented) {
            NavigationStack {
                List {
                    Section {
                        Text(verbatim: repository).font(.headline)
                        if !writable { Text("Labels sind nur lesbar.") }
                        else if creating { Text("Die Auswahl wird beim Erstellen des Issues gespeichert.") }
                        else { Text("Antippen ändert die Zuordnung sofort auf GitHub. Das Label bleibt im Repository.") }
                        if let message { Text(verbatim: message).foregroundStyle(.redText) }
                        if loading || writing { ProgressView() }
                    }
                    Section {
                        let found = RepositoryLabel.filtered(labels, matching: query)
                        if found.isEmpty && !loading && message == nil { Text("Keine Labels gefunden") }
                        ForEach(found) { label in
                            let selected = selection.contains(label.name)
                            Button {
                                guard let session, writable, !writing else { return }
                                if measuresUsage { AppTelemetry.client.record(selected ? .labelsRemove : .labelsAssign) }
                                writing = true
                                Task {
                                    defer { writing = false }
                                    do {
                                        try await toggle(label, !selected, session)
                                        message = nil
                                    } catch { message = labelError(error) }
                                }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        LabelChip(name: label.name, hex: label.color)
                                        if let detail = label.description, !detail.isEmpty {
                                            Text(verbatim: detail).font(.footnote).foregroundStyle(.secondaryText)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .disabled(!writable || writing || loading)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .accessibilityHint(selected ? Text("Vom Issue entfernen") : Text("Zum Issue hinzufügen"))
                        }
                    }
                    if writable && !creating {
                        Section {
                            NavigationLink("Repository-Labels verwalten") {
                                List {
                                    NavigationLink("Neues Label") { editor(nil) }
                                    ForEach(labels) { label in
                                        NavigationLink { editor(label) } label: { LabelChip(name: label.name, hex: label.color) }
                                    }
                                }
                                .navigationTitle("Repository-Labels")
                            }
                            .disabled(loading || writing)
                        }
                    }
                }
                .navigationTitle("Labels")
                .searchable(text: $query, prompt: "Labels nach Name oder Beschreibung suchen")
                .refreshable { await load(refresh: true) }
                .task { await load(refresh: true) }
                .toolbar { Button("Fertig") { presented = false }.disabled(writing) }
            }
            .interactiveDismissDisabled(writing)
        }
    }

    private func editor(_ label: RepositoryLabel?) -> some View {
        RepositoryLabelEditor(repository: repository, label: label) { change in
            guard let session, writable, !writing else { throw CancellationError() }
            writing = true
            defer { writing = false }
            if measuresUsage {
                switch change {
                case .create: AppTelemetry.client.record(.labelsCreate)
                case .recolor: AppTelemetry.client.record(.labelsEdit)
                case .delete: AppTelemetry.client.record(.labelsDelete)
                }
            }
            labels = try await source.changeRepositoryLabel(change, repository: repository, session: session)
            if case .delete(let removed) = change, selection.contains(removed.name) {
                try await deleted(removed)
            }
        }
    }

    private func load(refresh: Bool) async {
        guard let session, !writing, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let fresh = try await source.repositoryLabels(repository, session: session, refresh: refresh)
            guard !Task.isCancelled, source.account == session else { return }
            labels = fresh
            message = nil
        } catch is CancellationError { }
        catch { message = labelError(error) }
    }
}

private struct LabelChip: View {
    let name: String
    let hex: String?
    var body: some View {
        let rgb = hex.flatMap(RepositoryLabel.rgb) ?? 0x64748b
        let color = Color(.sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                          blue: Double(rgb & 255) / 255)
        Text(verbatim: name)
            .font(.subheadline.weight(.medium))
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(RepositoryLabel.darkText(on: rgb) ? Color.black : Color.white)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(color, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct RepositoryLabelEditor: View {
    let repository: String
    let label: RepositoryLabel?
    let save: @MainActor (RepositoryLabelChange) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var color = "0969da"
    @State private var detail = ""
    @State private var deleting = false
    @State private var saving = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                Text(verbatim: repository).font(.headline)
                if label == nil {
                    TextField("Labelname", text: $name)
                    TextField("Beschreibung", text: $detail, axis: .vertical)
                }
                TextField("Farbe (RRGGBB)", text: $color).autocorrectionDisabled().textInputAutocapitalization(.never)
                LabelChip(name: name.isEmpty ? String(localized: "Vorschau") : name, hex: color)
            } footer: {
                WrappingTextLabel.footnote("Diese Änderung gilt für das gesamte Repository und alle Issues mit diesem Label.")
            }
            if let message { Text(verbatim: message).foregroundStyle(.redText) }
            Button("Im Repository speichern") {
                if let label { submit(.recolor(label, color: color)) }
                else { submit(.create(name: name.trimmingCharacters(in: .whitespacesAndNewlines), color: color, description: detail)) }
            }
            .disabled(RepositoryLabel.rgb(color) == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || detail.count > 100)
            if let label {
                Button("Label im Repository löschen", role: .destructive) { deleting = true }
                    .confirmationDialog("Label im gesamten Repository löschen?", isPresented: $deleting, titleVisibility: .visible) {
                        Button("Für alle Issues löschen", role: .destructive) { submit(.delete(label)) }
                        Button("Abbrechen", role: .cancel) {}
                    } message: { Text(verbatim: "\(repository) · \(label.name)") }
            }
        }
        .onAppear { if let label { name = label.name; color = label.color } }
        .disabled(saving)
        .navigationBarBackButtonHidden(saving)
        .navigationTitle("Repository-Label")
    }

    private func submit(_ change: RepositoryLabelChange) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do { try await save(change); dismiss() }
            catch { message = labelError(error) }
        }
    }
}

private func labelError(_ error: Error) -> String {
    switch error {
    case IssueLabelError.unconfirmed:
        String(localized: "GitHub hat die Label-Änderung nicht bestätigt. Die Auswahl wurde aktualisiert. Prüfe deine Rechte und versuche es erneut.")
    case GitHubAPIError.http(403): String(localized: "GitHub hat die Änderung abgelehnt. Prüfe deine Rechte.")
    case GitHubAPIError.http(404): String(localized: "Label, Issue oder Repository ist nicht mehr erreichbar.")
    case GitHubAPIError.http(422): String(localized: "Prüfe Labelname, Farbe und Beschreibung auf GitHub.")
    default: String(localized: "GitHub konnte den aktuellen Stand nicht bestätigen. Bitte aktualisieren.")
    }
}
