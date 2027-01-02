import Foundation

/// Only the wire representation changes. Checkpoints, conflicts and backups retain natural row identities.
enum LearningCloud {
    // Earlier v7 readers accept only marker 1 and would interpret external rows as deletions.
    static let marker = 2
    private static let inlineLimit = 1_048_576
    private static let maximumAssetBytes = 32 * 1_048_576
    private static let maximumLibraryBytes = 256 * 1_048_576

    struct Asset: Codable, Hashable {
        let id: UUID
        let byteCount: Int
        let digest: Data
    }

    struct Manifest: Codable, Equatable {
        let assets: [Asset]
        // A missing reference must not turn a whole group of cards into apparent deletions.
        let digest: Data

        init(assets: [Asset]) throws {
            self.assets = assets
            digest = CloudSnapshot.digest(try LearningCloud.encode(assets))
        }

        func validate(in snapshot: CloudSnapshot) throws {
            var ids = Set(snapshot.files.values)
            var remaining = maximumLibraryBytes
            guard assets.count <= 512, try digest == CloudSnapshot.digest(LearningCloud.encode(assets)),
                  !snapshot.rows.contains(where: { isLearningRow($0.key, $0.value) })
            else { throw CloudFailure.invalidData }
            for asset in assets {
                guard ids.insert(asset.id).inserted, asset.digest.count == 32,
                      (1...maximumAssetBytes).contains(asset.byteCount), asset.byteCount <= remaining
                else { throw CloudFailure.invalidData }
                remaining -= asset.byteCount
            }
        }
    }

    /// Separate from the deletion baseline. A crash or lost response can leave the old and new
    /// immutable files on the server. Keep both until a different head proves the outcome.
    struct Recovery: Codable {
        let account: String
        let previous: Set<UUID>
        let candidates: Set<UUID>

        static func load(from url: URL, account: String) throws -> Self? {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let pending = try PropertyListDecoder().decode(Self.self, from: Data(contentsOf: url))
            guard pending.account == account else { throw CloudFailure.accountChanged }
            return pending
        }

        func save(to url: URL) throws {
            try PropertyListEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtection])
        }
    }

    struct Row: Codable {
        let key: String
        let value: Data
    }

    /// Cache only verified immutable versions from this account's last successful sync.
    typealias Cache = [Asset: [Row]]

    private static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    private static func isLearningRow(_ key: String, _ value: Data) -> Bool {
        if key.hasPrefix(RecallDeckBackup.modelName + "/") || key.hasPrefix(RecallCardBackup.modelName + "/")
            || key.hasPrefix(StudyGoalBackup.modelName + "/") { return true }
        guard key.hasPrefix(NoteBackup.modelName + "/") || key.hasPrefix(NoteFolderBackup.modelName + "/")
        else { return false }
        return CloudSnapshot.usesLearning([key: value])
    }

    static func decode(_ file: URL, asset: Asset) throws -> [Row] {
        guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == asset.byteCount else {
            throw CloudFailure.invalidData
        }
        let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
        guard bytes.count == asset.byteCount, CloudSnapshot.digest(bytes) == asset.digest else {
            throw CloudFailure.invalidData
        }
        let rows = try JSONDecoder().decode([Row].self, from: bytes)
        guard !rows.isEmpty, rows.allSatisfy({ isLearningRow($0.key, $0.value) }) else {
            throw CloudFailure.invalidData
        }
        return rows
    }

    /// Stable buckets keep a single review from invalidating unrelated assets. Sort inside each bucket
    /// so independent stores produce identical payloads even when their fetch orders differ.
    static func stage(_ snapshot: inout CloudSnapshot, previous: Manifest?, requiresAssets: Bool,
                      in folder: URL,
                      uploads: inout [UUID: URL]) throws -> Cache {
        guard snapshot.learningVersion != nil else { return [:] }
        let rows = snapshot.rows.filter { isLearningRow($0.key, $0.value) }
        guard requiresAssets || previous != nil || rows.reduce(0, { $0 + $1.value.count }) >= inlineLimit else { return [:] }
        var reusable: [Data: Asset] = [:]
        for asset in previous?.assets ?? [] { reusable[asset.digest] = asset }
        var assets: [Asset] = []
        var cache: Cache = [:]
        var remaining = maximumLibraryBytes
        func stageGroup(_ group: [Row]) throws {
            guard !group.isEmpty else { return }
            try Task.checkCancellation()
            let data = try encode(group)
            guard data.count <= maximumAssetBytes, data.count <= remaining else { throw CloudFailure.invalidData }
            remaining -= data.count
            let digest = CloudSnapshot.digest(data)
            let asset: Asset
            if let existing = reusable[digest] {
                asset = existing
            } else {
                asset = Asset(id: UUID(), byteCount: data.count, digest: digest)
                let file = folder.appending(path: asset.id.uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: file, options: [.atomic, .completeFileProtection])
                uploads[asset.id] = file
            }
            assets.append(asset)
            cache[asset] = group
        }
        let buckets = Dictionary(grouping: rows.keys) { CloudSnapshot.digest(Data($0.utf8))[0] % 16 }
        for bucket in buckets.keys.sorted() {
            var group: [Row] = []
            var size = 0
            for key in (buckets[bucket] ?? []).sorted() {
                guard let value = snapshot.rows.removeValue(forKey: key), value.count <= maximumAssetBytes
                else { throw CloudFailure.invalidData }
                if size + value.count > inlineLimit {
                    try stageGroup(group)
                    group.removeAll(keepingCapacity: true)
                    size = 0
                }
                group.append(Row(key: key, value: value))
                size += value.count
            }
            try stageGroup(group)
        }
        snapshot.learningVersion = marker
        snapshot.learningAssets = try Manifest(assets: assets)
        try snapshot.validateLearningVersion()
        return cache
    }
}

