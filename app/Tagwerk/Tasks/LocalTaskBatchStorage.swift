import Foundation
import RemindersKit
import SwiftData
import TagwerkCore

/// Every check uses a fresh context. Never save or roll back unrelated work on the main context.
@MainActor
struct LocalTaskBatchStorage: TaskBatchLocalStorage {
    let model: TaskListModel
    let container: ModelContainer
    let calendarStore: any CalendarStore

    private struct Rows {
        let task: LocalTask
        let load: TaskLoadRecord?
        let activity: TaskActivityRecord?
    }

    private func reader() throws -> ModelContext {
        guard model.provider(for: .local) is LocalTaskProvider else { throw TaskWriteError.accessDenied }
        guard !container.mainContext.hasChanges else { throw TaskBatchError.pendingChanges }
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }

    private func task(_ reservation: TaskBatchRecord.Reservation, in context: ModelContext) throws -> LocalTask? {
        let id = reservation.id
        let rows = try context.fetch(FetchDescriptor<LocalTask>(predicate: #Predicate { $0.id == id }))
        guard rows.count <= 1, rows.first.map({ $0.createdAt == reservation.date }) ?? true else {
            throw TaskBatchError.mismatchedRecord
        }
        return rows.first
    }

    func present(in record: TaskBatchRecord) throws -> Set<UUID> {
        let context = try reader()
        var ids = Set<UUID>()
        for (step, reservation) in record.reservations {
            if try task(reservation, in: context) != nil { ids.insert(step) }
        }
        return ids
    }

    func undoable(in record: TaskBatchRecord) throws -> [UUID] {
        let context = try reader()
        let referenced = try referencedKeys(in: context)
        return try record.batch.steps.compactMap { step in
            try unchanged(step, record: record, context: context, referenced: referenced) == nil ? nil : step.id
        }
    }

    func remove(_ stepIDs: [UUID], from record: TaskBatchRecord) throws {
        let context = try reader()
        let selected = Set(stepIDs)
        guard !selected.isEmpty, selected.count == stepIDs.count else { throw TaskBatchError.staleUndo }
        let referenced = try referencedKeys(in: context)
        var rows: [Rows] = []
        var ids = Set<TaskID>()
        for step in record.batch.steps where selected.contains(step.id) {
            guard let match = try unchanged(step, record: record, context: context, referenced: referenced) else {
                throw TaskBatchError.staleUndo
            }
            rows.append(match)
            ids.insert(TaskID(source: .local, rawValue: match.task.id.uuidString))
        }
        guard ids.count == selected.count else { throw TaskBatchError.staleUndo }
        do {
            for row in rows {
                if let load = row.load { context.delete(load) }
                if let activity = row.activity { context.delete(activity) }
                context.delete(row.task)
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        TaskBatchAppWriter.publishCommit(in: container)
        model.didUndoLocalBatch(ids)
    }

    private func unchanged(_ step: ConfirmedTaskBatch.Step, record: TaskBatchRecord, context: ModelContext,
                           referenced: Set<String>) throws -> Rows? {
        guard step.target == .local, let reservation = record.reservations[step.id],
              case .created(let id, let version, _) = record.outcomes[step.id],
              id == reservation.taskID, !model.pendingCompletions.contains(id), !referenced.contains(id.key),
              let task = try task(reservation, in: context), String(task.revision) == version,
              !task.isCompleted, task.completedAt == nil, task.recurrenceData == nil,
              task.title == step.title, task.notes == step.draft.notes, task.due == step.due,
              task.priorityRaw == step.priority?.rawValue, task.estimateMinutes == step.estimateMinutes
        else { return nil }

        let key = id.key
        let loads = try context.fetch(FetchDescriptor<TaskLoadRecord>(predicate: #Predicate { $0.taskKey == key }))
        if let level = step.load {
            guard loads.count == 1, let rating = loads.first, rating.levelRaw == level.rawValue,
                  rating.sourceRaw == CognitiveLoadSource.manual.rawValue, rating.updatedAt == reservation.date else { return nil }
        } else if !loads.isEmpty { return nil }

        let log = try context.fetch(FetchDescriptor<TaskActivityRecord>(predicate: #Predicate { $0.taskKey == key }))
        guard log.count <= 1, log.allSatisfy({ $0.kindRaw == TaskActivityKind.created.rawValue && $0.title == step.title }),
              try !hasLinks(id, in: context) else { return nil }
        return Rows(task: task, load: loads.first, activity: log.first)
    }

    /// A retained time block has only a URL once waiting releases the day assignment.
    /// Search across calendars so switching the plan calendar cannot hide an existing block.
    private func calendarKeys(in context: ModelContext) throws -> Set<String> {
        guard calendarStore.calendarAccessState == .fullAccess else {
            // A device without a configured plan calendar can use local tasks without calendar access.
            guard try context.fetch(FetchDescriptor<AppSettings>()).allSatisfy({ $0.planCalendarID == nil }) else {
                throw TaskBatchError.staleUndo
            }
            return []
        }
        let interval = DateInterval(start: model.now(), duration: BlockPlanner.lookahead)
        let events = calendarStore.events(in: interval, calendarIDs: nil)
        guard calendarStore.calendarAccessState == .fullAccess else { throw TaskBatchError.staleUndo }
        return Set(events.compactMap { event in
            guard !event.isCancelled, let id = event.url.flatMap(TaskLinkURL.parse), id.source == .local else { return nil }
            return id.key
        })
    }

    /// Rebuild the set from committed payloads for both preview and removal. A disabled
    /// or locked module still owns its links. Never pass private data or decoding errors to the UI.
    private func referencedKeys(in context: ModelContext) throws -> Set<String> {
        var keys = try calendarKeys(in: context)
        let decoder = JSONDecoder()
        for row in try context.fetch(FetchDescriptor<AppliedDayPlanRecord>()) {
            let plan = try decoder.decode(AppliedDayPlan.self, from: row.payload)
            keys.formUnion(plan.blocks.map(\.taskKey))
            keys.formUnion(plan.previousAssignments.map(\.taskKey))
        }
        for row in try context.fetch(FetchDescriptor<PlanSuggestionRecord>()) {
            let batch = try decoder.decode(SuggestionBatch.self, from: row.payload)
            keys.formUnion(batch.suggestions.map(\.taskKey))
            keys.formUnion(batch.unscheduled.map(\.taskKey))
            keys.formUnion(batch.revisionUndo?.map(\.taskKey) ?? [])
            keys.formUnion(batch.estimates.keys)
            keys.formUnion(batch.waitingKeys ?? [])
        }
        do {
            for row in try context.fetch(FetchDescriptor<DecisionRecord>()) {
                if let id = try row.linkedLocalTaskID() {
                    keys.insert(TaskID(source: .local, rawValue: id.uuidString).key)
                }
            }
            for row in try context.fetch(FetchDescriptor<StudyGoalRecord>()) {
                for id in try StudyGoalBackup(row).linkedLocalTaskIDs() {
                    keys.insert(TaskID(source: .local, rawValue: id.uuidString).key)
                }
            }
        } catch {
            throw TaskBatchError.staleUndo
        }
        return keys
    }

    /// Planning, waiting, focus and reminder edits do not increment the local task revision.
    /// Keep a referenced task intact instead of cascading a deletion into another feature.
    private func hasLinks(_ id: TaskID, in context: ModelContext) throws -> Bool {
        let key = id.key
        let reminderKey = ReminderOverride.key(task: id)
        func exists<T: PersistentModel>(_ type: T.Type, _ predicate: Predicate<T>) throws -> Bool {
            var query = FetchDescriptor<T>(predicate: predicate)
            query.fetchLimit = 1
            return try !context.fetch(query).isEmpty
        }
        if try exists(DayAssignment.self, #Predicate { $0.taskKey == key })
            || exists(EventTaskLink.self, #Predicate { $0.taskKey == key })
            || exists(WaitingMark.self, #Predicate { $0.taskKey == key })
            || exists(ReminderOverrideRecord.self, #Predicate { $0.itemKey == reminderKey })
            || exists(DeadlineEventLink.self, #Predicate { $0.deadlineKey == reminderKey }) { return true }
        if try exists(FocusMarkRecord.self, #Predicate { $0.taskKey == key })
            || exists(FocusSessionRecord.self, #Predicate { $0.taskKey == key })
            || exists(EffortSampleRecord.self, #Predicate { $0.taskKey == key })
            || exists(FriendRecord.self, #Predicate { $0.taskKey == key })
            || exists(FinanceRecurringRecord.self, #Predicate { $0.cancelTaskKey == key })
            || exists(AppSettings.self, #Predicate { $0.financeBalanceTaskKey == key }) { return true }
        guard let taskID = UUID(uuidString: id.rawValue) else { return true }
        return try exists(LocalOccurrenceCompletion.self, #Predicate { $0.taskID == taskID })
            || exists(RecurringEffortValue.self, #Predicate { $0.reminderID == key })
            || exists(RecurringEffortOverride.self, #Predicate { $0.reminderID == key })
            || exists(RecurringOccurrenceDone.self, #Predicate { $0.reminderID == key })
    }
}
