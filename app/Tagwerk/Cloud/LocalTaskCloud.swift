import Foundation
import TagwerkCore

/// A task deletion and a new link on the other device form one choice. Neither the
/// device journal nor any private labels are needed to identify the affected rows.
enum LocalTaskCloud {
    static func linkedConflicts(local: CloudRows, remote: CloudRows, baseline: CloudRows?) throws -> Set<String> {
        guard let baseline else { return [] }
        let taskPrefix = LocalTaskBackup.modelName + "/"
        let goalPrefix = StudyGoalBackup.modelName + "/"
        var conflicts = Set<String>()
        let decoder = JSONDecoder()

        func checkDeletions(surviving: CloudRows, other: CloudRows) throws {
            let removed = Set(baseline.keys.filter { key in
                key.hasPrefix(taskPrefix) && surviving[key] != nil && other[key] == nil
            })
            guard !removed.isEmpty else { return }

            var taskKeys = Set<String>()
            for (key, data) in surviving where key.hasPrefix(goalPrefix) || key.hasPrefix(DecisionCloud.prefix) {
                // An unchanged peer must accept an already resolved deletion and unlink.
                guard other[key] != data, CloudSnapshot.digest(data) != baseline[key] else { continue }
                let ids: Set<UUID>
                if key.hasPrefix(goalPrefix) {
                    guard let id = UUID(uuidString: String(key.dropFirst(goalPrefix.count))) else { throw CloudFailure.invalidData }
                    ids = try StudyGoalBackup(id: id, payload: data).linkedLocalTaskIDs()
                } else {
                    let decision = try decoder.decode(DecisionBackup.self, from: data).validated()
                    guard let id = decision.links.localTaskID else { continue }
                    ids = [id]
                }
                for id in ids {
                    let task = taskPrefix + id.uuidString
                    guard removed.contains(task) else { continue }
                    conflicts.insert(task)
                    conflicts.insert(key)
                    taskKeys.insert(TaskID(source: .local, rawValue: id.uuidString).key)
                }
            }

            // Batch undo also removes the rating and creation entry. Keep them with the
            // surviving task when that side wins, even if they still match the baseline.
            guard !taskKeys.isEmpty else { return }
            for taskKey in taskKeys {
                let key = TaskLoadBackup.modelName + "/" + taskKey
                if surviving[key] != other[key] { conflicts.insert(key) }
            }
            let activityPrefix = TaskActivityBackup.modelName + "/"
            for (key, data) in surviving where key.hasPrefix(activityPrefix) && other[key] == nil {
                let activity = try decoder.decode(TaskActivityBackup.self, from: data)
                if taskKeys.contains(activity.taskKey), activity.kindRaw == TaskActivityKind.created.rawValue {
                    conflicts.insert(key)
                }
            }
        }

        try checkDeletions(surviving: local, other: remote)
        try checkDeletions(surviving: remote, other: local)
        return conflicts
    }
}
