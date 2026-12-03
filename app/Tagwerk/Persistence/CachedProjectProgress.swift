import Foundation
import SwiftData

/// The stored state of one GitHub project or repository of the project progress (JSON of `ProjectFactsLoad`), one record per project.
/// Schema rule: later attributes must be optional or have a default value.
@Model
final class CachedProjectProgress {
    /// `ProjectProgressReference.key`.
    @Attribute(.unique) var key: String
    @Attribute(.externalStorage) var payload: Data
    var fetchedAt: Date

    init(key: String, payload: Data, fetchedAt: Date) {
        self.key = key
        self.payload = payload
        self.fetchedAt = fetchedAt
    }
}

/// Keeps the stored states of the project progress in SwiftData.
@MainActor
final class SwiftDataProjectProgressCache: ProjectProgressCache {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func load(key: String) -> ProjectFactsLoad? {
        var descriptor = FetchDescriptor<CachedProjectProgress>(predicate: #Predicate { $0.key == key })
        descriptor.fetchLimit = 1
        // A record that no longer decodes (older app version, changed model) counts as missing; the next load overwrites it.
        guard let cached = try? context.fetch(descriptor).first else { return nil }
        return try? JSONDecoder().decode(ProjectFactsLoad.self, from: cached.payload)
    }

    /// Replaces the record in a context of its own, so a failed write never rolls back the pending changes of the shared `context`.
    func store(_ load: ProjectFactsLoad, key: String) {
        let writer = ModelContext(context.container)
        writer.autosaveEnabled = false
        do {
            try writer.delete(model: CachedProjectProgress.self, where: #Predicate { $0.key == key })
            writer.insert(CachedProjectProgress(key: key, payload: try JSONEncoder().encode(load), fetchedAt: load.fetchedAt))
            try writer.save()
        } catch {
            // The stored state is a convenience; the next load writes it again.
            writer.rollback()
        }
    }

    func remove(key: String) {
        try? context.delete(model: CachedProjectProgress.self, where: #Predicate { $0.key == key })
        try? context.save()
    }

    func keys() -> Set<String> {
        Set(((try? context.fetch(FetchDescriptor<CachedProjectProgress>())) ?? []).map(\.key))
    }

    func clear() {
        try? context.delete(model: CachedProjectProgress.self)
        try? context.save()
    }
}
