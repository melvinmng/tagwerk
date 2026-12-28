import CryptoKit
import Foundation

/// One value per natural record key or preference. Attachment bytes travel separately.
typealias CloudRows = [String: Data]

enum CloudFailure: Error, Equatable {
    case unavailable, accountChanged, missingSnapshot, invalidData, newerVersion, conflict, changed, protectionRequired
}

struct CloudSnapshot: Codable, Equatable {
    var version = 1
    var rows: CloudRows
    var files: [String: UUID] = [:]

    static func digest(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    static func decode(_ data: Data) throws -> Self {
        let snapshot = try PropertyListDecoder().decode(Self.self, from: data)
        guard snapshot.version == 1 else { throw CloudFailure.newerVersion }
        guard !snapshot.rows.isEmpty, Set(snapshot.files.keys) == Set(snapshot.rows.keys.filter(isFile)),
              Set(snapshot.files.values).count == snapshot.files.count else { throw CloudFailure.invalidData }
        return snapshot
    }

    static func isFile(_ key: String) -> Bool { key.hasPrefix("NoteAttachmentRecord/") }
}

enum CloudChoice { case local, remote }

/// Missing keys are deletions only relative to the last successful sync of this installation.
/// A fresh device has no such history. Only its initial preferences have a known baseline.
enum CloudMerge {
    static func merge(local: CloudRows, remote: CloudRows, baseline: CloudRows?, defaults: CloudRows,
                      choice: CloudChoice? = nil) throws -> CloudRows {
        let base = baseline ?? defaults.mapValues(CloudSnapshot.digest)
        var merged = remote
        for key in Set(local.keys).union(remote.keys) where local[key] != remote[key] {
            let here = local[key].map(CloudSnapshot.digest)
            let there = remote[key].map(CloudSnapshot.digest)
            if here == base[key] { continue }
            if there == base[key] || choice == .local {
                merged[key] = local[key]
            } else if choice == nil {
                throw CloudFailure.conflict
            }
        }
        return merged
    }
}
