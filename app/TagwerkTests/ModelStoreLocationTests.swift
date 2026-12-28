import Foundation
import SwiftData
import Testing
@testable import Tagwerk

/// Phase 4 adds an App Group; the SwiftData store must stay at its old place (no move, no apparent data loss).
struct ModelStoreLocationTests {
    @Test func persistentStore_staysOutOfTheAppGroupContainer() throws {
        let url = ModelContainerFactory.persistentConfiguration().url
        #expect(!url.path.contains("/Shared/AppGroup/"))
        #expect(!url.path.contains("/Group Containers/"))
        let applicationSupport = try #require(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        #expect(url.path.hasPrefix(applicationSupport.path))
    }

    @Test @MainActor func unversionedStore_opensUnderVersionedSchemaV1() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("legacy.store")
        do {
            let legacySchema = Schema(ModelContainerFactory.modelTypes)
            let legacyConfig = ModelConfiguration(schema: legacySchema, url: storeURL, cloudKitDatabase: .none)
            let legacy = try ModelContainer(for: legacySchema, configurations: legacyConfig)
            legacy.mainContext.insert(LocalTask(title: "Survives versioned migration"))
            try legacy.mainContext.save()
        }
        let versioned = try ModelContainerFactory.make(url: storeURL)
        let tasks = try versioned.mainContext.fetch(FetchDescriptor<LocalTask>())
        #expect(tasks.map(\.title) == ["Survives versioned migration"])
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
}
