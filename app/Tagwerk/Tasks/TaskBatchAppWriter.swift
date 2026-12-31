import Foundation
import GitHubKit
import RemindersKit
import SwiftData
import TagwerkCore

extension AppEnvironment {
    /// Meeting and playbook integration
    ///
    /// - Build the preview from each step's draft. Resolve relative dates and show the exact
    ///   destination, notes and checklist. Pass only explicitly approved steps. Keep meeting
    ///   identifiers, participants and template metadata out of the draft.
    /// - Use a stable batch ID for this confirmation and a stable ID for each selected step.
    ///   Store the record in the feature's private journal. Repeated starts return that record.
    /// - Stage meeting completion and links by step ID in stageLocal, without saving the context.
    ///   This hook runs only when creating local tasks. With no local tasks the caller owns
    ///   its separate, idempotent completion. An external retry never repeats local work.
    /// - Display progress.active and the saved outcomes. Resume only explicitly selected
    ///   pendingIDs or retryableIDs. Reconcile unconfirmed writes and Jira receipts separately.
    ///   A checkpoint error carries the latest result. Never restart it under a new ID.
    /// - Playbooks can preview localUndoCandidates after a fresh read. Revalidate all links
    ///   and versions before a later undo transaction. This API never deletes tasks.
    func createConfirmedTasks(_ batch: ConfirmedTaskBatch, request: ConfirmedTaskBatchService.Request = .start,
                              journal: any TaskBatchJournal, stageLocal: TaskBatchAppWriter.StageLocal? = nil,
                              progress: (ConfirmedTaskBatchService.Progress) -> Void = { _ in }) async throws -> TaskBatchRecord {
        let writer = TaskBatchAppWriter(
            model: taskList, container: modelContainer,
            remoteAllowed: { source in
                guard self.modules.isEnabled(.remote) else { return false }
                switch source {
                case .github: return self.taskList.provider(for: .github) === self.gitHub
                case .jira: return self.activeJiraInboxSource != nil
                case .local, .reminders: return false
                }
            },
            reminderAllowed: { id in
                self.taskList.provider(for: .reminders) === self.remindersProvider
                    && self.reminderStore.accessState == .fullAccess && id != self.settings.shoppingListID
                    && (self.settings.selectedReminderListIDs?.contains(id) ?? true)
                    && self.reminderStore.lists().contains { $0.id == id && $0.isWritable }
            },
            stageLocal: stageLocal
        )
        return try await taskList.confirmedBatches.run(batch, request: request, journal: journal, writer: writer,
                                                     calendar: taskList.calendar, progress: progress)
    }
}

@MainActor
struct TaskBatchAppWriter: TaskBatchWriter {
    typealias StageLocal = @MainActor (ModelContext, [UUID: TaskID]) throws -> Void

    let model: TaskListModel
    let container: ModelContainer
    let remoteAllowed: (TaskSource) -> Bool
    let reminderAllowed: (String) -> Bool
    var stageLocal: StageLocal?

    private func authorizedProvider(for step: Step) throws -> any TaskProvider {
        let source = step.target.source
        guard let provider = model.provider(for: source), NewTaskSheet.availableTargets(in: model).contains(source),
              provider.offlineSince == nil, !source.isRemote || remoteAllowed(source) else { throw TaskWriteError.accessDenied }
        switch step.target {
        case .local:
            guard provider is LocalTaskProvider else { throw TaskWriteError.accessDenied }
        case .reminders(let list):
            guard provider is RemindersTaskProvider, reminderAllowed(list) else { throw TaskWriteError.accessDenied }
        case .github(let login, _, _):
            guard let github = provider as? GitHubTaskProvider, github.login == login else { throw TaskWriteError.accessDenied }
        case .jira(let account, let project, _, _, _, _):
            guard let jira = provider as? JiraTaskProvider, jira.api.session.active, jira.account.site.canWrite,
                  jira.account.accountID == account, jira.catalog.projects.contains(where: { $0.id == project })
            else { throw TaskWriteError.accessDenied }
        }
        return provider
    }

