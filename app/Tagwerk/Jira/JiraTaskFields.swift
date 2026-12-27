import SwiftUI
import TagwerkCore

/// Jira has exactly one assignee. Keep account IDs in the draft and use display names only for presentation.
struct JiraAssigneeRow: View {
    @Environment(AppEnvironment.self) private var environment
    let source: JiraTaskProvider
    let project: JiraScope
    var issue: String?
    @Binding var person: JiraChoice?
    let required: Bool

    var body: some View {
        NavigationLink {
            JiraAssignees(source: source, project: project, issue: issue, person: $person, required: required)
        } label: {
            LabeledContent("Zugewiesen an") {
                Text(verbatim: person.map { $0.assignmentLabel(cloud: project.cloud, list: environment.taskList) }
                    ?? String(localized: "Niemand")).foregroundStyle(.secondaryText)
            }
        }
    }
}

extension JiraChoice {
    @MainActor
    func assignmentLabel(cloud: String, list: TaskListModel) -> String {
        let contact = RemoteContactAccount.jiraKey(cloud: cloud, accountID: id).flatMap { list.blockerContact($0) }
        return RemoteContactAccount.label(name, contact: contact?.name)
    }
}

private struct JiraAssignees: View {
    @Environment(AppEnvironment.self) private var environment
    let source: JiraTaskProvider
    let project: JiraScope
    let issue: String?
    @Binding var person: JiraChoice?
    let required: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var choices: [JiraChoice] = []
    @State private var errorText: String?
    @State private var loading = false

    var body: some View {
        List {
            if !required { row(nil) }
            if loading { ProgressView() }
            if let errorText { Text(errorText).foregroundStyle(.secondaryText) }
            ForEach(choices) { choice in row(choice) }
        }
        .navigationTitle("Zugewiesen an")
        .searchable(text: $query)
        .task(id: query) {
            loading = true
            choices = []
            errorText = nil
            let text = query
            do {
                if !text.isEmpty { try await Task.sleep(for: .milliseconds(350)) }
                let results = try await source.api.assignable(project: project.key ?? project.number, issue: issue, query: text)
                try Task.checkCancellation()
                let names = Dictionary(grouping: results, by: { label($0).lowercased() })
                choices = results.filter { names[label($0).lowercased()]?.count == 1 }
                if choices.count != results.count {
                    errorText = String(localized: "Gleichnamige Personen kannst du direkt in Jira zuweisen.")
                } else if results.isEmpty {
                    errorText = String(localized: "Keine zuweisbaren Personen gefunden.")
                }
            } catch {
                guard !Task.isCancelled else { return }
                errorText = TaskListModel.message(for: error)
            }
            loading = false
        }
    }

    private func label(_ value: JiraChoice) -> String {
        value.assignmentLabel(cloud: project.cloud, list: environment.taskList)
    }

    private func row(_ value: JiraChoice?) -> some View {
        Button {
            person = value
            dismiss()
        } label: {
            HStack {
                Text(verbatim: value.map(label) ?? String(localized: "Niemand"))
                Spacer()
                if person?.id == value?.id { Image(systemName: "checkmark") }
            }
        }
    }
}

struct JiraPriorityRow: View {
    let choices: [JiraChoice]
    @Binding var selection: String?
    let empty: String
    var required = false

    var body: some View {
        Picker("Priorität", selection: $selection) {
            if !required || selection == nil { Text(empty).tag(String?.none) }
            ForEach(choices) { value in Text(verbatim: value.name).tag(Optional(value.id)) }
        }
    }
}

/// Board numbers have no fixed relation to elapsed time. Keep their native label and value separate.
struct JiraBoardEstimates: View {
    @Binding var estimates: [BoardEstimate]

