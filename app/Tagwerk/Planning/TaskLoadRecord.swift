import Foundation
import SwiftData
import TagwerkCore

/// Local rating of the mental demand of a task, keyed like `DayAssignment` (`TaskID.key`) and never written to the source
/// (day planner design §4.3). Only manual ratings and AI estimates are stored; a value derived from a list default is computed
/// at run time. Schema rule: later attributes must be optional or have a default value.
@Model
final class TaskLoadRecord {
    @Attribute(.unique) var taskKey: String
    /// `CognitiveLoad.rawValue`.
    var levelRaw: String
    /// `CognitiveLoadSource.rawValue`: "manual" or "ai".
    var sourceRaw: String
    var updatedAt: Date

    init(taskKey: String, level: CognitiveLoad, source: CognitiveLoadSource, updatedAt: Date = .now) {
        self.taskKey = taskKey
        self.levelRaw = level.rawValue
        self.sourceRaw = source.rawValue
        self.updatedAt = updatedAt
    }
}
