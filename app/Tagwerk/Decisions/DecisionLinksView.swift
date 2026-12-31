import GitHubKit
import RemindersKit
import SwiftData
import SwiftUI
import TagwerkCore
import TagwerkFinance

/// Resolve names only from the current local sources. Never retain titles in a draft or card.
@MainActor
private struct DecisionLinkChoices {
    let environment: AppEnvironment

    var projects: [(id: DecisionLinks.Project, title: String)] {
        let settings = environment.settings
        var rows: [(id: DecisionLinks.Project, title: String)] = [(.local, LocalTaskProvider.container.name)]
        if environment.reminderStore.accessState == .fullAccess {
            for list in environment.reminderStore.lists() where list.id != settings.shoppingListID
                && (settings.selectedReminderListIDs?.contains(list.id) ?? true) {
                rows.append((.remindersList(list.id), list.title))
            }
        }
        if environment.modules.isEnabled(.remote), environment.isGitHubActive,
           environment.taskList.sourceStates[.github] != .noAccess {
            for project in environment.gitHub.projects where settings.selectedProjectIDs?.contains(project.id) ?? true {
                rows.append((.gitHubProject(project.id), project.title))
            }
        }
        return rows
    }

    var tasks: [LocalTask] {
        let descriptor = FetchDescriptor<LocalTask>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        return (try? environment.modelContainer.mainContext.fetch(descriptor)) ?? []
    }

    var allowsCalculations: Bool {
        environment.modules.isEnabled(.finance)
            && (!environment.settings.financeLockEnabled || environment.financeLock.isUnlocked)
    }

    var calculations: [(id: UUID, label: String)] {
        guard allowsCalculations else { return [] }
        return environment.financeStore.calculations().map {
            let date = $0.createdAt.formatted(date: .abbreviated, time: .standard)
            return ($0.id, $0.kind.title + " · " + date)
        }
    }
}

struct DecisionLinkFields: View {
    @Environment(AppEnvironment.self) private var environment
    @Binding var links: DecisionLinks

    var body: some View {
        let choices = DecisionLinkChoices(environment: environment)
        Section("Verknüpfungen (optional)") {
            DisclosureGroup("Projekt") {
                ForEach(choices.projects, id: \.id) { project in
                    selection(project.title, id: project.id, binding: $links.project)
                }
            }
            DisclosureGroup("Lokale Aufgabe") {
                let tasks = choices.tasks
                if tasks.isEmpty { Text("Keine lokalen Aufgaben") }
                ForEach(tasks, id: \.id) { task in
                    selection(task.title, id: task.id, binding: $links.localTaskID)
                }
            }
            if choices.allowsCalculations {
                DisclosureGroup("Finanzrechnung") {
                    let calculations = choices.calculations
                    if calculations.isEmpty { Text("Keine gespeicherten Rechnungen") }
                    ForEach(calculations, id: \.id) { calculation in
                        selection(calculation.label, id: calculation.id, binding: $links.calculationID)
                    }
                }
            } else if environment.modules.isEnabled(.finance) {
                Button("Für eine Verknüpfung Finanzen entsperren") {
                    Task { _ = await environment.financeLock.unlock() }
                }
                .accessibilityIdentifier("decision.unlockFinance")
            }
            if links != DecisionLinks() {
                DecisionLinkSummary(links: links)
                Button("Verknüpfungen entfernen") { links = DecisionLinks() }
            }
        }
    }

    private func selection<ID: Hashable>(_ title: String, id: ID, binding: Binding<ID?>) -> some View {
        FormSelectionButton(isSelected: binding.wrappedValue == id, action: {
            binding.wrappedValue = binding.wrappedValue == id ? nil : id
        }) {
            Text(verbatim: title).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct DecisionLinkSummary: View {
    @Environment(AppEnvironment.self) private var environment
    let links: DecisionLinks

    var body: some View {
        let choices = DecisionLinkChoices(environment: environment)
        let unavailable = String(localized: "Nicht verfügbar")
        if let project = links.project {
            let title = choices.projects.first { $0.id == project }?.title ?? unavailable
            Text("Projekt: \(title)")
        }
        if let id = links.localTaskID {
            let title = choices.tasks.first { $0.id == id }?.title ?? unavailable
            Text("Lokale Aufgabe: \(title)")
        }
        if let id = links.calculationID {
            let title = choices.calculations.first { $0.id == id }?.label ?? unavailable
            Text("Finanzrechnung: \(title)")
        }
    }
}
