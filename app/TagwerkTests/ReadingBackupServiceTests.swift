import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct ReadingBackupServiceTests {
    private let day = PlanDay(year: 2028, month: 2, day: 29)
    private let bytes = Data("Synthetic book contents".utf8)

    private func install(in library: BookLibrary, content: Data) throws -> ReadingBook {
        let copy = library.temporary()
        try content.write(to: copy)
        let book = ReadingBook(id: try BookPDF.digest(copy), title: "Test Island", pages: 24, last: 22,
                               chapters: [.init(title: "Arrival", start: 1)], position: .init(read: 0, next: day))
        try library.install(book, copy: copy)
        return book
    }

    private func service(_ store: ModelContainer, books: BookLibrary, failAlarms: Bool = false,
                         safetyDirectory: URL = URL.temporaryDirectory.appending(path: UUID().uuidString),
                         beforeAlarmRestore: @escaping @MainActor () -> Void = {}) throws -> BackupService {
        let settings = try AppSettings.current(in: store.mainContext)
        let service = BackupService(context: store.mainContext, settings: settings, keyStore: .inMemory(),
                                    safetyCopyDirectory: safetyDirectory, books: books,
                                    wakePlansRestorer: { _ in
                                        beforeAlarmRestore()
                                        if failAlarms { throw CocoaError(.fileWriteUnknown) }
                                    })
        let salt = Data(repeating: 3, count: 16)
        let key = BackupCrypto.deriveKey(password: "test password", salt: salt, iterations: 1_000)
        try service.enableEncryption(with: .init(key: key, salt: salt, iterations: 1_000))
        return service
    }

    @Test func encryptedRestoreKeepsOtherBooksAndReattachesOnlyIdenticalFiles() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = BookLibrary(folder: root.appending(path: "source"))
        let sourceStore = try ModelContainerFactory.make(inMemory: true)
        let writer = try service(sourceStore, books: source)
        let first = try install(in: source, content: bytes)
        try source.saveUpdate(first) { $0.recordSession(through: 7, on: day, calendar: .current, readingSeconds: 421) }
        let expected = try source.backupMetadata()
        let plain = try writer.makeBackupData()
        #expect(try writer.inspect(plain).readingLibrary == nil)
        #expect(plain.range(of: Data("Test Island".utf8)) == nil)
        #expect(plain.range(of: Data("readingSeconds".utf8)) == nil)
        let encrypted = try writer.makeBackupFile().data
        #expect(BackupCrypto.isEncrypted(encrypted))
        #expect(try writer.inspectFile(writer.makeSafetyCopyData()).readingLibrary == expected)
        let targetFolder = root.appending(path: "target")
        let target = BookLibrary(folder: targetFolder)
        let targetStore = try ModelContainerFactory.make(inMemory: true)
        let reader = try service(targetStore, books: target)
        let other = try install(in: target, content: Data("Different".utf8))
        let inspection = try reader.inspectFile(encrypted)
        #expect(inspection.readingLibrary == expected)
        try reader.restore(inspection)
        try reader.restore(inspection)
        #expect(target.books.count == 2)
        #expect(target.book(other.id) == other)
        #expect(target.book(first.id) == source.book(first.id))
        #expect(!target.stored(first.id))
        #expect(try BookLibrary(folder: targetFolder).backupMetadata() == target.backupMetadata())
        _ = try install(in: target, content: bytes)
        #expect(target.stored(first.id))
        #expect(target.book(first.id)?.position.read == 7)
        #expect(target.book(first.id)?.readingSeconds(on: day) == 421)
        #expect(target.book(first.id)?.history == [first.position])
        let beforeLegacy = try target.backupMetadata()
        try reader.restore(reader.inspect(plain))
        #expect(try target.backupMetadata() == beforeLegacy)
    }

    @Test func unreadableLibraryStopsRestoreBeforeTasksOrAlarmsChange() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = BookLibrary(folder: root.appending(path: "source"))
        let sourceStore = try ModelContainerFactory.make(inMemory: true)
        let writer = try service(sourceStore, books: source)
        _ = try install(in: source, content: bytes)
        let archive = try writer.makeBackupFile().data
        let folder = root.appending(path: "target")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "library.plist")
        let damaged = Data("invalid property list".utf8)
        try damaged.write(to: file)
        let target = try ModelContainerFactory.make(inMemory: true)
        target.mainContext.insert(LocalTask(title: "Keep this task"))
        try target.mainContext.save()
        let reader = try service(target, books: BookLibrary(folder: folder), failAlarms: true,
                                 safetyDirectory: root.appending(path: "safety"))
        let incoming = try reader.inspectFile(archive)
        let failure = BackupService.BackupError.readingLibraryUnavailable
        #expect(throws: failure) { try reader.makeBackupFile() }
        #expect(throws: failure) { try reader.saveSafetyCopy() }
        #expect(BackupSettingsView.performRestore(incoming, service: reader) == .stopped(BackupService.message(for: failure)))
        #expect(reader.safetyCopies().isEmpty)
        #expect(try reader.inspect(reader.makeBackupData()).readingLibrary == nil)
        #expect(throws: BackupService.BackupError.readingLibraryUnavailable) {
            try reader.restore(incoming)
        }
        #expect(try target.mainContext.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Keep this task"])
        #expect(try Data(contentsOf: file) == damaged)
    }

    @Test(arguments: [true, false])
    func restoredPauseOnlyReleasesReadingAfterAlarmCommit(failAlarms: Bool) async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let books = BookLibrary(folder: folder)
        let store = try ModelContainerFactory.make(inMemory: true)
        let clock = FocusTestClock()
        let activity = FakeFocusActivity()
        let notices = FakeFocusNotifications()
        let timer = FocusTimerModel(store: FocusStore(context: store.mainContext), settings: { .init() },
                                    activity: activity, notifications: notices, now: { clock.now }, wakesAtPhaseEnd: false)
        books.readingTimer = timer
        let book = try install(in: books, content: bytes)
        let backup = try service(store, books: books, failAlarms: failAlarms,
                                 safetyDirectory: folder.appending(path: "copies")) {
            #expect(books.activeIDs.contains(book.id))
            #expect(books.readingFocusID(for: book.id) == timer.session?.readingID && timer.isRunning)
        }
        let unchanged = try backup.inspectFile(backup.makeBackupFile().data)
        books.update(book, activate: false)
        let paused = try backup.inspectFile(backup.makeBackupFile().data)
        books.resume(book, on: day)
        try await books.startReading(book, on: day)
        clock.advance(minutes: 2)
        await timer.stop()
        try await books.startReading(book, on: day)
        let running = try #require(timer.session)
        let id = try #require(running.readingID)
        clock.advance(minutes: 1)
        // An encrypted import can run on a device whose automatic safety copy is plain.
        try backup.disableEncryption()
        if failAlarms {
            #expect(throws: BackupService.BackupError.wakePlansRestoreFailed) {
                try backup.restoreSavingSafetyCopy(paused)
            }
            await Task.yield()
            #expect(timer.session == running && activity.isActive && notices.pending != nil)
            #expect(BookLibrary(folder: folder).readingFocusID(for: book.id) == id)
            #expect(try timer.readingSeconds(for: id) == 120)
            try await books.finishReading(book, through: 3, on: day, calendar: .current)
            #expect(books.book(book.id)?.readingSeconds(on: day) == 180)
        } else {
            try backup.restore(unchanged)
            #expect(books.readingFocusID(for: book.id) == id && timer.session == running)
            #expect(try timer.readingSeconds(for: id) == 120)
            try backup.restoreSavingSafetyCopy(paused)
            await waitUntil { !timer.isRunning && !activity.isActive && notices.pending == nil }
            #expect(!timer.isRunning && !activity.isActive && notices.pending == nil)
            #expect(!books.activeIDs.contains(book.id) && books.readingFocusID(for: book.id) == nil)
            books.resume(book, on: day)
            try await books.startReading(book, on: day)
            #expect(timer.session?.readingID != id)
            await timer.stop()
        }
    }

    @Test(arguments: [true, false])
    func laterAlarmFailureRollsBackMetadataAndPreservesTheLocalPDF(explicitCopy: Bool) throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let books = BookLibrary(folder: folder)
        let store = try ModelContainerFactory.make(inMemory: true)
        let backup = try service(store, books: books, failAlarms: true)
        let original = try install(in: books, content: bytes)
        var incoming = try backup.inspectFile(backup.makeBackupFile().data)
        incoming.entities.wakePlans = [WakePlan(time: 420, date: Date(timeIntervalSince1970: 1_800_000_000))]
        try books.saveUpdate(original) { $0.recordSession(through: 5, on: day, calendar: .current) }
        let previous = try books.backupMetadata()
        store.mainContext.insert(LocalTask(title: "Only on this device"))
        try store.mainContext.save()
        let safety = explicitCopy ? try backup.makeSafetyCopyData() : nil
        #expect(throws: BackupService.BackupError.wakePlansRestoreFailed) {
            try backup.restore(incoming, recoveringFrom: safety)
        }
        #expect(try store.mainContext.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Only on this device"])
        #expect(try books.backupMetadata() == previous)
        #expect(try BookLibrary(folder: folder).backupMetadata() == previous)
        #expect(try Data(contentsOf: books.file(original.id)) == bytes)
    }
}
