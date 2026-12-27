import Foundation
import UniformTypeIdentifiers
import SwiftData
import Testing
@testable import Tagwerk

@MainActor
struct CloudSyncTests {
    @MainActor
    private final class Database: CloudDatabase {
        var owner = "first"
        var snapshot: CloudSnapshot?
        var files: [UUID: Data] = [:]
        var offline = false
        var writes = 0

        func account() async throws -> String {
            if offline { throw CloudFailure.unavailable }
            return owner
        }

        func load() async throws -> CloudSnapshot? { snapshot }

        func download(_ id: UUID, to destination: URL) async throws {
            guard let file = files[id] else { throw CloudFailure.invalidData }
            try file.write(to: destination)
        }

        func publish(_ value: CloudSnapshot, uploads: [UUID: URL], replacing previous: CloudSnapshot?,
                     account: String) async throws {
            guard account == owner, previous == snapshot else { throw CloudFailure.changed }
            for (id, file) in uploads { files[id] = try Data(contentsOf: file) }
            snapshot = try CloudSnapshot.decode(PropertyListEncoder().encode(value))
            writes += 1
        }
    }

    @MainActor
    private final class Device {
        let container: ModelContainer
        let settings: AppSettings
        let store: CloudLocalStore
        let files: NoteAttachmentStore
        let sync: CloudSync
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = UUID().uuidString
        var context: ModelContext { container.mainContext }

        init(_ database: Database, enabled: Bool? = true, canProtect: Bool = true) throws {
            container = try ModelContainerFactory.make(inMemory: true)
            let context = container.mainContext
            settings = try AppSettings.current(in: context)
            settings.migrateVoiceAnswerLanguageIfNeeded()
            files = NoteAttachmentStore(context: context, directory: directory.appending(path: "files"))
            store = CloudLocalStore(context: context, settings: settings, attachments: files, canProtect: { canProtect })
            let defaults = try #require(UserDefaults(suiteName: suite))
            if let enabled { defaults.set(enabled, forKey: "tagwerk.cloud.enabled") }
            sync = CloudSync(local: store, database: database, defaults: defaults,
                             checkpointURL: directory.appending(path: "checkpoint"), freshInstall: true)
        }

        func cleanUp() {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    @Test func reinstallRestoresPortableRecordsAndSeparateAttachmentsWithoutReplacingHealth() async throws {
        let db = Database()
        let source = try Device(db)
        let target = try Device(db, enabled: nil)
        defer { source.cleanUp(); target.cleanUp() }
        BackupTests.populate(source.context, settings: source.settings, now: testNow())
        BackupTests.addAttachments(source.files, context: source.context)
        source.settings.bodyHeightCm = 172
        source.settings.noteAssistantConsent = true
        source.context.insert(FinanceAccountRecord(name: "Travel", kind: .savings, createdAt: testNow()))
        await source.sync.sync()
        try #require(source.sync.failure == nil)
        let snapshot = try #require(db.snapshot)
        #expect(snapshot.files.count == 2)
        let localOnly: Set<String> = ["MealRecord", "WeightRecord", "DrinkRecord", "WorkoutRecord",
                                      "DayHealthRecord", "FoodRecord", "GoalPlanRecord"]
        #expect(source.store.modelNames == BackupEntities.modelNames.subtracting(localOnly))
        for key in ["goalKilocalories", "bodyHeightCm", "backupFolderBookmark", "noteAssistantConsent", "setupCompleted"] {
            #expect(snapshot.rows["settings/" + key] == nil)
        }
        let notes = NoteStore(context: target.context, attachments: target.files)
        notes.ensureDefaultFolders()
        target.settings.goalKilocalories = 1800
        target.settings.bodyHeightCm = 185
        await target.sync.sync()
        #expect(target.sync.enabled && target.sync.failure == nil)
        #expect(target.settings.goalKilocalories == 1800 && target.settings.bodyHeightCm == 185)
        #expect(target.settings.focusWorkMinutes == 50 && !target.settings.noteAssistantConsent)
        #expect(try target.context.fetchCount(FetchDescriptor<MealRecord>()) == 0)
        #expect(try target.context.fetchCount(FetchDescriptor<FinanceAccountRecord>()) == 1)
        #expect(try target.context.fetchCount(FetchDescriptor<LocalTask>()) == 1)
        #expect(notes.folders().filter { $0.role == .brainDump }.count == 1)
        for record in source.files.records() { #expect(target.files.data(for: record.id) == source.files.data(for: record.id)) }
        let writes = db.writes
        await target.sync.sync()
        #expect(db.writes == writes)
    }

    @Test func mergesDisjointEditsAndDeletionsButRequiresAChoiceForConflicts() async throws {
        let db = Database()
        let a = try Device(db)
        let b = try Device(db)
        defer { a.cleanUp(); b.cleanUp() }
        a.context.insert(LocalTask(title: "First"))
        await a.sync.sync()
        await b.sync.sync()
        a.settings.focusWorkMinutes = 35
        b.settings.bufferMinutes = 17
        let task = try #require(b.context.fetch(FetchDescriptor<LocalTask>()).first)
        task.title = "Updated"
        await a.sync.sync()
        await b.sync.sync()
        await a.sync.sync()
        #expect(b.settings.focusWorkMinutes == 35 && a.settings.bufferMinutes == 17)
        let updated = try #require(a.context.fetch(FetchDescriptor<LocalTask>()).first)
        #expect(updated.title == "Updated")
        a.context.delete(updated)
        task.title = "Offline edit"
        await a.sync.sync()
        await b.sync.sync()
        #expect(b.sync.failure == .conflict)
        #expect(task.title == "Offline edit")
        await b.sync.sync(choice: .remote)
        #expect(b.sync.failure == nil)
        #expect(try b.context.fetchCount(FetchDescriptor<LocalTask>()) == 0)
    }

    @Test func offlineInstallNeverCreatesAnEmptyCloudAndAccountChangesStopUploads() async throws {
        let db = Database()
        let device = try Device(db, enabled: nil)
        let existing = try Device(db)
        defer { device.cleanUp(); existing.cleanUp() }
        db.offline = true
        await device.sync.sync()
        #expect(device.sync.failure == .unavailable && db.writes == 0)
        db.offline = false
        await device.sync.sync()
        #expect(!device.sync.enabled && db.writes == 0)
        await existing.sync.sync()
        db.owner = "other"
        existing.settings.bufferMinutes = 43
        await existing.sync.sync()
        #expect(existing.sync.failure == .accountChanged && db.writes == 1)
        db.owner = "first"
        db.snapshot = nil
        await existing.sync.sync()
        #expect(existing.sync.failure == .missingSnapshot && db.writes == 1)
    }

    @Test func unreadableAttachmentAndLockedNotesFailWithoutPartialImport() async throws {
        let db = Database()
        let source = try Device(db)
        let target = try Device(db, canProtect: false)
        defer { source.cleanUp(); target.cleanUp() }
        let note = NoteRecord(text: "Private")
        note.isLocked = true
        source.context.insert(note)
        source.settings.bufferMinutes = 47
        let attachment = try source.files.addData(Data([1, 2]), fileName: "note.pdf", type: .pdf, role: .plain, to: note.id)
        await source.sync.sync()
        await target.sync.sync()
        #expect(target.sync.failure == .protectionRequired)
        #expect(target.settings.bufferMinutes == 10)
        #expect(try target.context.fetchCount(FetchDescriptor<NoteRecord>()) == 0)
        try FileManager.default.removeItem(at: #require(source.files.url(for: attachment.id)))
        await source.sync.sync()
        #expect(source.sync.failure != nil && db.writes == 1)
    }
}
