import SwiftUI
import TagwerkCore

struct JiraEditorFields: View {
    let source: JiraTaskProvider
    @Bindable var model: TaskEditorModel
    let calendar: Calendar

    private var person: Binding<JiraChoice?> {
        Binding(get: {
            guard let id = model.draft.assignees?.first else { return nil }
            return JiraChoice(id: id, name: model.draft.assigneeNames[id] ?? String(localized: "Jira-Konto"))
        }, set: { choice in
            model.draft.assignees = choice.map { [$0.id] } ?? []
            if let choice { model.draft.assigneeNames[choice.id] = choice.name }
        })
    }

    var body: some View {
        let record = source.record(for: model.original.id)
        LabeledContent("Projekt") {
            Text(verbatim: record?.project.title ?? model.original.container.name).foregroundStyle(.secondaryText)
        }
        if let type = record?.type {
            LabeledContent("Vorgangstyp") { Text(verbatim: type).foregroundStyle(.secondaryText) }
        }
        if let record, model.isVisible(.assignees) {
            JiraAssigneeRow(source: source, project: record.project, issue: record.key, person: person,
                            required: record.fields.required["assignee"] != nil)
        } else {
            LabeledContent("Zugewiesen an") {
                let cached = source.offlineSince != nil && source.isListed(model.original)
                let fallback = cached ? String(localized: "Mir zugewiesen") : String(localized: "Niemand")
                Text(verbatim: person.wrappedValue?.name ?? fallback).foregroundStyle(.secondaryText)
            }
        }
        if model.isVisible(.parent) { JiraParentRow(key: $model.draft.parentKey) }
        else if let key = model.original.parentKey {
            LabeledContent("Übergeordneter Vorgang") { Text(verbatim: key).foregroundStyle(.secondaryText) }
        }
        if let record {
            let choices = record.fields.choices(defaults: source.catalog.priorities)
            if model.isVisible(.priority), !choices.isEmpty,
               model.original.priorityID == nil || choices.contains(where: { $0.id == model.original.priorityID }) {
                JiraPriorityRow(choices: choices, selection: Binding(
                    get: { model.draft.priorityID },
                    set: { id in
                        model.draft.priorityID = id
                        model.draft.priorityName = choices.first { $0.id == id }?.name
                    }), empty: String(localized: "Keine"), required: record.fields.required["priority"] != nil)
            } else if let priority = record.priority {
                LabeledContent("Priorität") { Text(verbatim: priority.name).foregroundStyle(.secondaryText) }
            }
        }
        JiraBoardEstimates(estimates: $model.draft.boardEstimates)
        if !model.isVisible(.labels), let labels = model.original.labels, !labels.isEmpty {
            LabeledContent("Labels") { Text(verbatim: labels.joined(separator: ", ")).foregroundStyle(.secondaryText) }
        }
        if !model.isVisible(.due), let due = model.original.due {
            LabeledContent("Fällig") {
                Text(verbatim: DateText.numericDate(PlanDay(year: due.year, month: due.month, day: due.day), calendar: calendar))
                    .foregroundStyle(.secondaryText)
            }
        }
        if !model.isVisible(.estimate), let minutes = model.original.estimateMinutes {
            LabeledContent("Geschätzt") { Text(verbatim: EstimateHours.text(minutes: minutes) + " h").foregroundStyle(.secondaryText) }
        }
        if !model.isVisible(.notes), let notes = model.original.notes, !notes.isEmpty {
            Text(verbatim: notes).textSelection(.enabled)
        }
        if record?.richText == true {
            Text("Die formatierte Beschreibung kannst du in Jira bearbeiten.").font(.footnote).foregroundStyle(.secondaryText)
        }
        if !source.account.site.canWrite {
            Text("Jira ist nur zum Lesen verbunden. Du kannst Vorgänge auf diesem Gerät planen.")
                .font(.footnote).foregroundStyle(.secondaryText)
        } else if record?.permissions?.contains("EDIT_ISSUES") == false {
            Text("Du kannst die Felder dieses Vorgangs in Jira nur lesen.").font(.footnote).foregroundStyle(.secondaryText)
        }
    }
}

struct JiraWorkflowSection: View {
    let source: JiraTaskProvider
    @Bindable var model: TaskEditorModel

    var body: some View {
        if let current = model.original.statuses.first?.current {
            let record = source.record(for: model.original.id)
            let permitted = record?.permissions?.contains("TRANSITION_ISSUES") == true
            let steps = record?.transitions.filter(\.supportsEditor) ?? []
            Section {
                if permitted && !steps.isEmpty {
                    Picker("Status", selection: Binding(
                        get: { model.jiraAction?.id },
                        set: { id in model.chooseJiraAction(steps.first { $0.id == id }) }
                    )) {
                        Text(verbatim: current).tag(String?.none)
                        ForEach(steps) { step in
                            let label = step.label == current ? "\(step.name) · \(current)" : step.label
                            Text(verbatim: label).tag(Optional(step.id))
                        }
                    }
                    .accessibilityIdentifier("jira.workflow")
                    if let step = model.jiraAction {
                        JiraRequiredControls(fields: step.controls, inputs: $model.jiraInputs)
                    }
                } else {
                    LabeledContent("Status") { Text(verbatim: current) }
                }
            } footer: {
                let external = record?.transitions.filter { !$0.supportsEditor }.map(\.label) ?? []
                if source.account.site.canWrite && record?.permissions?.contains("TRANSITION_ISSUES") == false {
                    Text("Dir fehlt die Berechtigung für Statuswechsel in diesem Projekt.").foregroundStyle(.secondaryText)
                } else if !external.isEmpty {
                    Text("Weitere Angaben in Jira erforderlich für \(external.joined(separator: ", ")).").foregroundStyle(.secondaryText)
                } else if steps.isEmpty && permitted {
                    Text(JiraFailure.noTransition.message).foregroundStyle(.secondaryText)
                }
            }
        }
    }
}
