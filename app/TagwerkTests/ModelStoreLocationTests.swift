import Foundation
import SQLite3
import SwiftData
import Testing
@testable import Tagwerk

/// Isolated legacy Build 18 schema fixture whose `AppSettings` physically omits all newly added
/// fallback and module-selection columns (`appleModelFallbackEnabled`, `moduleSetupVersion`,
/// `remoteModuleEnabled` … `bibleStudyModuleEnabled`).
private enum LegacyBuild18Schema: VersionedSchema {
    static let versionIdentifier = Schema.Version(0, 18, 0)

    static var models: [any PersistentModel.Type] {
        [AppSettings.self, LocalTask.self, NoteRecord.self]
    }

    @Model
    final class AppSettings {
        var workdayStartMinutes: Int = 540
        var workdayEndMinutes: Int = 1080
        var bufferMinutes: Int = 10
        var setupCompleted: Bool = false
        var noteLockEnabled: Bool = false
        var noteLockPrivateFolders: Bool = false
        var financeEnabled: Bool = false
        var adviceEnabled: Bool = false
        var bibleStudyOfferRaw: String = "routineEvening"
        var aiModelSlug: String? = nil

        init() {}
    }
}

/// Phase 4 adds an App Group; the SwiftData store must stay at its old place (no move, no apparent data loss).
struct ModelStoreLocationTests {
    @Test func persistentStore_staysOutOfTheAppGroupContainer() throws {
        let url = ModelContainerFactory.persistentConfiguration().url
        #expect(!url.path.contains("/Shared/AppGroup/"))
        #expect(!url.path.contains("/Group Containers/"))
        let applicationSupport = try #require(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        #expect(url.path.hasPrefix(applicationSupport.path))
    }

    @Test @MainActor func legacyBuild18StoreWithoutNewColumnsMigratesAndPreservesDataAndNoteProtection() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("build18.store")

        // 1. Write an authentic on-disk Build 18 SQLite store lacking all 11 newly added AppSettings columns.
        do {
            let legacySchema = Schema(versionedSchema: LegacyBuild18Schema.self)
            let legacyConfig = ModelConfiguration(schema: legacySchema, url: storeURL, cloudKitDatabase: .none)
            let legacyContainer = try ModelContainer(for: legacySchema, configurations: legacyConfig)
            let legacyContext = legacyContainer.mainContext

            let legacySettings = LegacyBuild18Schema.AppSettings()
            legacySettings.setupCompleted = true
            legacySettings.noteLockEnabled = true
            legacySettings.noteLockPrivateFolders = true
            legacySettings.financeEnabled = true
            legacySettings.adviceEnabled = true
            legacySettings.bibleStudyOfferRaw = "routineEvening"
            legacySettings.bufferMinutes = 25
            legacyContext.insert(legacySettings)

            legacyContext.insert(LocalTask(title: "Alt-Aufgabe Build 18"))
            let lockedNote = NoteRecord(text: "Geschützte Build-18-Notiz")
            lockedNote.isLocked = true
            legacyContext.insert(lockedNote)
            try legacyContext.save()
        }

        // 2. Verify on raw SQLite that the new columns physically do not exist before migration.
        let legacyColumns = try Self.tableColumns(in: storeURL, table: "ZAPPSETTINGS")
        #expect(!legacyColumns.contains("ZAPPLEMODELFALLBACKENABLED"))
        #expect(!legacyColumns.contains("ZMODULESETUPVERSION"))
        #expect(!legacyColumns.contains("ZREMOTEMODULEENABLED"))
        #expect(!legacyColumns.contains("ZNOTESMODULEENABLED"))

        // 3. Reopen the exact on-disk file with the current TagwerkSchemaV1 container (no reset, no recovery).
        let upgraded = try ModelContainerFactory.make(url: storeURL)
        let context = upgraded.mainContext

        let tasks = try context.fetch(FetchDescriptor<LocalTask>())
        #expect(tasks.map(\.title) == ["Alt-Aufgabe Build 18"])

        let notes = try context.fetch(FetchDescriptor<NoteRecord>())
        #expect(notes.count == 1)
        #expect(notes.first?.text == "Geschützte Build-18-Notiz")
        #expect(notes.first?.isLocked == true)

        let settings = try AppSettings.current(in: context)
        #expect(settings.setupCompleted)
        #expect(settings.noteLockEnabled)
        #expect(settings.noteLockPrivateFolders)
        #expect(settings.financeEnabled)
        #expect(settings.adviceEnabled)
        #expect(settings.bufferMinutes == 25)
        #expect(settings.appleModelFallbackEnabled)
        #expect(settings.moduleSetupVersion == 0)

        // 4. Existing-install classification upgrades cleanly without forcing fresh onboarding.
        let modules = ModuleController(settings: settings, context: context)
        modules.classifyInitialInstall(freshInstall: false)
        #expect(!modules.needsInitialSelection)
        #expect(settings.moduleSetupVersion == 2)
        #expect(modules.isEnabled(.remote))
        #expect(modules.isEnabled(.notes))
        #expect(modules.isEnabled(.finance))
        #expect(modules.isEnabled(.advice))
        #expect(modules.isEnabled(.bibleStudy))
    }

    @Test func storeRecovery_archivesSidecarsAndAllowsFreshStore() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("broken.store")
        let walURL = URL(fileURLWithPath: storeURL.path + "-wal")
        try Data("corrupted".utf8).write(to: storeURL)
        try Data("wal".utf8).write(to: walURL)

        let export = try StoreRecovery.prepareExportFolder(storeURL: storeURL, into: directory)
        #expect(FileManager.default.fileExists(atPath: export.appendingPathComponent("broken.store").path))
        #expect(FileManager.default.fileExists(atPath: export.appendingPathComponent("broken.store-wal").path))

        let archive = try #require(try StoreRecovery.archiveAndReset(storeURL: storeURL, recoveryRoot: directory.appendingPathComponent("recovery")))
        #expect(!FileManager.default.fileExists(atPath: storeURL.path))
        #expect(!FileManager.default.fileExists(atPath: walURL.path))
        #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent("broken.store").path))

        let fresh = try ModelContainerFactory.make(url: storeURL)
        #expect(try fresh.mainContext.fetchCount(FetchDescriptor<LocalTask>()) == 0)
    }

    private static func tableColumns(in storeURL: URL, table: String) throws -> Set<String> {
        var db: OpaquePointer?
        guard sqlite3_open_v2(storeURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            throw CocoaError(.fileReadCorruptFile)
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw CocoaError(.fileReadCorruptFile)
        }
        defer { sqlite3_finalize(stmt) }
        var columns: Set<String> = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let name = sqlite3_column_text(stmt, 1) {
                columns.insert(String(cString: name).uppercased())
            }
        }
        return columns
    }
}
