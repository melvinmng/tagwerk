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
    ///   Retain the ID in the owning feature. The device journal stores the exact approval.
    ///   After relaunch use restoreTaskBatch and explicitly select steps for resumeTaskBatch.
    /// - Stage meeting completion and links by step ID in stageLocal, without saving the context.
    ///   This hook runs only when creating local tasks. With no local tasks the caller owns
    ///   its separate, idempotent completion. An external retry never repeats local work.
    /// - Display progress.active and the saved outcomes. Resume only explicitly selected
    ///   pendingIDs or retryableIDs. Reconcile unconfirmed writes and Jira receipts separately.
    ///   A checkpoint error carries the latest result. Never restart it under a new ID.
    /// - Use previewTaskBatchUndo and show its local selection. Only after the user confirms
    ///   that exact list, call undoConfirmedTasks. No external item is ever removed.
    func createConfirmedTasks(_ batch: ConfirmedTaskBatch, request: ConfirmedTaskBatchService.Request = .start,
                              journal: any TaskBatchJournal = DeviceTaskBatchJournal(),
                              stageLocal: TaskBatchAppWriter.StageLocal? = nil,
                              progress: (ConfirmedTaskBatchService.Progress) -> Void = { _ in }) async throws -> TaskBatchRecord {
        let writer = batchWriter(stageLocal: stageLocal)
        return try await taskList.confirmedBatches.run(batch, request: request, journal: journal, writer: writer,
                                                     calendar: taskList.calendar, progress: progress)
    }

    private func batchWriter(stageLocal: TaskBatchAppWriter.StageLocal? = nil) -> TaskBatchAppWriter {
        TaskBatchAppWriter(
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
    }

    private var batchStorage: LocalTaskBatchStorage {
        LocalTaskBatchStorage(model: taskList, container: modelContainer, calendarStore: planning.calendarStore)
    }

    /// Opening a meeting or playbook after relaunch is read-only for task sources.
    func restoreTaskBatch(_ id: UUID, journal: any TaskBatchJournal = DeviceTaskBatchJournal()) throws -> TaskBatchRecord {
        try taskList.confirmedBatches.restore(id, journal: journal, local: batchStorage)
    }

    func resumeTaskBatch(_ id: UUID, confirmedSteps: Set<UUID>,
                         journal: any TaskBatchJournal = DeviceTaskBatchJournal(), stageLocal: TaskBatchAppWriter.StageLocal? = nil,
                         progress: (ConfirmedTaskBatchService.Progress) -> Void = { _ in }) async throws -> TaskBatchRecord {
        let saved = try restoreTaskBatch(id, journal: journal)
        return try await createConfirmedTasks(saved.batch, request: .resume(confirmedSteps), journal: journal,
                                              stageLocal: stageLocal, progress: progress)
    }

    func previewTaskBatchUndo(_ id: UUID) throws -> TaskBatchUndoPreview {
        try taskList.confirmedBatches.previewUndo(id, journal: DeviceTaskBatchJournal(), local: batchStorage)
    }

    func undoConfirmedTasks(_ preview: TaskBatchUndoPreview) throws -> TaskBatchRecord {
        try taskList.confirmedBatches.undoConfirmed(preview, journal: DeviceTaskBatchJournal(), local: batchStorage)
    }

    /// Read-only UI gate. Validation and dispatch both repeat the same account checks.
    func canUseTaskBatchTarget(_ step: ConfirmedTaskBatch.Step) -> Bool {
        (try? batchWriter().authorizedProvider(for: step)) != nil
    }

    /// Have the user refresh the original source, check the exact destination, title and
    /// contents (including the Jira key if known), and explicitly select the existing task.
    /// Missing, ambiguous or hidden results stay unresolved. Never infer absence from a list.
    /// This action records only a receipt. It cannot change the matched item or its rating.
    func confirmTaskBatchMatch(_ item: TaskItem, stepID: UUID, in batchID: UUID,
                               journal: any TaskBatchJournal = DeviceTaskBatchJournal()) throws -> TaskBatchRecord {
        let saved = try restoreTaskBatch(batchID, journal: journal)
        guard let step = saved.batch.steps.first(where: { $0.id == stepID }), step.target != .local,
              taskList.sourceStates[item.id.source] == .loaded, taskList.items.contains(item) else {
            throw TaskBatchError.invalidMatch
        }
        _ = try batchWriter().authorizedProvider(for: step)
        return try taskList.confirmedBatches.confirmMatch(item, stepID: stepID, in: batchID, journal: journal)
    }
}

