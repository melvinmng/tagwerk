import CryptoKit
import Foundation
import SecureStore

/// One encrypted snapshot per confirmation, outside the app group, SwiftData, sync and exports.
/// Only the UUID is visible in the filename. Reads never recreate a missing key or discard a file.
@MainActor
struct DeviceTaskBatchJournal: TaskBatchJournal {
    enum Failure: Error { case keyUnavailable, invalidSnapshot }

    private let directory: URL
    private let readKey: () throws -> String?
    private let storeKey: (String) throws -> Void

    #if DEBUG && targetEnvironment(simulator)
    private static let testDirectory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private static var testKey: String?
    #endif

    init() {
        #if DEBUG && targetEnvironment(simulator)
        if UITestMode.isActive {
            self.init(directory: Self.testDirectory, readKey: { Self.testKey }, storeKey: { Self.testKey = $0 })
            return
        }
        #endif
        let store = SecureStore()
        let account = "tasks.confirmed-batches.v1"
        self.init(directory: URL.applicationSupportDirectory.appending(path: "ConfirmedTaskBatches", directoryHint: .isDirectory),
                  readKey: { try store.string(for: account) }, storeKey: { try store.set($0, for: account) })
    }

    /// Tests use an isolated directory and an in-memory key store.
    init(directory: URL, readKey: @escaping () throws -> String?, storeKey: @escaping (String) throws -> Void) {
        self.directory = directory
        self.readKey = readKey
        self.storeKey = storeKey
    }

    private func key(allowCreation: Bool) throws -> SymmetricKey {
        if let encoded = try readKey() {
            guard let data = Data(base64Encoded: encoded), data.count == 32 else { throw Failure.keyUnavailable }
            return SymmetricKey(data: data)
        }
        guard allowCreation, try batchIDs().isEmpty else { throw Failure.keyUnavailable }
        let fresh = SymmetricKey(size: .bits256)
        try storeKey(fresh.withUnsafeBytes { Data($0).base64EncodedString() })
        return try key(allowCreation: false)
    }

    /// The caller can recover a lost navigation target without opening any draft.
    func batchIDs() throws -> [UUID] {
        do {
            let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            return names.sorted().compactMap { name in
                guard name.hasSuffix(".batch") else { return nil }
                return UUID(uuidString: String(name.dropLast(6)))
            }
        } catch CocoaError.fileReadNoSuchFile { return [] }
    }

    private func file(_ id: UUID) -> URL { directory.appending(path: id.uuidString + ".batch") }
    private func header(_ id: UUID) -> Data { Data("tagwerk.task-batch.v1/\(id.uuidString)".utf8) }

    func load(_ batchID: UUID) throws -> TaskBatchRecord? {
        let data: Data
        do { data = try Data(contentsOf: file(batchID)) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        let box = try AES.GCM.SealedBox(combined: data)
        let plain = try AES.GCM.open(box, using: key(allowCreation: false), authenticating: header(batchID))
        let record = try JSONDecoder().decode(TaskBatchRecord.self, from: plain)
        guard record.batch.id == batchID, record.isConsistent else { throw Failure.invalidSnapshot }
        return record
    }

    func save(_ record: TaskBatchRecord) throws {
        guard record.isConsistent else { throw Failure.invalidSnapshot }
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let id = record.batch.id
        let box = try AES.GCM.seal(JSONEncoder().encode(record), using: key(allowCreation: true), authenticating: header(id))
        guard let data = box.combined else { throw Failure.invalidSnapshot }
        try data.write(to: file(id), options: [.atomic, .completeFileProtection])
    }
}