    func validate(_ step: Step) async throws {
        let provider = try authorizedProvider(for: step)
        switch step.target {
        case .local, .reminders: return
        case .github(_, let repository, let projects):
            guard let github = provider as? GitHubTaskProvider,
                  let catalog = await github.catalog(maxAge: AppEnvironment.catalogMaxAge),
                  catalog.repositories.contains(repository) else { throw TaskWriteError.accessDenied }
            for id in projects {
                guard let project = catalog.projects.first(where: { $0.id == id }), project.canWrite,
                      step.due == nil || project.field(named: GitHubMapping.dueField) != nil,
                      step.estimateMinutes == nil || GitHubMapping.estimateFieldName(in: project) != nil
                else { throw TaskWriteError.accessDenied }
                if let priority = step.priority, GitHubMapping.priorityOption(priority, in: project) == nil {
                    throw TaskWriteError.accessDenied
                }
            }
        case .jira(_, let projectID, let typeID, _, _, _):
            guard let jira = provider as? JiraTaskProvider,
                  let project = jira.catalog.projects.first(where: { $0.id == projectID }),
                  let type = try await jira.api.types(project: project.number).first(where: { $0.id == typeID })
            else { throw TaskWriteError.accessDenied }
            let fields = try await jira.api.createFields(project: project.number, type: type.id)
            _ = try JiraWrite.create(step.draft, project: project, type: type, meta: fields, account: jira.account,
                                     priorities: jira.catalog.priorities, boardFields: jira.catalog.estimateFields)
        }
        guard try authorizedProvider(for: step) === provider else { throw TaskWriteError.accessDenied }
    }

    func createLocal(_ steps: [Step]) async throws -> [TaskItem] {
        // LocalTaskProvider.create saves every individual task. Stage the same single-task
        // fields in a separate context and use the provider's projection before committing.
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let reader = LocalTaskProvider(context: context, calendar: model.calendar)
        var items: [TaskItem] = []
        var ids: [UUID: TaskID] = [:]
        do {
            for step in steps {
                guard step.target == .local else { throw TaskWriteError.accessDenied }
                _ = try authorizedProvider(for: step)
                let draft = step.draft
                let task = LocalTask(title: draft.title, createdAt: model.now())
                task.notes = draft.notes
                task.due = draft.due
                task.priority = draft.priority
                task.estimateMinutes = draft.estimateMinutes
                context.insert(task)
                let id = TaskID(source: .local, rawValue: task.id.uuidString)
                if let load = step.load {
                    context.insert(TaskLoadRecord(taskKey: id.key, level: load, source: .manual, updatedAt: model.now()))
                }
                guard let item = try await reader.task(id: id) else { throw TaskWriteError.notFound }
                items.append(item)
                ids[step.id] = id
            }
            try Task.checkCancellation()
            try stageLocal?(context, ids)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        model.didCreateLocalBatch(items)
        return items
    }

    func createExternal(_ step: Step) async -> TaskBatchRecord.Outcome {
        let source = step.target.source
        guard source != .local, !Task.isCancelled, (try? authorizedProvider(for: step)) != nil else {
            return .notCreated(.unavailable)
        }
        let draft = step.draft
        do {
            let item = try await model.createReturning(draft, in: source)
            guard item.id.source == source, !item.id.rawValue.isEmpty else { return .unconfirmed }
            var warnings = Set<TaskBatchRecord.Warning>()
            if let level = step.load, !saveLoad(level, for: item.id) { warnings.insert(.loadNotSaved) }
            if source == .reminders, let minutes = draft.estimateMinutes,
               SwiftDataEstimateStore(context: ModelContext(container)).minutes(for: item.id.rawValue) != minutes {
                warnings.insert(.fieldsNotConfirmed)
            }
            if item.container.id != draft.containerID || item.title != draft.title || item.notes != draft.notes
                || (draft.due != nil && item.due != draft.due)
                || (draft.priority != nil && item.priority != draft.priority)
                || (draft.priorityID != nil && item.priorityID != draft.priorityID)
                || (draft.estimateMinutes != nil && item.estimateMinutes != draft.estimateMinutes)
                || !Set(draft.subContainerIDs).isSubset(of: Set(item.subContainers.map(\.id))) {
                warnings.insert(.fieldsNotConfirmed)
            }
            return .created(id: item.id, version: item.version, warnings: warnings)
        } catch JiraFailure.created(let key) where source == .jira {
            return .jiraCreated(key: key)
        } catch TaskWriteError.accessDenied where source == .reminders {
            return .notCreated(.rejected)
        } catch TaskWriteError.offline where source == .jira {
            return .notCreated(.unavailable)
        } catch TaskWriteError.signedOut where source == .jira {
            return .notCreated(.unavailable)
        } catch TaskWriteError.notFound where source == .jira {
            // The Jira provider wraps every failed read after a successful POST in .created.
            return .notCreated(.rejected)
        } catch {
            // GitHub may fail while placing or reloading an existing issue. Even cancellation
            // and access errors after dispatch are insufficient evidence of non-creation.
            return .unconfirmed
        }
    }

    private func saveLoad(_ level: CognitiveLoad, for id: TaskID) -> Bool {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let store = TaskLoadStore(context: context)
        store.setManual(level, for: id, at: model.now())
        // The store deliberately absorbs save errors. Check for pending changes before
        // reporting success and keep an accepted external task out of the retry set.
        guard !context.hasChanges, let saved = TaskLoadStore(context: ModelContext(container)).stored(for: id) else {
            return false
        }
        return saved.source == .manual && saved.level == level
    }
}
