import Foundation

/// The private manifest keeps one sorted selection. The merge and its local checkpoint use
/// one explicit bit per book, so a pause and a deletion are distinguishable on every device.
enum BookPlanSync {
    private static let bookPrefix = "BookFile/"
    private static let selectionPrefix = "library/activeIDs/"
    private static let versionKey = "library/version"
    private static let legacyKey = "library/active"
    private static let selectionKey = "library/activeIDs"
    private static let version = Data([2])

    static func localRows(books: [String: ReadingBook], activeIDs: Set<String>) throws -> CloudRows {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var rows: CloudRows = [versionKey: version]
        for (id, book) in books {
            rows[bookPrefix + id] = try encoder.encode(book)
            rows[selectionPrefix + id] = Data([activeIDs.contains(id) ? 1 : 0])
        }
        return rows
    }

    /// The v1 checkpoint holds only hashes. Match the old selection against the checkpoint's
    /// book keys, including books deleted locally while offline. Never infer it from today's selection.
    static func migrateBaseline(_ baseline: CloudRows) -> CloudRows {
        guard baseline[versionKey] == CloudSnapshot.digest(Data([1])) else { return baseline }
        var result = baseline
        result[versionKey] = CloudSnapshot.digest(version)
        let selected = result.removeValue(forKey: legacyKey)
        for key in baseline.keys where key.hasPrefix(bookPrefix) {
            let id = String(key.dropFirst(bookPrefix.count))
            let active = selected == CloudSnapshot.digest(Data(id.utf8))
            result[selectionPrefix + id] = CloudSnapshot.digest(Data([active ? 1 : 0]))
        }
        return result
    }

    static func remoteRows(_ snapshot: CloudSnapshot?) throws -> CloudRows {
        guard let snapshot else { return [:] }
        var rows = snapshot.rows
        let activeIDs: Set<String>
        switch rows[versionKey] {
        case Data([1]):
            if let data = rows.removeValue(forKey: legacyKey) {
                guard let id = String(data: data, encoding: .utf8) else { throw CloudFailure.invalidData }
                activeIDs = [id]
            } else {
                activeIDs = []
            }
        case version:
            guard let data = rows.removeValue(forKey: selectionKey) else { throw CloudFailure.invalidData }
            activeIDs = try JSONDecoder().decode(Set<String>.self, from: data)
        default:
            throw CloudFailure.newerVersion
        }
        guard rows.count == snapshot.files.count + 1,
              snapshot.files.keys.allSatisfy({ $0.hasPrefix(bookPrefix) && rows[$0] != nil }),
              activeIDs.allSatisfy({ rows[bookPrefix + $0] != nil }) else { throw CloudFailure.invalidData }
        rows[versionKey] = version
        for key in snapshot.files.keys {
            let id = String(key.dropFirst(bookPrefix.count))
            rows[selectionPrefix + id] = Data([activeIDs.contains(id) ? 1 : 0])
        }
        return rows
    }

    /// Deleting a book removes both rows. If review keeps a conflicting edit to just one of
    /// them, restore its unchanged counterpart from the same surviving side.
    static func keepingPairs(_ merged: CloudRows, local: CloudRows, remote: CloudRows) throws -> CloudRows {
        var result = merged
        for key in merged.keys where key != versionKey {
            let other: String
            if key.hasPrefix(bookPrefix) {
                other = selectionPrefix + key.dropFirst(bookPrefix.count)
            } else if key.hasPrefix(selectionPrefix) {
                other = bookPrefix + key.dropFirst(selectionPrefix.count)
            } else {
                throw CloudFailure.invalidData
            }
            if merged[other] == nil {
                guard let value = local[other] ?? remote[other] else { throw CloudFailure.invalidData }
                result[other] = value
            }
        }
        return result
    }

    static func deferUpload(of id: String, in rows: inout CloudRows) -> Bool {
        guard rows.removeValue(forKey: bookPrefix + id) != nil else { return false }
        rows.removeValue(forKey: selectionPrefix + id)
        return true
    }

    static func contents(of rows: CloudRows) throws -> BookLibrary.Snapshot {
        guard rows[versionKey] == version else { throw CloudFailure.newerVersion }
        var activeIDs = Set<String>()
        var books: [String: ReadingBook] = [:]
        let decoder = JSONDecoder()
        for (key, data) in rows where key.hasPrefix(bookPrefix) {
            let item = try decoder.decode(ReadingBook.self, from: data)
            guard item.valid, key == bookPrefix + item.id else { throw CloudFailure.invalidData }
            books[item.id] = item
            if rows[selectionPrefix + item.id] == Data([1]) { activeIDs.insert(item.id) }
        }
        return BookLibrary.Snapshot(books: books, activeIDs: activeIDs)
    }

    static func manifest(_ rows: CloudRows, activeIDs: Set<String>) throws -> CloudSnapshot {
        var payload = rows.filter { !$0.key.hasPrefix(selectionPrefix) }
        payload[selectionKey] = try JSONEncoder().encode(activeIDs.sorted())
        return CloudSnapshot(rows: payload)
    }
}
