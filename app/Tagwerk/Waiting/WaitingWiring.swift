import Foundation
import TagwerkCore

/// Connects the waiting marks to the life cycle of the task list: completing, reopening, deleting, handing over and a complete load
/// of a source. `AppEnvironment` uses it as it is, and the tests use the same function, so they test the wiring that ships.
enum WaitingWiring {
    /// Call after the other hooks of the task list are set: `onCompletionChanged` keeps the existing closure and runs it after the
    /// mark was dealt with, so a reopened task has its mark back before the plan reads it again.
    @MainActor
    static func connect(store: WaitingStore, taskList: TaskListModel, defaultDays: @escaping () -> Int = { 3 }) {
        taskList.waitingInputs = { [store] in store.marks() }
        store.onChange = { [weak taskList] in taskList?.refreshWaitingMarks() }

        let previous = taskList.onCompletionChanged
        taskList.onCompletionChanged = { id, isCompleted in
            if isCompleted { store.taskCompleted(id) } else { store.taskReopened(id) }
            await previous?(id, isCompleted)
        }
        taskList.onDeleted = { id in store.taskDeleted(id) }
        taskList.onUnlisted = { item, reason in store.taskUnlisted(item, reason: reason) }
        taskList.onSourceLoadedLive = { [weak taskList] source, items in
            store.reconcile(source: source, liveItems: items)
            if source == .github, let taskList {
                store.syncGitHubFollowUps(items, defaultDays: defaultDays(), people: taskList.blockerPeople(for:))
            }
        }
        taskList.refreshWaitingMarks()
    }
}
