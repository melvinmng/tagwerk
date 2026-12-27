import CryptoKit
import Foundation

struct JiraSnapshot: Codable {
    let selection: Set<String>?
    let catalog: JiraCatalog
    let records: [JiraRecord]
    let fetchedAt: Date
}

/// Files in Caches never enter a Tagwerk export or a device backup. The namespace also isolates users on the same site.
@MainActor
final class JiraCache {
    private let folder: URL?
    private var memory: JiraSnapshot?

    init(account: JiraAccount, directory: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first) {
        folder = directory?.appending(path: "jira-v1", directoryHint: .isDirectory)
            .appending(path: account.namespace, directoryHint: .isDirectory)
    }

    func load() -> JiraSnapshot? {
        if let memory { return memory }
        guard let file = folder?.appending(path: "tasks.json"), let data = try? Data(contentsOf: file) else { return nil }
        memory = try? JSONDecoder().decode(JiraSnapshot.self, from: data)
        return memory
    }

    func store(_ snapshot: JiraSnapshot) {
        memory = snapshot
        // Cache work items without copies of the profile directory. Restore names from a live response.
        let minimized = snapshot.records.map { record in
            var value = record
            value.assignee = nil
            value.blockerNames = []
            value.blockerContactKeys = nil
            return value
        }
        save(JiraSnapshot(selection: snapshot.selection, catalog: snapshot.catalog, records: minimized,
                          fetchedAt: snapshot.fetchedAt), as: "tasks.json")
    }

    private func save(_ value: some Encodable, as name: String) {
        guard let folder else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: folder.appending(path: name),
                                                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // A failed replacement must not leave a stale or no-longer-visible issue on disk.
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    private func boardFile(_ key: String) -> String {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return "board-\(hash).json"
    }

    func board(_ key: String) -> ProjectFactsLoad? {
        guard let file = folder?.appending(path: boardFile(key)), let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(ProjectFactsLoad.self, from: data)
    }

    func storeBoard(_ value: ProjectFactsLoad, key: String) {
        var minimized = value
        for index in minimized.facts.indices { minimized.facts[index].assignees = [] }
        save(minimized, as: boardFile(key))
    }

    func forgetBoard(_ key: String) {
        if let folder { try? FileManager.default.removeItem(at: folder.appending(path: boardFile(key))) }
    }

    /// A card can also be present in previously visited filters outside the active selection.
    func removeIssueFromBoards(_ id: String) {
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            return
        }
        for file in files where file.lastPathComponent.hasPrefix("board-") && file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  var board = try? JSONDecoder().decode(ProjectFactsLoad.self, from: data),
                  board.facts.contains(where: { $0.id == id }) else { continue }
            board.facts.removeAll { $0.id == id }
            save(board, as: file.lastPathComponent)
        }
    }

    func clear() {
        memory = nil
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }
}
