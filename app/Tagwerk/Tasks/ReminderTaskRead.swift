import RemindersKit
import TagwerkCore

/// Resolve reminder fields from the current read. Other sources keep their own identity and data.
@MainActor
struct ReminderTaskRead {
    let store: any ReminderStore
    let settings: AppSettings

    /// A missing record in a supplied snapshot is authoritative. Only a separate live check reads by ID.
    func current(_ task: TaskItem, in records: [String: ReminderRecord]? = nil) -> TaskItem? {
        guard !task.isCompleted else { return nil }
        guard task.id.source == .reminders else { return task }
        let id = task.id.rawValue
        let record: ReminderRecord?
        if let records {
            record = records[id]
        } else {
            guard store.accessState == .fullAccess else { return nil }
            record = store.reminder(id: id)
        }
        guard store.accessState == .fullAccess, let record, record.id == id, !record.isCompleted,
              record.listID == task.container.id, record.listID != settings.shoppingListID,
              settings.selectedReminderListIDs?.contains(record.listID) != false else { return nil }
        let list = ListInfo(id: record.listID, title: task.container.name, colorHex: task.container.colorHex, kind: .other)
        var current = ReminderMapping.taskItem(record, list: list)
        current.estimateMinutes = task.estimateMinutes
        current.editableFields = task.editableFields
        return current
    }

    func openTasks(_ tasks: [TaskItem], in records: [String: ReminderRecord]) -> [TaskItem] {
        var seen = Set<TaskID>()
        return tasks.compactMap { task in
            guard !task.isCompleted, seen.insert(task.id).inserted else { return nil }
            return current(task, in: records)
        }
    }
}
