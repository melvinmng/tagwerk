import Foundation
@testable import Tagwerk

/// A stored project progress that lives in memory; counts what the store reads and writes.
@MainActor
final class MemoryProjectProgressCache: ProjectProgressCache {
    var entries: [String: ProjectFactsLoad] = [:]
    private(set) var loadCount = 0
    private(set) var storeCount = 0

    init(_ entries: [String: ProjectFactsLoad] = [:]) {
        self.entries = entries
    }

    func load(key: String) -> ProjectFactsLoad? {
        loadCount += 1
        return entries[key]
    }

    func store(_ load: ProjectFactsLoad, key: String) {
        storeCount += 1
        entries[key] = load
    }

    func remove(key: String) { entries[key] = nil }
    func keys() -> Set<String> { Set(entries.keys) }
    func clear() { entries = [:] }
}