extension CloudDatabase {
    /// Only a confirmed conditional save or changed immutable references rule out a late commit
    /// of the interrupted request. Never clean up merely because the same old head was reloaded.
    func publishLearningIfNeeded(_ snapshot: CloudSnapshot, uploads: [UUID: URL], replacing previous: CloudSnapshot?,
                                 account: String, recoveryURL: URL) async throws {
        let pending = try LearningCloud.Recovery.load(from: recoveryURL, account: account)
        let old = Set(previous?.learningAssets?.assets.map(\.id) ?? [])
        let next = Set(snapshot.learningAssets?.assets.map(\.id) ?? [])
        if snapshot != previous {
            if old != next {
                let candidates = (pending?.candidates ?? []).union(old.symmetricDifference(next))
                try LearningCloud.Recovery(account: account, previous: old, candidates: candidates).save(to: recoveryURL)
            }
            try await publish(snapshot, uploads: uploads, replacing: previous, account: account)
        } else if pending == nil || pending?.previous == next {
            return
        }
        // Normal publication already retires obsolete files. Only retry earlier interrupted work.
        if let pending {
            for id in pending.candidates.subtracting(snapshot.assetIDs) {
                do { try await removeAsset(id, account: account) }
                catch { return } // Leave the journal for a later sync.
            }
        }
        if pending != nil || old != next { try? FileManager.default.removeItem(at: recoveryURL) }
    }

    /// Expand into a separate dictionary. Keep the exact downloaded head for conditional publication.
    func expandedRows(for snapshot: CloudSnapshot, using cache: LearningCloud.Cache, in folder: URL) async throws -> CloudRows {
        var rows = snapshot.rows
        guard let manifest = snapshot.learningAssets else { return rows }
        for asset in manifest.assets {
            try Task.checkCancellation()
            let group: [LearningCloud.Row]
            if let verified = cache[asset] {
                group = verified
            } else {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = folder.appending(path: asset.id.uuidString)
                defer { try? FileManager.default.removeItem(at: file) }
                try await download(asset.id, to: file)
                group = try LearningCloud.decode(file, asset: asset)
            }
            for row in group {
                guard rows.updateValue(row.value, forKey: row.key) == nil else { throw CloudFailure.invalidData }
            }
        }
        return rows
    }
}
