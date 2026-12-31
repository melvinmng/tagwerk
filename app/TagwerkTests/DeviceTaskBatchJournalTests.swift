import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct DeviceTaskBatchJournalTests {
    private final class Keys {
        var encoded: String?
    }
    private let keys = Keys()
    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    private func journal() -> DeviceTaskBatchJournal {
        DeviceTaskBatchJournal(directory: directory, readKey: { keys.encoded }, storeKey: { keys.encoded = $0 })
    }

    private func snapshot() -> TaskBatchRecord {
        let step = ConfirmedTaskBatch.Step(id: UUID(), target: .reminders(listID: "PrivateList"),
                                           title: "Synthetic confidential title", notes: "Synthetic private text")
        return TaskBatchRecord(batch: ConfirmedTaskBatch(id: UUID(), steps: [step]), outcomes: [step.id: .unconfirmed])
    }

    @Test func restartReadsProtectedSnapshotWithoutExposingTaskContent() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let record = snapshot()
        let id = record.batch.id
        #expect(try journal().load(id) == nil)
        try journal().replace(record, expecting: nil)
        let reopened = journal()
        #expect(try reopened.batchIDs() == [id])
        #expect(try reopened.load(id) == record)
        let file = directory.appending(path: id.uuidString + ".batch")
        let bytes = try Data(contentsOf: file)
        for text in ["PrivateList", "Synthetic confidential title", "Synthetic private text", "unconfirmed"] {
            #expect(bytes.range(of: Data(text.utf8)) == nil)
        }
        let values = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
        #if !targetEnvironment(simulator)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let protection = attributes[.protectionKey]
        let value = (protection as? FileProtectionType)?.rawValue ?? (protection as? String)
        #expect(value == FileProtectionType.complete.rawValue)
        #endif
        #expect(throws: TaskBatchError.mismatchedRecord) { try reopened.replace(record, expecting: nil) }
    }

    @Test func damagedMisplacedOrLockedSnapshotsFailClosed() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let record = snapshot()
        let id = record.batch.id
        try journal().save(record)
        let file = directory.appending(path: id.uuidString + ".batch")
        let other = UUID()
        try FileManager.default.copyItem(at: file, to: directory.appending(path: other.uuidString + ".batch"))
        #expect(throws: (any Error).self) { try journal().load(other) }
        let original = keys.encoded
        keys.encoded = nil
        #expect(throws: DeviceTaskBatchJournal.Failure.keyUnavailable) { try journal().load(id) }
        #expect(throws: DeviceTaskBatchJournal.Failure.keyUnavailable) { try journal().save(snapshot()) }
        #expect(keys.encoded == nil)
        keys.encoded = original
        #expect(try journal().load(id) == record)
        try Data([1, 2, 3]).write(to: file)
        #expect(throws: (any Error).self) { try journal().load(id) }
        #expect(throws: (any Error).self) { try journal().replace(record, expecting: nil) }
        #expect(try Data(contentsOf: file) == Data([1, 2, 3]))
    }
}
