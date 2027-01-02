import CloudKit
import Foundation

@MainActor
protocol CloudDatabase {
    func account() async throws -> String
    func load() async throws -> CloudSnapshot?
    func download(_ id: UUID, to destination: URL) async throws
    func removeAsset(_ id: UUID, account: String) async throws
    func publish(_ snapshot: CloudSnapshot, uploads: [UUID: URL], replacing previous: CloudSnapshot?,
                 account: String) async throws
}

/// A single change tag commits the entire private snapshot. File versions are immutable:
/// readers can only discover a new file after the manifest referencing it has been saved.
@MainActor
final class PrivateCloudDatabase: CloudDatabase {
    private let container: CKContainer
    private var database: CKDatabase { container.privateCloudDatabase }
    private let head: CKRecord.ID
    private var current: CKRecord?
    private var cached: CloudSnapshot?
    private var owner: String?

    init(identifier: String, headName: String = "tagwerk") {
        head = CKRecord.ID(recordName: headName)
        container = CKContainer(identifier: identifier)
    }

    func account() async throws -> String {
        guard try await container.accountStatus() == .available else { throw CloudFailure.unavailable }
        let name = try await container.userRecordID().recordName
        if owner != name {
            current = nil
            cached = nil
            owner = name
        }
        return name
    }

    func load() async throws -> CloudSnapshot? {
        do {
            if let tag = current?.recordChangeTag, let cached {
                let headers = try await database.records(for: [head], desiredKeys: [])
                if try headers[head]?.get().recordChangeTag == tag { return cached }
            }
            let record = try await database.record(for: head)
            guard let url = (record["payload"] as? CKAsset)?.fileURL else { throw CloudFailure.invalidData }
            let snapshot = try CloudSnapshot.decode(Data(contentsOf: url))
            current = record
            cached = snapshot
            return snapshot
        } catch let error as CKError where error.code == .unknownItem {
            current = nil
            cached = nil
            return nil
        }
    }

    private func fileID(_ id: UUID) -> CKRecord.ID { CKRecord.ID(recordName: "file-" + id.uuidString) }

    func removeAsset(_ id: UUID, account expected: String) async throws {
        guard try await account() == expected else { throw CloudFailure.accountChanged }
        do { _ = try await database.deleteRecord(withID: fileID(id)) }
        catch let error as CKError where error.code == .unknownItem { return }
    }

    func download(_ id: UUID, to destination: URL) async throws {
        let record = try await database.record(for: fileID(id))
        guard let url = (record["payload"] as? CKAsset)?.fileURL else { throw CloudFailure.invalidData }
        try FileManager.default.copyItem(at: url, to: destination)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destination.path)
    }

    func publish(_ snapshot: CloudSnapshot, uploads: [UUID: URL], replacing previous: CloudSnapshot?,
                 account expected: String) async throws {
        try snapshot.validateLearningVersion()
        guard (snapshot.learningVersion ?? 0) >= (previous?.learningVersion ?? 0) else {
            throw CloudFailure.newerVersion
        }
        let previousIDs = previous?.assetIDs ?? []
        guard snapshot.assetIDs.subtracting(previousIDs) == Set(uploads.keys) else { throw CloudFailure.invalidData }
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try PropertyListEncoder().encode(snapshot).write(to: url, options: [.atomic, .completeFileProtection])
        guard try await account() == expected, previous == cached else { throw CloudFailure.accountChanged }
        let record = current ?? CKRecord(recordType: "TagwerkSnapshot", recordID: head)
        record["payload"] = CKAsset(fileURL: url)
        let obsolete = previousIDs.subtracting(snapshot.assetIDs)
        var staged: [UUID] = []
        do {
            for (id, file) in uploads {
                try Task.checkCancellation()
                let asset = CKRecord(recordType: "TagwerkFile", recordID: fileID(id))
                asset["payload"] = CKAsset(fileURL: file)
                _ = try await database.save(asset)
                staged.append(id)
            }
            guard try await account() == expected else { throw CloudFailure.accountChanged }
            try Task.checkCancellation()
        } catch {
            if (try? await account()) == expected {
                for id in staged { _ = try? await database.deleteRecord(withID: fileID(id)) }
            }
            throw error
        }
        // CKDatabase.save uses ifServerRecordUnchanged. An ambiguous network failure may have
        // committed the head, so never remove staged files unless the server rejected the write.
        do {
            current = try await database.save(record)
            cached = snapshot
        } catch {
            // The attempted save mutated the in-memory record. Re-read the authoritative head on retry.
            current = nil
            cached = nil
            guard (error as? CKError)?.code == .serverRecordChanged else { throw error }
            if (try? await account()) == expected {
                for id in staged { _ = try? await database.deleteRecord(withID: fileID(id)) }
            }
            throw CloudFailure.changed
        }
        if !obsolete.isEmpty, (try? await account()) == expected {
            for id in obsolete { _ = try? await database.deleteRecord(withID: fileID(id)) }
        }
    }
}
