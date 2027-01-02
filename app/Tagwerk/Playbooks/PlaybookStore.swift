import Foundation
import SwiftData
import TagwerkCore

/// One local record per ordered template. A target event and preview selections are never stored.
@Model
final class PlaybookRecord {
    @Attribute(.unique) var id: UUID
    var payload: Data

    init(id: UUID, payload: Data) {
        self.id = id
        self.payload = payload
    }

    func template() throws -> PlaybookTemplate {
        let value = try JSONDecoder().decode(PlaybookTemplate.self, from: payload)
        guard value.id == id, value.isValid else { throw PlaybookTemplate.Failure.invalidTemplate }
        return value
    }
}

/// Value snapshots isolate drafts from SwiftData. Each write commits only its own changes.
@MainActor
struct PlaybookStore {
    /// Writes use short-lived contexts, outside the main context's save notifications.
    static let didCommit = Notification.Name("Tagwerk.PlaybookStore.didCommit")
    let container: ModelContainer

    enum Failure: Error, Equatable { case changed }

    func templates() throws -> [PlaybookTemplate] {
        let context = ModelContext(container)
        return try context.fetch(FetchDescriptor<PlaybookRecord>()).map { try $0.template() }.sorted {
            let comparison = $0.title.localizedStandardCompare($1.title)
            return comparison == .orderedSame ? $0.id.uuidString < $1.id.uuidString : comparison == .orderedAscending
        }
    }

    func save(_ value: PlaybookTemplate, replacing original: PlaybookTemplate? = nil) throws {
        guard value.isValid else { throw PlaybookTemplate.Failure.invalidTemplate }
        let context = ModelContext(container)
        let record = try record(for: value.id, in: context)
        guard try record?.template() == original else { throw Failure.changed }
        let payload = try JSONEncoder().encode(value)
        if let record {
            record.payload = payload
        } else {
            context.insert(PlaybookRecord(id: value.id, payload: payload))
        }
        try context.save()
        NotificationCenter.default.post(name: Self.didCommit, object: container.mainContext)
    }

    func delete(_ value: PlaybookTemplate) throws {
        let context = ModelContext(container)
        guard let record = try record(for: value.id, in: context), try record.template() == value else {
            throw Failure.changed
        }
        context.delete(record)
        try context.save()
        NotificationCenter.default.post(name: Self.didCommit, object: container.mainContext)
    }

    private func record(for id: UUID, in context: ModelContext) throws -> PlaybookRecord? {
        let predicate = #Predicate<PlaybookRecord> { $0.id == id }
        return try context.fetch(FetchDescriptor(predicate: predicate)).first
    }
}