    var body: some View {
        ForEach($estimates) { $estimate in
            LabeledContent {
                if estimate.isWritable {
                    TextField(estimate.name, value: $estimate.value, format: .number)
                        .multilineTextAlignment(.trailing)
                        .keyboardType(.decimalPad)
                        .keyboardDoneButton()
                        .accessibilityLabel(Text(verbatim: estimate.name))
                        .accessibilityIdentifier("jira.estimate." + estimate.id)
                } else {
                    Text(verbatim: estimate.value?.formatted() ?? "–").foregroundStyle(.secondaryText)
                }
            } label: {
                Text(verbatim: estimate.name)
            }
        }
    }
}

struct JiraLabelsRow: View {
    @Binding var text: String

    var body: some View {
        LabeledContent("Labels") {
            TextField(form: "Mit Komma trennen", text: $text, axis: .vertical)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
                .keyboardDoneButton()
                .accessibilityLabel("Labels (kommagetrennt)")
        }
    }
}

struct JiraParentRow: View {
    @Binding var key: String?

    var body: some View {
        LabeledContent("Übergeordnet") {
            TextField(form: "Schlüssel", text: Binding(
                get: { key ?? "" },
                set: {
                    let value = $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    key = value.isEmpty ? nil : value
                }))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
                .accessibilityLabel("Übergeordneter Vorgang")
                .accessibilityHint("Vorgangsschlüssel, zum Beispiel APP-42")
        }
    }
}

/// A project or type change invalidates all dependent choices. Never submit metadata for an earlier selection.
@MainActor
@Observable
final class JiraCreationModel {
    var project: JiraScope?
    var types: [JiraChoice] = []
    var type: JiraChoice?
    var fields: JiraFields?
    var priorityID: String?
    var person: JiraChoice?
    var estimate: Int?
    var boardEstimates: [BoardEstimate] = []
    var parent: String?
    var labels = ""
    var inputs: [String: String] = [:]
    var errorText: String?
    var loading = false
    private var revision = 0

    var ready: Bool {
        guard let fields, fields.permits("summary"), fields.unsupported.isEmpty, let type else { return false }
        if (type.isSubtask || fields.requiredWithoutDefault.contains("parent")), parent == nil { return false }
        if fields.requiredWithoutDefault.contains("priority") && priorityID == nil { return false }
        if fields.requiredWithoutDefault.contains("timetracking") && estimate == nil { return false }
        if fields.requiredWithoutDefault.contains("assignee") && person == nil { return false }
        if fields.requiredWithoutDefault.contains("labels") && labels.trimmingCharacters(in: .whitespaces).isEmpty { return false }
        return !loading && (try? JiraRequiredField.encode(inputs, for: fields.additional)) != nil
    }

    func select(_ project: JiraScope?, in source: JiraTaskProvider) async {
        revision += 1
        let request = revision
        if self.project?.id != project?.id {
            parent = nil
            inputs.removeAll()
        }
        self.project = project
        type = nil
        types = []
        fields = nil
        errorText = nil
        loading = project != nil
        guard let project else { return }
        do {
            let choices = try await source.api.types(project: project.number)
            guard request == revision else { return }
            types = choices
            guard let choice = choices.first(where: { !$0.isSubtask && ($0.level ?? 0) == 0 }) ?? choices.first else {
                throw JiraFailure.access
            }
            await selectType(choice, in: source)
        } catch {
            guard request == revision else { return }
            loading = false
            errorText = TaskListModel.message(for: error)
        }
    }

    func selectType(_ type: JiraChoice, in source: JiraTaskProvider) async {
        guard let project else { return }
        revision += 1
        let request = revision
        self.type = type
        boardEstimates.removeAll()
        inputs.removeAll()
        fields = nil
        priorityID = nil
        person = nil
        errorText = nil
        loading = true
        do {
            let meta = try await source.api.createFields(project: project.number, type: type.id)
            guard request == revision else { return }
            if meta.permits("assignee") { person = JiraChoice(id: source.account.accountID, name: source.account.displayName) }
            boardEstimates = source.catalog.estimateFields.compactMap { field in
                guard meta.permits(field.id), meta.numberFields.contains(field.id),
                      !meta.requiredWithoutDefault.contains(field.id) else { return nil }
                return BoardEstimate(id: field.id, name: field.name, value: nil, isWritable: true)
            }
            fields = meta
            if !meta.unsupported.isEmpty { errorText = JiraFailure.required(meta.unsupported).message }
            else if !meta.permits("summary") { errorText = JiraFailure.access.message }
        } catch {
            guard request == revision else { return }
            errorText = TaskListModel.message(for: error)
        }
        loading = false
    }

