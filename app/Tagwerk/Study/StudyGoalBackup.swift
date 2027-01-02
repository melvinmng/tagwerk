import Foundation
import TagwerkCore

/// Preserve the original bytes during sync. Re-encoding on every read would change the baseline.
struct StudyGoalBackup: Codable, Equatable {
    static let modelName = "StudyGoalRecord"
    let id: UUID
    let payload: Data

    init(id: UUID, payload: Data) {
        self.id = id
        self.payload = payload
    }

    init(_ archive: StudyGoalArchive) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        self.init(id: archive.id, payload: try encoder.encode(archive))
    }

    func archive() throws -> StudyGoalArchive {
        let value = try JSONDecoder().decode(StudyGoalArchive.self, from: payload)
        guard value.id == id else { throw StudyGoalArchive.Failure.invalidGoal }
        return value
    }

    /// Local task identity is a UUID even when imported text uses a different letter case.
    func linkedLocalTaskIDs() throws -> Set<UUID> {
        var ids = Set<UUID>()
        let goal = try archive().goal
        for case .task(let id) in goal.scopes ?? [] where id.source == .local {
            guard let uuid = UUID(uuidString: id.rawValue) else { throw StudyGoalArchive.Failure.invalidGoal }
            ids.insert(uuid)
        }
        for unit in goal.units {
            for case .task(let id) in unit.sources where id.source == .local {
                guard let uuid = UUID(uuidString: id.rawValue) else { throw StudyGoalArchive.Failure.invalidUnit }
                ids.insert(uuid)
            }
        }
        return ids
    }

    @discardableResult
    static func validate(_ values: [Self]) throws -> [StudyGoalArchive] {
        let archives = try values.map { try $0.archive() }
        try StudyGoalArchive.validateIdentities(archives)
        return archives
    }

    var cloudKey: String { Self.modelName + "/" + id.uuidString }

    static func decodeRows(_ rows: [String: Data]) throws -> [Self] {
        let prefix = modelName + "/"
        guard rows[modelName] == nil else { throw StudyGoalArchive.Failure.invalidGoal }
        let values = try rows.compactMap { key, data -> Self? in
            guard key.hasPrefix(prefix) else { return nil }
            guard let id = UUID(uuidString: String(key.dropFirst(prefix.count))) else {
                throw StudyGoalArchive.Failure.invalidGoal
            }
            let value = Self(id: id, payload: data)
            guard value.cloudKey == key else { throw StudyGoalArchive.Failure.invalidGoal }
            return value
        }
        try validate(values)
        return values
    }
}