@MainActor
struct TaskBatchAppWriter: TaskBatchWriter {
    // Writers use short-lived contexts. Publish after the commit and before yielding the main actor.
    static let didCommit = Notification.Name("Tagwerk.TaskBatch.didCommit")

    static func publishCommit(in container: ModelContainer) {
        NotificationCenter.default.post(name: didCommit, object: container.mainContext)
    }

    typealias StageLocal = @MainActor (ModelContext, [UUID: TaskID]) throws -> Void

    let model: TaskListModel
    let container: ModelContainer
    let remoteAllowed: (TaskSource) -> Bool
    let reminderAllowed: (String) -> Bool
    var stageLocal: StageLocal?

    fileprivate func authorizedProvider(for step: Step) throws -> any TaskProvider {
        let source = step.target.source
        guard step.hasAccountBinding, let provider = model.provider(for: source),
              NewTaskSheet.availableTargets(in: model).contains(source),
              provider.offlineSince == nil, !source.isRemote || remoteAllowed(source) else { throw TaskWriteError.accessDenied }
        switch step.target {
        case .local:
            guard provider is LocalTaskProvider else { throw TaskWriteError.accessDenied }
        case .reminders(let list):
            guard let reminders = provider as? RemindersTaskProvider, reminderAllowed(list),
                  reminders.sourceID(forList: list) == step.sourceAccountID
            else { throw TaskWriteError.accessDenied }
        case .github(let login, _, _):
            guard let github = provider as? GitHubTaskProvider, github.login == login,
                  github.viewerID == step.sourceAccountID
            else { throw TaskWriteError.accessDenied }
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

    func createLocal(_ steps: [Step], reservations: [UUID: TaskBatchRecord.Reservation]) async throws -> [TaskItem] {
        // LocalTaskProvider.create saves every individual task. Stage the same single-task
        // fields in a separate context and use the provider's projection before committing.
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let reader = LocalTaskProvider(context: context, calendar: model.calendar)
        var items: [TaskItem] = []
        var ids: [UUID: TaskID] = [:]
        do {
            for step in steps {
                guard step.target == .local, let reservation = reservations[step.id],
                      try await reader.task(id: reservation.taskID) == nil else { throw TaskWriteError.accessDenied }
                _ = try authorizedProvider(for: step)
                let draft = step.draft
                let task = LocalTask(id: reservation.id, title: draft.title, createdAt: reservation.date)
                task.notes = draft.notes
                task.due = draft.due
                task.priority = draft.priority
                task.estimateMinutes = draft.estimateMinutes
                context.insert(task)
                let id = TaskID(source: .local, rawValue: task.id.uuidString)
                if let load = step.load {
                    context.insert(TaskLoadRecord(taskKey: id.key, level: load, source: .manual, updatedAt: reservation.date))
                }
                guard let item = try await reader.task(id: id) else { throw TaskWriteError.notFound }
                context.insert(TaskActivityRecord(TaskActivityRules.created(item, at: reservation.date)))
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
        Self.publishCommit(in: container)
        model.didCreateLocalBatch(items)
        return items
    }

    func createExternal(_ step: Step) async -> TaskBatchRecord.Outcome {
        let source = step.target.source
        guard source != .local, !Task.isCancelled, let provider = try? authorizedProvider(for: step) else {
            return .notCreated(.unavailable)
        }
        let draft = step.draft
        // Metadata reads can be POSTs themselves. Only a mutation handed to the transport
        // makes a timeout ambiguous. Keep the flag set through placement and readback.
        var dispatched = false
        let beforeWrite: @MainActor @Sendable () throws -> Void = {
            try Task.checkCancellation()
            guard try authorizedProvider(for: step) === provider else { throw TaskWriteError.accessDenied }
            dispatched = true
        }
        do {
            let item: TaskItem
            switch provider {
            case let github as GitHubTaskProvider:
                item = try await github.create(draft, beforeWrite: beforeWrite)
            case let jira as JiraTaskProvider:
                item = try await jira.create(draft, beforeWrite: beforeWrite)
            default:
                guard source == .reminders else { return .notCreated(.unavailable) }
                item = try await provider.create(draft)
            }
            guard item.id.source == source, !item.id.rawValue.isEmpty else { return .unconfirmed }
            await model.didCreateTask(item, provider: provider)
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
        } catch where source.isRemote && !dispatched {
            return .notCreated(.unavailable)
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
        Self.publishCommit(in: container)
        return saved.source == .manual && saved.level == level
    }
}