    func configure(_ draft: inout TaskDraft) {
        draft.containerID = project?.id
        draft.issueTypeID = type?.id
        draft.creationFields = inputs
        draft.boardEstimates = boardEstimates.filter { $0.value != nil }
        draft.priority = nil
        draft.priorityID = priorityID
        if fields?.permits("assignee") == true { draft.assignees = person.map { [$0.id] } ?? [] }
        if fields?.permits("timetracking") == true { draft.estimateMinutes = estimate }
        if fields?.permits("parent") == true { draft.parentKey = parent }
        if fields?.permits("labels") == true {
            draft.labels = labels.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
    }
}

struct JiraCreationFields: View {
    let source: JiraTaskProvider
    let destination: NewTaskDestination?
    @Bindable var form: JiraCreationModel

    var body: some View {
        Section {
            Picker("Projekt", selection: Binding(
                get: { form.project },
                set: { choice in Task { await form.select(choice, in: source) } }
            )) {
                Text("Auswählen").tag(JiraScope?.none)
                ForEach(source.catalog.projects) { project in
                    Text(verbatim: project.title).tag(Optional(project))
                }
            }
            if let project = form.project, !form.types.isEmpty {
                Picker("Vorgangstyp", selection: Binding(
                    get: { form.type },
                    set: { choice in if let choice { Task { await form.selectType(choice, in: source) } } }
                )) {
                    ForEach(form.types) { type in Text(verbatim: type.name).tag(Optional(type)) }
                }
                if let meta = form.fields {
                    if meta.permits("assignee") {
                        JiraAssigneeRow(source: source, project: project, person: $form.person, required: meta.required["assignee"] != nil)
                    }
                    if meta.permits("priority") {
                        JiraPriorityRow(choices: meta.choices(defaults: source.catalog.priorities),
                                        selection: $form.priorityID, empty: String(localized: "Standard"))
                    }
                    if meta.permits("parent") { JiraParentRow(key: $form.parent) }
                    if meta.permits("labels") {
                        JiraLabelsRow(text: $form.labels)
                    }
                    if meta.permits("timetracking") { EstimateField(minutes: $form.estimate) }
                    JiraBoardEstimates(estimates: $form.boardEstimates)
                    JiraRequiredControls(fields: meta.additional, inputs: $form.inputs)
                }
            }
            if form.loading { ProgressView() }
            if let error = form.errorText {
                Text(error).foregroundStyle(.redText)
                Button("Erneut versuchen") { Task { await form.select(form.project, in: source) } }
                Link("In Jira öffnen", destination: source.account.site.url.appending(path: "secure/CreateIssue.jspa"))
            } else if source.catalog.projects.isEmpty {
                Text("In Jira sind keine Projekte sichtbar.").foregroundStyle(.secondaryText)
            }
        } header: {
            Text(verbatim: "Jira · \(source.account.site.name)")
        } footer: {
            if let fields = form.fields {
                let required = fields.requiredWithoutDefault.subtracting(["summary", "project", "issuetype"])
                    .compactMap { fields.required[$0] }.sorted()
                if !required.isEmpty { Text(JiraFailure.required(required).message).foregroundStyle(.secondaryText) }
            }
            if destination?.source == .jira && !source.catalog.projects.contains(where: { $0.id == destination?.reference.id }) {
                Text("Das Board oder der Filter entscheidet anhand seiner Regeln, ob der neue Vorgang dort erscheint.")
                    .foregroundStyle(.secondaryText)
            }
        }
        .task {
            guard form.project == nil else { return }
            let projects = source.catalog.projects
            let choice = projects.first { $0.id == destination?.reference.id } ?? (projects.count == 1 ? projects.first : nil)
            await form.select(choice, in: source)
        }
    }
}
