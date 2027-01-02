import AIKit
import Foundation
import RemindersKit
import UniformTypeIdentifiers
import UIKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct CloudSyncTests {
    @MainActor
    final class Database: CloudDatabase {
        var owner = "first"
        var snapshot: CloudSnapshot?
        var files: [UUID: Data] = [:]
        var offline = false
        var accountChecks = 0
        var writes = 0
        var readerCeiling: Int? = nil
        var assetOperations = 0
        var publishAttempts = 0
        var rejectStagedPublish = false
        var losePublishResponse = false
        var stagedURLs: [URL] = []
        var afterNextLoad: (() -> Void)?
        var afterNextDownload: (() -> Void)?
        var afterNextPublish: (() -> Void)?

        func account() async throws -> String {
            accountChecks += 1
            if offline { throw CloudFailure.unavailable }
            return owner
        }

        func load() async throws -> CloudSnapshot? {
            // Model the version check in the released reader before returning
            // any rows to reconciliation. Build 23 accepts only version 1.
            if let readerCeiling, let snapshot {
                let payload = try PropertyListEncoder().encode(snapshot)
                let decoded = try PropertyListDecoder().decode(CloudSnapshot.self, from: payload)
                guard (1...readerCeiling).contains(decoded.version) else { throw CloudFailure.newerVersion }
            }
            let loaded = snapshot
            let action = afterNextLoad
            afterNextLoad = nil
            action?()
            return loaded
        }

        func removeAsset(_ id: UUID, account: String) async throws {
            guard owner == account else { throw CloudFailure.accountChanged }
            assetOperations += 1
            files[id] = nil
        }

        func download(_ id: UUID, to destination: URL) async throws {
            assetOperations += 1
            guard let file = files[id] else { throw CloudFailure.invalidData }
            try file.write(to: destination)
            let action = afterNextDownload
            afterNextDownload = nil
            action?()
        }

        func publish(_ value: CloudSnapshot, uploads: [UUID: URL], replacing previous: CloudSnapshot?,
                     account: String) async throws {
            publishAttempts += 1
            guard account == owner, previous == snapshot else { throw CloudFailure.changed }
            stagedURLs = Array(uploads.values)
            let staged = try uploads.mapValues { try Data(contentsOf: $0) }
            files.merge(staged) { _, uploaded in uploaded }
            guard !rejectStagedPublish else { throw CloudFailure.unavailable }
            snapshot = try CloudSnapshot.decode(PropertyListEncoder().encode(value))
            writes += 1
            if losePublishResponse { throw CloudFailure.unavailable }
            let action = afterNextPublish
            afterNextPublish = nil
            action?()
        }
    }

    @MainActor
    final class Device {
        let container: ModelContainer
        let settings: AppSettings
        let store: CloudLocalStore
        let decisionLock: DecisionLock
        let files: NoteAttachmentStore
        let sync: CloudSync
        let experiments: ExperimentStore
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = UUID().uuidString
        var context: ModelContext { container.mainContext }

        init(_ database: Database, enabled: Bool? = nil, canProtect: Bool = true,
             freshInstall: Bool = true, onDisk: Bool = false) throws {
            if onDisk {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                container = try ModelContainerFactory.make(url: directory.appending(path: "synthetic.store"))
            } else {
                container = try ModelContainerFactory.make(inMemory: true)
            }
            let context = container.mainContext
            settings = try AppSettings.current(in: context)
            settings.migrateVoiceAnswerLanguageIfNeeded()
            files = NoteAttachmentStore(context: context, directory: directory.appending(path: "files"))
            let lock = DecisionLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
            decisionLock = lock
            store = CloudLocalStore(context: context, settings: settings, attachments: files,
                                    decisionsChanged: { lock.externalChange() }, canProtect: { canProtect })
            let defaults = try #require(UserDefaults(suiteName: suite))
            if let enabled { defaults.set(enabled, forKey: "tagwerk.cloud.enabled") }
            experiments = ExperimentSamples.open(container)
            sync = CloudSync(local: store, database: database, defaults: defaults,
                             checkpointURL: directory.appending(path: "checkpoint"), freshInstall: freshInstall,
                             refresh: { [experiments] in experiments.reload() })
        }

        func cleanUp() {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func installBook(_ title: String, in library: BookLibrary) throws -> ReadingBook {
        let copy = library.temporary()
        try Data(title.utf8).write(to: copy)
        let day = PlanDay(year: 2026, month: 12, day: 31)
        let book = ReadingBook(id: try BookPDF.digest(copy), title: title, pages: 24, last: 24,
                               chapters: [.init(title: "Chapter", start: 1)], position: .init(read: 0, next: day))
        try library.install(book, copy: copy)
        return book
    }

    @Test(arguments: [true, false])
    func legacyBookManifestAndOfflinePauseMigrateWithoutReplacingAssets(pauseOffline: Bool) async throws {
        struct LegacyLibrary: Encodable {
            let books: [String: ReadingBook]
            let active: String?
            let owner: String
            let baseline: CloudRows
            let files: [String: UUID]
            let cleanup: Set<UUID> = []
        }

        let db = Database()
        let device = try Device(Database())
        defer { device.cleanUp() }
        let folder = device.directory.appending(path: "library")
        let seed = BookLibrary(folder: folder)
        var alpha = try installBook("Alpha", in: seed)
        let beta = try installBook("Beta", in: seed)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let first = "BookFile/" + alpha.id
        let second = "BookFile/" + beta.id
        let assets = [first: UUID(), second: UUID()]
        var old = CloudSnapshot(rows: ["library/version": Data([1]), "library/active": Data(alpha.id.utf8),
                                      first: try encoder.encode(alpha), second: try encoder.encode(beta)], files: assets)
        let local = LegacyLibrary(books: [alpha.id: alpha, beta.id: beta], active: pauseOffline ? nil : alpha.id,
                                  owner: db.owner, baseline: old.rows.mapValues(CloudSnapshot.digest), files: assets)
        try PropertyListEncoder().encode(local).write(to: folder.appending(path: "library.plist"))
        for (key, asset) in assets { db.files[asset] = Data((key == first ? "Alpha" : "Beta").utf8) }
        alpha.recordSession(through: 8, on: alpha.position.next, calendar: .tagwerk)
        old.rows[first] = try encoder.encode(alpha)
        db.snapshot = old

        let library = BookLibrary(folder: folder)
        library.connect(db, cloud: device.sync)
        library.requestSync()
        await library.waitForSync()
        #expect(library.review == nil && library.syncError == nil && !library.pending)
        #expect(library.activeIDs == (pauseOffline ? [] : Set([alpha.id])))
        #expect(library.book(alpha.id) == alpha)
        #expect(library.book(beta.id) == beta)
        let current = try #require(db.snapshot)
        #expect(current.files == assets)
        #expect(current.rows["library/version"] == Data([2]))
        #expect(current.rows["library/active"] == nil)
        #expect(current.rows["library/activeIDs"] == (try encoder.encode(library.activeIDs.sorted())))
        let restored = BookLibrary(folder: folder)
        #expect(try restored.snapshot() == library.snapshot())
        #expect(restored.uploaded(alpha.id) && restored.stored(alpha.id) && !restored.pending)
        library.requestSync()
        await library.waitForSync()
        #expect(db.writes == 1)
    }

    @Test func independentImportsPausesAndProgressMergeByBook() async throws {
        let db = Database()
        let first = try Device(Database())
        let second = try Device(Database())
        defer { first.cleanUp(); second.cleanUp() }
        let left = BookLibrary(folder: first.directory.appending(path: "library"))
        let right = BookLibrary(folder: second.directory.appending(path: "library"))
        let alpha = try installBook("Alpha", in: left)
        let beta = try installBook("Beta", in: right)
        left.connect(db, cloud: first.sync)
        right.connect(db, cloud: second.sync)
        left.requestSync()
        await left.waitForSync()
        right.requestSync()
        await right.waitForSync()
        left.requestSync()
        await left.waitForSync()
        #expect(left.activeIDs == [alpha.id, beta.id])
        #expect(try left.snapshot() == right.snapshot())
        let assets = try #require(db.snapshot?.files)
        #expect(assets.count == 2)

        left.update(alpha, activate: false)
        await left.waitForSync()
        // The second device has not seen the pause. Its independent progress must survive.
        right.update(alpha) { $0.recordSession(through: 8, on: alpha.position.next, calendar: .tagwerk, readingSeconds: 731) }
        right.update(beta, activate: false)
        await right.waitForSync()
        #expect(right.activeIDs.isEmpty && right.review == nil)
        left.requestSync()
        await left.waitForSync()
        let progressed = try #require(left.book(alpha.id))
        #expect(progressed.position.read == 8 && progressed.history == [alpha.position])
        #expect(progressed.readingSeconds(on: alpha.position.next) == 731)
        #expect(left.activeIDs.isEmpty)
        left.resume(progressed, on: alpha.position.next)
        await left.waitForSync()
        right.resume(beta, on: beta.position.next)
        await right.waitForSync()
        #expect(right.activeIDs == [alpha.id, beta.id])
        #expect(db.snapshot?.files == assets)
        right.update(beta, delete: true)
        await right.waitForSync()
        left.requestSync()
        await left.waitForSync()
        #expect(left.activeBooks == [progressed])
        #expect(left.book(beta.id) == nil)
        #expect(left.stored(alpha.id) && left.uploaded(alpha.id))
        #expect(db.files.count == 1)
        #expect(try left.snapshot() == right.snapshot())
    }

    @Test(arguments: [true, false])
    func deleteAgainstPauseOrProgressKeepsBothRowsOfSurvivingBook(pause: Bool) async throws {
        let db = Database()
        let first = try Device(Database())
        let second = try Device(Database())
        defer { first.cleanUp(); second.cleanUp() }
        let source = BookLibrary(folder: first.directory.appending(path: "library"))
        let target = BookLibrary(folder: second.directory.appending(path: "library"))
        let book = try installBook("Alpha", in: source)
        let other = try installBook("Beta", in: source)
        source.connect(db, cloud: first.sync)
        target.connect(db, cloud: second.sync)
        source.requestSync()
        await source.waitForSync()
        target.requestSync()
        await target.waitForSync()
        if pause {
            source.update(book, activate: false)
        } else {
            source.update(book) { $0.recordSession(through: 8, on: book.position.next, calendar: .tagwerk) }
        }
        await source.waitForSync()
        let confirmed = db.snapshot
        target.update(book, delete: true)
        await target.waitForSync()
        let conflict = try #require(target.conflict)
        #expect(conflict.bookIDs == [book.id])
        #expect(conflict.local.books[book.id] == nil)
        #expect(try conflict.remote == source.snapshot())
        #expect(db.snapshot == confirmed)
        target.requestSync(CloudResolution(review: conflict.review, choice: .remote))
        await target.waitForSync()
        #expect(target.review == nil && !target.pending)
        #expect(try source.snapshot() == target.snapshot())
        #expect(target.activeIDs.contains(book.id) == !pause)
        #expect(target.activeIDs.contains(other.id))
        #expect(db.snapshot == confirmed)
        #expect(db.files.count == 2)
    }

    @Test func confirmedRemoteDeletionSurvivesConcurrentPauseOfAnotherBook() async throws {
        let db = Database()
        let first = try Device(Database())
        let second = try Device(Database())
        defer { first.cleanUp(); second.cleanUp() }
        let source = BookLibrary(folder: first.directory.appending(path: "library"))
        let target = BookLibrary(folder: second.directory.appending(path: "library"))
        source.connect(db, cloud: first.sync)
        target.connect(db, cloud: second.sync)
        let book = try installBook("Alpha", in: source)
        await source.waitForSync()
        target.requestSync()
        await target.waitForSync()
        source.update(book, delete: true)
        await source.waitForSync()
        target.update(book) { $0.recordSession(through: 8, on: book.position.next, calendar: .tagwerk) }
        let other = try installBook("Beta", in: target)
        await target.waitForSync()
        let review = try #require(target.review)
        db.afterNextPublish = { target.update(other, activate: false) }
        target.requestSync(CloudResolution(review: review, choice: .remote))
        await target.waitForSync()
        #expect(target.syncError == nil && target.review == nil && !target.pending)
        #expect(target.book(book.id) == nil && target.activeIDs.isEmpty)
        #expect(target.book(other.id) == other && target.uploaded(other.id))
        source.requestSync()
        await source.waitForSync()
        #expect(try source.snapshot() == target.snapshot())
        #expect(db.files.count == 1)
    }

    @Test(arguments: [false, true])
    func remoteDeletionAndMissingFilePreserveLocalProgressUntilReimport(concurrentPause: Bool) async throws {
        let db = Database()
        let first = try Device(Database())
        let second = try Device(Database())
        defer { first.cleanUp(); second.cleanUp() }
        let source = BookLibrary(folder: first.directory.appending(path: "library"))
        let target = BookLibrary(folder: second.directory.appending(path: "library"))
        source.connect(db, cloud: first.sync)
        target.connect(db, cloud: second.sync)
        let book = try installBook("Alpha", in: source)
        await source.waitForSync()
        target.requestSync()
        await target.waitForSync()
        #expect(!target.stored(book.id))
        source.update(book, delete: true)
        await source.waitForSync()
        #expect(db.files.isEmpty)
        target.update(book) { $0.recordSession(through: 8, on: book.position.next, calendar: .tagwerk) }
        await target.waitForSync()
        let local = try target.snapshot()
        let other: ReadingBook
        if concurrentPause {
            other = try installBook("Beta", in: target)
            await target.waitForSync()
            db.afterNextPublish = { target.update(other, activate: false) }
        } else {
            let review = try #require(target.review)
            let writes = db.writes
            target.requestSync(CloudResolution(review: review, choice: .local))
            await target.waitForSync()
            #expect(db.writes == writes && target.syncError == nil)
            #expect(try target.snapshot() == local)
            other = try installBook("Beta", in: target)
        }
        if concurrentPause {
            let review = try #require(target.review)
            target.requestSync(CloudResolution(review: review, choice: .local))
        }
        await target.waitForSync()
        #expect(target.review == nil && target.syncError == nil)
        #expect(target.activeIDs.contains(other.id) == !concurrentPause)
        #expect(target.uploaded(other.id) && !target.uploaded(book.id))
        #expect(db.files.count == 1 && target.hasPlansAwaitingPDF)
        let copy = target.temporary()
        try Data("Alpha".utf8).write(to: copy)
        var scanned = book
        scanned.title = ""
        scanned.chapters[0].title = ""
        try target.install(scanned, copy: copy)
        await target.waitForSync()
        #expect(target.syncError == nil && !target.pending && !target.hasPlansAwaitingPDF)
        source.requestSync()
        await source.waitForSync()
        #expect(try source.snapshot() == target.snapshot())
        #expect(source.book(book.id) == local.books[book.id])
        #expect(source.book(book.id)?.position.read == 8)
        #expect(db.files.count == 2)
    }

    @Test func pauseDuringInitialUploadSurvivesAcknowledgementAndRelaunch() async throws {
        let db = Database()
        let device = try Device(Database())
        defer { device.cleanUp() }
        let folder = device.directory.appending(path: "library")
        let library = BookLibrary(folder: folder)
        let alpha = try installBook("Alpha", in: library)
        let beta = try installBook("Beta", in: library)
        library.connect(db, cloud: device.sync)
        db.afterNextPublish = { library.update(alpha, activate: false) }
        library.requestSync()
        await library.waitForSync()
        let restored = BookLibrary(folder: folder)
        #expect(restored.activeBooks == [beta])
        #expect(restored.book(alpha.id) == alpha)
        #expect(db.files.count == 2 && db.writes == 2)
        #expect(!restored.pending && library.review == nil)
        #expect(db.snapshot?.rows["library/activeIDs"] == (try JSONEncoder().encode([beta.id])))
    }

    @Test func malformedAndFutureSelectionsCannotReplaceLocalBooks() async throws {
        let db = Database()
        let device = try Device(Database())
        defer { device.cleanUp() }
        let library = BookLibrary(folder: device.directory.appending(path: "library"))
        let book = try installBook("Alpha", in: library)
        library.connect(db, cloud: device.sync)
        for version in [2, 3] {
            db.snapshot = CloudSnapshot(rows: ["library/version": Data([UInt8(version)])])
            library.requestSync()
            await library.waitForSync()
            #expect(library.syncError != nil && db.writes == 0)
            #expect(library.activeBooks == [book] && library.stored(book.id))
        }
    }

    @Test func staleBookResolutionCannotOverwriteNewerProgress() async throws {
        let db = Database()
        let first = try Device(Database())
        let second = try Device(Database())
        defer { first.cleanUp(); second.cleanUp() }
        let source = BookLibrary(folder: first.directory.appending(path: "library"))
        let target = BookLibrary(folder: second.directory.appending(path: "library"))
        source.connect(db, cloud: first.sync)
        target.connect(db, cloud: second.sync)
        let file = source.temporary()
        try Data("Synthetic chapter".utf8).write(to: file)
        let day = PlanDay(year: 2026, month: 12, day: 31)
        let item = ReadingBook(id: try BookPDF.digest(file), title: "Test", pages: 48, last: 48,
                               chapters: [.init(title: "Test", start: 1)], position: .init(read: 0, next: day))
        try source.install(item, copy: file)
        await source.waitForSync()
        target.requestSync()
        await target.waitForSync()
        source.update(item) { $0.position.read = 4 }
        await source.waitForSync()
        target.update(item) { $0.position.read = 8 }
        await target.waitForSync()
        let oldReview = try #require(target.review)
        let firstEdit = try #require(source.active)
        source.update(firstEdit) { $0.position.read = 12 }
        await source.waitForSync()
        let writes = db.writes
        target.requestSync(CloudResolution(review: oldReview, choice: .local))
        await target.waitForSync()
        #expect(db.writes == writes)
        #expect(target.active?.position.read == 8)
        let refreshed = try #require(target.review)
        #expect(!refreshed.matches(oldReview))
        target.requestSync(CloudResolution(review: refreshed, choice: .remote))
        await target.waitForSync()
        #expect(target.active?.position.read == 12)
    }

    @Test func threeChapterPDFSyncsItsPlanAndReturnsCompletedSessionToImporter() async throws {
        let database = Database()
        let first = try Device(Database())
        let second = try Device(Database())
        defer { first.cleanUp(); second.cleanUp() }
        let source = BookLibrary(folder: first.directory.appending(path: "library"))
        let target = BookLibrary(folder: second.directory.appending(path: "library"))
        source.connect(database, cloud: first.sync)
        target.connect(database, cloud: second.sync)

        let pdf = first.directory.appending(path: "Voyage.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 500))
        try renderer.writePDF(to: pdf) { context in
            for line in ["Chapter 1 Port", "Ship", "Chapter 2 Sea", "Wind", "Chapter 3 Island", "Beach"] {
                context.beginPage()
                (line as NSString).draw(at: CGPoint(x: 30, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 16)])
            }
        }
        let day = PlanDay(year: 2026, month: 12, day: 31)
        let copy = source.temporary()
        var book = try BookPDF.scan(pdf, to: copy, day: day)
        #expect(book.chapters.map(\.start) == [1, 3, 5])
        #expect(book.chapters.allSatisfy { $0.inferred })
        book.position.budget = 2
        book.position.minutesPerPage = 7
        try source.install(book, copy: copy)
        await source.waitForSync()
        let key = "BookFile/" + book.id
        let manifest = try #require(database.snapshot)
        let metadata = try #require(manifest.rows[key])
        #expect(try JSONDecoder().decode(ReadingBook.self, from: metadata) == book)
        let asset = try #require(manifest.files[key])
        let originalPDF = try Data(contentsOf: pdf)
        #expect(database.files[asset] == originalPDF)

        target.requestSync()
        await target.waitForSync()
        let received = try #require(target.active)
        #expect(received == book)
        #expect(received.sessions == [1...2, 3...4, 5...6])
        #expect(!target.stored(book.id))
        try await target.download(book.id)
        let downloadedPDF = try Data(contentsOf: target.file(book.id))
        #expect(downloadedPDF == originalPDF)
        let session = try #require(received.excerpt(on: day))
        target.update(received) {
            $0.recordSession(through: session.upperBound, on: day, calendar: .tagwerk)
        }
        await target.waitForSync()
        source.requestSync()
        await source.waitForSync()
        let restored = BookLibrary(folder: first.directory.appending(path: "library"))
        let result = try #require(restored.active)
        #expect(result == target.active)
        #expect(result.chapters == book.chapters)
        #expect(result.position.read == 2)
        #expect(result.position.next == PlanDay(year: 2027, month: 1, day: 1))
        #expect(result.history == [book.position])
        #expect(result.sessions == [3...4, 5...6])
        #expect(database.snapshot?.files[key] == asset)
        #expect(database.files.count == 1)
    }

    @Test func restoredPlansWithoutPDFsDoNotBlockOtherUploadsAndRejoinAfterImport() async throws {
        let db = Database()
        let device = try Device(Database())
        defer { device.cleanUp() }
        let source = BookLibrary(folder: device.directory.appending(path: "source"))
        let old = try installBook("Island", in: source)
        try source.saveUpdate(old) { $0.recordSession(through: 7, on: old.position.next, calendar: .tagwerk) }
        let library = BookLibrary(folder: device.directory.appending(path: "library"))
        library.connect(db, cloud: device.sync)
        try library.stageMetadataRestore(source.backupMetadata()).commit()
        let other = try installBook("Coast", in: library)
        await library.waitForSync()
        #expect(library.uploaded(other.id))
        #expect(!library.uploaded(old.id))
        #expect(library.book(old.id)?.position.read == 7)
        #expect(!library.pending)
        _ = try installBook("Island", in: library)
        await library.waitForSync()
        #expect(library.uploaded(old.id))
        #expect(library.activeIDs == [old.id, other.id])
        let data = try #require(db.snapshot?.rows["BookFile/" + old.id])
        #expect(try JSONDecoder().decode(ReadingBook.self, from: data) == source.book(old.id))
    }

    @Test func bookQuotesSyncAsOneSearchableFreeNoteAcrossTitleChanges() async throws {
        let db = Database()
        let first = try Device(db)
        let second = try Device(db)
        defer { first.cleanUp(); second.cleanUp() }
        let library = BookLibrary(folder: first.directory.appending(path: "library"))
        var book = try installBook("Island", in: library)
        let source = NoteStore(context: first.context)
        let target = NoteStore(context: second.context)
        let passage = try #require(BookPassage(text: "Harbor [west]\n> Coast", pages: 4...4))
        let id = try #require(source.appendQuote(passage, to: book))
        #expect(id == book.noteID)
        await first.sync.sync()
        await second.sync.sync()
        let note = try #require(target.note(id: id))
        #expect(note.kind == .free && note.bookKey == book.noteKey)
        let result = AppEnvironment.searchItem(for: note, folderNames: [:])
        #expect(result.text.contains("Harbor [west]"))
        #expect(result.text.contains(passage.reference))
        let original = note.text
        book.title = "Renamed"
        let next = try #require(BookPassage(text: "Lighthouse", pages: 6...7))
        #expect(target.appendQuote(next, to: book) == id)
        #expect(target.count == 1)
        #expect(note.text.hasPrefix(original))
        await second.sync.sync()
        await first.sync.sync()
        let returned = try #require(source.note(id: id))
        #expect(returned.text == note.text)
        #expect(returned.text.contains(next.reference))
        #expect(returned.text.contains("Lighthouse"))
        #expect(db.files.isEmpty)
    }

    @Test func privateBooksDownloadOnDemandAndRetainProgress() async throws {
        let db = Database()
        let first = try Device(Database())
        let second = try Device(Database())
        defer { first.cleanUp(); second.cleanUp() }
        let source = BookLibrary(folder: first.directory.appending(path: "library"))
        let target = BookLibrary(folder: second.directory.appending(path: "library"))
        source.connect(db, cloud: first.sync)
        target.connect(db, cloud: second.sync)
        let file = source.temporary()
        try Data("Synthetic book".utf8).write(to: file)
        let day = PlanDay(year: 2026, month: 12, day: 31)
        let item = ReadingBook(id: try BookPDF.digest(file), title: "Insellicht", pages: 48, last: 48,
                               chapters: [.init(title: "Ankunft", start: 1)], position: .init(read: 8, next: day))
        try source.install(item, copy: file)
        await source.waitForSync()
        #expect(source.uploaded(item.id))
        target.requestSync()
        await target.waitForSync()
        #expect(target.active == item)
        #expect(!target.stored(item.id))
        try await target.download(item.id)
        #expect(target.stored(item.id))
        source.update(item) { book in
            book.change { $0.next = day.adding(days: 3, calendar: .tagwerk) }
        }
        await source.waitForSync()
        target.requestSync()
        await target.waitForSync()
        #expect(target.active?.position.read == 8)
        #expect(target.active?.position.next == PlanDay(year: 2027, month: 1, day: 3))
        #expect(db.files.count == 1)
        let originalFiles = db.snapshot?.files
        try source.saveReaderPage(12, for: item, replacing: nil)
        await source.waitForSync()
        target.requestSync()
        await target.waitForSync()
        #expect(target.active?.lastViewedPage == 12)
        #expect(target.active?.position.read == 8)
        #expect(db.snapshot?.files == originalFiles)
        let changed = try #require(target.active)
        target.update(changed, delete: true)
        await target.waitForSync()
        source.requestSync()
        await source.waitForSync()
        #expect(db.files.isEmpty)
        #expect(source.books.isEmpty)
        #expect(!source.stored(item.id))
    }

    @Test(arguments: [true, false])
    func firstSyncPublishesLocalChangesWithoutEnablingByHand(freshInstall: Bool) async throws {
        let db = Database()
        let source = try Device(db, freshInstall: freshInstall)
        let target = try Device(db)
        defer { source.cleanUp(); target.cleanUp() }
        #expect(source.sync.enabled)
        source.context.insert(LocalTask(title: "Offline task"))
        db.offline = true
        await source.sync.sync()
        #expect(source.sync.failure == .unavailable && source.sync.enabled)
        #expect(db.writes == 0 && db.snapshot == nil)
        db.offline = false
        await source.sync.sync()
        #expect(source.sync.failure == nil && source.sync.lastSync != nil)
        #expect(db.writes == 1)
        await target.sync.sync()
        #expect(target.sync.enabled && target.sync.failure == nil)
        let restored = try target.context.fetch(FetchDescriptor<LocalTask>())
        #expect(restored.map(\.title) == ["Offline task"])
        #expect(db.writes == 1)
    }

    @Test func optingOutSurvivesRelaunchAndPreventsCloudAccess() async throws {
        let db = Database()
        let source = try Device(db, enabled: true)
        let target = try Device(db)
        defer { source.cleanUp(); target.cleanUp() }
        source.context.insert(LocalTask(title: "Remote task"))
        await source.sync.sync()
        try #require(db.snapshot != nil)
        let checks = db.accountChecks
        target.sync.setEnabled(false)
        await target.sync.sync()
        let defaults = try #require(UserDefaults(suiteName: target.suite))
        let restarted = CloudSync(local: target.store, database: db, defaults: defaults,
                                  checkpointURL: target.directory.appending(path: "checkpoint"), freshInstall: false)
        #expect(!restarted.enabled)
        await restarted.sync()
        #expect(db.accountChecks == checks && db.writes == 1)
        #expect(try target.context.fetchCount(FetchDescriptor<LocalTask>()) == 0)
    }

    @Test func chatGrantsSurviveRelaunchButStayOffTheRestoredInstallation() async throws {
        let db = Database()
        let source = try Device(db)
        let target = try Device(db)
        defer { source.cleanUp(); target.cleanUp() }
        let defaults = try #require(UserDefaults(suiteName: source.suite))
        let original = ChatSharing(defaults: defaults)
        for area in [ChatArea.calendar, .notes] {
            original.begin("Synthetic request")
            let grant = Task { await original.authorize(area, detail: "Read") }
            defer { grant.cancel() }
            for _ in 0..<500 where original.pending == nil { await Task.yield() }
            let request = try #require(original.pending)
            original.answer(.always, id: request.id)
            #expect(await grant.value)
        }
        let relaunched = ChatSharing(defaults: defaults)
        try #require(relaunched.allowed == [.calendar, .notes])
        relaunched.begin("Read calendar")
        #expect(await relaunched.authorize(.calendar, detail: "Today"))
        #expect(relaunched.pending == nil)

        source.settings.noteAssistantConsent = true
        let notes = NoteStore(context: source.context, attachments: source.files)
        notes.ensureDefaultFolders()
        let ordinary = try #require(notes.create(text: "Synthetic ordinary note"))
        let locked = try #require(notes.create(text: "Synthetic protected note"))
        notes.setLocked([locked.id], true)
        source.settings.noteLockEnabled = true
        let journal = notes.ensureJournalFolder()
        // The editor disallows children of system folders. A restored store may still contain one.
        let child = NoteFolderRecord(name: "Private subtree", parentID: journal.id, order: 0)
        source.context.insert(child)
        notes.save()
        let dream = try #require(notes.folder(role: .dreamLog))
        let privateFolders = [journal, child, notes.ensureBibleStudyFolder(), dream]
        let excluded = try privateFolders.map { folder in
            try #require(notes.create(text: "Excluded marker", folderID: folder.id))
        }
        await source.sync.sync()
        try #require(source.sync.failure == nil && db.snapshot != nil)
        await target.sync.sync()
        try #require(target.sync.failure == nil)
        let authenticator = FakeDeviceOwnerAuthenticator()
        let env = try AppEnvironment(modelContainer: target.container, notificationCenter: FakeNotificationCenter(),
                                     health: FakeHealthStore(), reminderStore: InMemoryReminderStore(lists: [], records: []),
                                     deviceOwnerAuthenticator: authenticator)
        try #require(env.notes.note(id: ordinary.id)?.text == ordinary.text)
        try #require(env.settings.noteLockEnabled && env.notes.note(id: locked.id)?.isLocked == true)
        try #require(env.notes.folder(id: child.id)?.parentID == journal.id)
        for note in excluded {
            let restored = try #require(env.notes.note(id: note.id))
            try #require(restored.text == note.text && restored.folderID == note.folderID)
        }
        let restoredDefaults = try #require(UserDefaults(suiteName: target.suite))
        let sharing = ChatSharing(defaults: restoredDefaults)
        try #require(!env.settings.noteAssistantConsent && sharing.allowed.isEmpty)
        let fake = FakePlanResponder()
        let model = AssistantModel(responder: fake, sharing: sharing, tools: env.assistant.tools,
                                   model: { "test" }, store: ChatStore(context: target.context), planning: env.planning)
        model.authorizeNoteRead = env.assistant.authorizeNoteRead
        model.hasNoteConsent = env.assistant.hasNoteConsent
        model.noteTools = env.assistant.noteTools
        model.open(note: ordinary.id)
        #expect(!model.isPresented && !model.tools.offersNotes)
        env.settings.noteAssistantConsent = true
        try #require(await env.noteLock.unlock(reason: "Test session"))
        let unlocked = authenticator.prompts
        model.open(notes: nil)
        fake.enqueueEvents([.functionCall(callID: "list", name: "list_notes",
                                          arguments: #"{"folder_id":null,"query":null}"#), .completed(usage: nil)])
        fake.enqueue("Summary")
        let turn = Task { await model.send("List notes") }
        defer { turn.cancel() }
        for _ in 0..<500 where sharing.pending == nil { await Task.yield() }
        let prompt = try #require(sharing.pending)
        try #require(prompt.area == .notes && fake.calls.count == 1)
        #expect(!String(describing: fake.calls[0].input).contains(ordinary.text))
        sharing.answer(.always, id: prompt.id)
        await turn.value
        try #require(fake.calls.count == 2)
        let payload = String(describing: fake.calls[1].input)
        #expect(payload.contains(ordinary.text) && payload.contains(locked.text))
        #expect(authenticator.prompts == unlocked + 1)
        for (index, call) in fake.calls.enumerated() {
            let sent = String(describing: call.input) + fake.instructions[index]
            #expect(!sent.contains("Private subtree") && !sent.contains("Excluded marker"))
            for folder in privateFolders { #expect(!sent.contains(folder.id.uuidString)) }
            for note in excluded { #expect(!sent.contains(note.id.uuidString)) }
        }
        // A permanent grant and an open app session still require a fresh device check for every read.
        try #require(sharing.allowed.contains(.notes))
        sharing.begin("Read again")
        authenticator.result = false
        let registry = ChatRegistry(owner: model, handler: model.tools)
        let args = AppTools.json(["note_ids": [NoteToolAccess.key(for: locked.id)]])
        let call = ToolCall(id: "read", name: "read_note", arguments: Data(args.utf8))
        #expect(await registry.run(call).contains(locked.text) == false)
        #expect(authenticator.prompts == unlocked + 2)
    }

    @Test func reinstallRestoresPortableRecordsAndSeparateAttachmentsWithoutReplacingHealth() async throws {
        let db = Database()
        let source = try Device(db)
        let target = try Device(db)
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
        let review = try #require(b.sync.review)
        await b.sync.sync(resolution: CloudResolution(review: review, choice: .remote))
        #expect(b.sync.failure == nil)
        #expect(try b.context.fetchCount(FetchDescriptor<LocalTask>()) == 0)
    }

    @Test func offlineInstallNeverCreatesAnEmptyCloudAndAccountChangesStopUploads() async throws {
        let db = Database()
        let device = try Device(db)
        let existing = try Device(db)
        defer { device.cleanUp(); existing.cleanUp() }
        db.offline = true
        await device.sync.sync()
        #expect(device.sync.failure == .unavailable && db.writes == 0)
        db.offline = false
        await device.sync.sync()
        #expect(device.sync.enabled && device.sync.failure == nil && db.writes == 0)
        existing.context.insert(LocalTask(title: "Existing task"))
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

    enum HeadAfterDownload: CaseIterable {
        case changed, replacedFile, deleted, unchanged
    }

    @Test(arguments: HeadAfterDownload.allCases)
    func automaticAttachmentImportRechecksCloudBeforeApplying(head: HeadAfterDownload) async throws {
        let db = Database()
        let source = try Device(db)
        let target = try Device(db)
        defer { source.cleanUp(); target.cleanUp() }
        source.settings.bufferMinutes = 12
        await source.sync.sync()
        await target.sync.sync()
        let lastSync = try #require(target.sync.lastSync)
        let checkpointURL = target.directory.appending(path: "checkpoint")
        let checkpoint = try Data(contentsOf: checkpointURL)

        let note = NoteRecord(text: "Plan")
        source.context.insert(note)
        let bytes = Data([1, 2, 3])
        let attachment = try source.files.addData(bytes, fileName: "plan.pdf", type: .pdf, role: .plain, to: note.id)
        source.settings.bufferMinutes = 15
        await source.sync.sync()
        try #require(source.sync.failure == nil)
        let writes = db.writes
        let updated = try JSONEncoder().encode(25)
        let fileKey = try #require(db.snapshot?.files.keys.first)
        db.afterNextDownload = {
            switch head {
            case .changed: db.snapshot?.rows["settings/bufferMinutes"] = updated
            case .replacedFile:
                let replacement = UUID()
                db.files[replacement] = bytes
                db.snapshot?.files[fileKey] = replacement
            case .deleted: db.snapshot = nil
            case .unchanged: break
            }
        }

        await target.sync.sync()
        try #require(db.afterNextDownload == nil)
        #expect(db.writes == writes)
        if head != .unchanged {
            #expect(target.settings.bufferMinutes == 12)
            #expect(try target.context.fetchCount(FetchDescriptor<NoteRecord>()) == 0)
            #expect(target.files.records().isEmpty)
            #expect(target.sync.lastSync == lastSync)
            #expect(try Data(contentsOf: checkpointURL) == checkpoint)

            // Run the next reconciliation explicitly without waiting for the debounce timer.
            await target.sync.sync()
            #expect(db.writes == writes)
            if head == .deleted {
                #expect(target.sync.failure == .missingSnapshot)
                #expect(try Data(contentsOf: checkpointURL) == checkpoint)
                return
            }
        }
        #expect(target.sync.failure == nil)
        #expect(target.settings.bufferMinutes == (head == .changed ? 25 : 15))
        #expect(try target.context.fetchCount(FetchDescriptor<NoteRecord>()) == 1)
        #expect(target.files.data(for: attachment.id) == bytes)
        #expect(try Data(contentsOf: checkpointURL) != checkpoint)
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

    @Test func conflictPopulatesDescriptiveItemsAndRedactsLockedNoteAndFinanceAmounts() async throws {
        let db = Database()
        let first = try Device(db)
        let second = try Device(db)
        defer { first.cleanUp(); second.cleanUp() }

        let task = LocalTask(title: "Steuererklärung")
        let lockedNote = NoteRecord(text: "Streng geheimer Inhalt")
        lockedNote.isLocked = true
        first.context.insert(task)
        first.context.insert(lockedNote)
        first.settings.noteLockEnabled = true
        await first.sync.sync()
        await second.sync.sync()
        try #require(second.sync.failure == nil)

        task.title = "Steuererklärung lokal"
        lockedNote.text = "Anderer geheimer Text"
        await first.sync.sync()

        let secondTasks = try second.context.fetch(FetchDescriptor<LocalTask>())
        let secondNotes = try second.context.fetch(FetchDescriptor<NoteRecord>())
        try #require(secondTasks.first).title = "Steuererklärung zweites Gerät"
        try #require(secondNotes.first).text = "Noch ein geheimer Text"
        await second.sync.sync()

        #expect(second.sync.failure == .conflict)
        let review = try #require(second.sync.review)
        #expect(review.items.count == 2)
        #expect(review.items.contains { $0.title.contains("Steuererklärung") })
        let noteConflict = try #require(review.items.first { $0.key.hasPrefix("NoteRecord/") })
        #expect(!noteConflict.title.contains("geheim"))

        await second.sync.sync(resolution: CloudResolution(review: review, choice: .local))
        #expect(second.sync.failure == nil)
        #expect(second.sync.review == nil)
    }

    @Test(arguments: [true, false])
    func changedValuesRequireAnotherReviewEvenWhenLabelsMatch(automaticSync: Bool) async throws {
        let db = Database()
        let a = try Device(db)
        let b = try Device(db)
        defer { a.cleanUp(); b.cleanUp() }
        a.settings.bufferMinutes = 12
        await a.sync.sync()
        await b.sync.sync()
        a.settings.bufferMinutes = 15
        b.settings.bufferMinutes = 20
        await a.sync.sync()
        await b.sync.sync()
        let displayed = try #require(b.sync.review)
        if automaticSync {
            a.settings.bufferMinutes = 25
            await a.sync.sync()
            await b.sync.sync()
            let refreshed = try #require(b.sync.review)
            #expect(!displayed.matches(refreshed))
        } else {
            b.settings.bufferMinutes = 30
        }

        let writes = db.writes
        let choice: CloudChoice = automaticSync ? .local : .remote
        await b.sync.sync(resolution: CloudResolution(review: displayed, choice: choice))
        let current = try #require(b.sync.review)
        #expect(b.sync.failure == .conflict && db.writes == writes)
        #expect(b.settings.bufferMinutes == (automaticSync ? 20 : 30))
        #expect(current.items == displayed.items)
        #expect(!displayed.matches(current))

        // New edits outside the reviewed keys must neither invalidate consent nor be lost.
        a.settings.focusWorkMinutes = 45
        b.settings.leadTimeMinutes = 23
        await a.sync.sync()
        await b.sync.sync(resolution: CloudResolution(review: current, choice: choice))
        #expect(b.sync.failure == nil && b.sync.review == nil)
        await a.sync.sync()
        #expect(a.settings.bufferMinutes == (automaticSync ? 20 : 15))
        #expect(b.settings.bufferMinutes == a.settings.bufferMinutes)
        #expect(a.settings.leadTimeMinutes == 23 && b.settings.focusWorkMinutes == 45)
    }

    @Test func addedAndRemovedConflictsInvalidateTheWholeChoiceUntilConvergence() async throws {
        let db = Database()
        let a = try Device(db)
        let b = try Device(db)
        defer { a.cleanUp(); b.cleanUp() }
        a.settings.bufferMinutes = 12
        a.settings.focusWorkMinutes = 40
        await a.sync.sync()
        await b.sync.sync()
        a.settings.bufferMinutes = 15
        b.settings.bufferMinutes = 20
        await a.sync.sync()
        await b.sync.sync()
        let one = try #require(b.sync.review)
        a.settings.focusWorkMinutes = 45
        b.settings.focusWorkMinutes = 50
        await a.sync.sync()
        let writes = db.writes
        await b.sync.sync(resolution: CloudResolution(review: one, choice: .local))
        let two = try #require(b.sync.review)
        #expect(two.items.count == 2 && db.writes == writes)

        b.settings.focusWorkMinutes = 45
        await b.sync.sync(resolution: CloudResolution(review: two, choice: .remote))
        let remaining = try #require(b.sync.review)
        #expect(remaining.matches(one) && b.settings.bufferMinutes == 20)
        #expect(db.writes == writes)
        b.settings.bufferMinutes = 15
        b.settings.leadTimeMinutes = 23
        await b.sync.sync(resolution: CloudResolution(review: remaining, choice: .remote))
        #expect(b.sync.review == nil && b.sync.failure == nil)
        await a.sync.sync()
        #expect(a.settings.leadTimeMinutes == 23)
    }

    @Test func remoteChangeDuringResolutionTriggersReviewBeforeLocalReplacement() async throws {
        let db = Database()
        let a = try Device(db)
        let b = try Device(db)
        defer { a.cleanUp(); b.cleanUp() }
        a.settings.bufferMinutes = 12
        await a.sync.sync()
        await b.sync.sync()
        a.settings.bufferMinutes = 15
        b.settings.bufferMinutes = 20
        await a.sync.sync()
        await b.sync.sync()
        let displayed = try #require(b.sync.review)
        let writes = db.writes
        let changed = try JSONEncoder().encode(25)
        db.afterNextLoad = { db.snapshot?.rows["settings/bufferMinutes"] = changed }
        await b.sync.sync(resolution: CloudResolution(review: displayed, choice: .remote))
        let current = try #require(b.sync.review)
        #expect(!current.matches(displayed))
        #expect(b.settings.bufferMinutes == 20 && db.writes == writes)
    }

    @Test func automaticSyncClearsReviewWhenCloudReturnsToBaseline() async throws {
        let db = Database()
        let a = try Device(db)
        let b = try Device(db)
        defer { a.cleanUp(); b.cleanUp() }
        a.settings.bufferMinutes = 12
        await a.sync.sync()
        await b.sync.sync()
        b.store.enableChangeTracking()
        a.settings.bufferMinutes = 15
        b.settings.bufferMinutes = 20
        await a.sync.sync()
        await b.sync.sync()
        try #require(b.sync.review != nil)
        a.settings.bufferMinutes = 12
        await a.sync.sync()
        await b.sync.sync()
        #expect(b.sync.review == nil && b.sync.failure == nil)
        await a.sync.sync()
        #expect(a.settings.bufferMinutes == 20)
    }

    @Test func conflictLabelsExcludePrivateDetailsAndEqualLabelsDoNotIdentifyRows() {
        let local = Data(#"{"text":"Private text","name":"Secret","filename":"Secret","title":"Secret"}"#.utf8)
        let remote = Data(#"{"text":"Changed","name":"Other"}"#.utf8)
        let keys = ["NoteRecord/1", "NoteFolderRecord/1", "NoteAttachmentRecord/1", "FinanceAccountRecord/1", "DecisionRecord/1"]
        for key in keys {
            guard case .needsReview(let review) = CloudMerge.merge(local: [key: local], remote: [key: remote],
                                                                   baseline: nil, defaults: [:]) else {
                Issue.record("Expected a conflict")
                return
            }
            let expected = key.hasPrefix("Finance") ? String(localized: "Finanzeintrag") : review.items.first?.category
            #expect(review.items.first?.title == expected)
            let other = key + "2"
            let resolution = CloudResolution(review: review, choice: .remote)
            guard case .needsReview(let changed) = CloudMerge.merge(local: [other: local], remote: [other: remote],
                                                                     baseline: nil, defaults: [:], resolution: resolution) else {
                Issue.record("A different key accepted the previous choice")
                return
            }
            #expect(!review.matches(changed))
        }
    }

    @Test func deletionAndEmptyValueAreDifferentConflictVersions() {
        let key = "NoteRecord/private"
        let baseline = [key: CloudSnapshot.digest(Data([1]))]
        let modified = [key: Data([2])]
        let empty = [key: Data()]
        guard case .needsReview(let deletion) = CloudMerge.merge(local: [:], remote: modified,
                                                                 baseline: baseline, defaults: [:]) else {
            Issue.record("Expected a deletion conflict")
            return
        }
        let resolution = CloudResolution(review: deletion, choice: .local)
        for (local, remote) in [(empty, modified), (modified, [:]), ([:], empty)] {
            guard case .needsReview(let changed) = CloudMerge.merge(local: local, remote: remote,
                                                                     baseline: baseline, defaults: [:], resolution: resolution) else {
                Issue.record("A changed conflict accepted the stale deletion")
                return
            }
            #expect(!changed.matches(deletion))
        }
        guard case .merged(let rows) = CloudMerge.merge(local: [:], remote: modified, baseline: baseline,
                                                         defaults: [:], resolution: resolution) else {
            Issue.record("Expected the reviewed deletion to apply")
            return
        }
        #expect(rows.isEmpty)
    }

    @Test(arguments: [false, true])
    func downgradedReadersMustRejectNewTablesBeforeUsingAnInheritedCheckpoint(withDeck: Bool) throws {
        var base: CloudRows = ["settings/example": Data([0])]
        if withDeck { base["RecallDeckRecord/deck"] = Data([1]) }
        #expect(CloudSnapshot.requiredVersion(for: base) == (withDeck ? 2 : 1))
        for table in ["SleepNightRecord", "ExperimentRecord", "StudyGoalRecord", "PlaybookRecord"] {
            var rows = base
            let key = table + "/example"
            rows[key] = Data([2])
            let hashes = rows.mapValues(CloudSnapshot.digest)
            // Demonstrate the loss a version-1 or deck-only client would cause if allowed to merge.
            guard case .merged(let legacy) = CloudMerge.merge(local: base, remote: rows, baseline: hashes,
                                                              defaults: [:]) else {
                Issue.record("Expected an apparent local deletion")
                return
            }
            #expect(legacy[key] == nil)
            let current = CloudSnapshot(version: CloudSnapshot.requiredVersion(for: rows), rows: rows)
            #expect(current.version == 3)
            #expect(try CloudSnapshot.decode(PropertyListEncoder().encode(current)) == current)
            let older = CloudSnapshot(rows: rows)
            #expect(try CloudSnapshot.decode(PropertyListEncoder().encode(older)).rows == rows)
        }
    }

    @Test(arguments: [false, true])
    func profileReaderCannotDropOtherPrivateTablesAfterDowngrade(emptyCatalog: Bool) throws {
        let encoder = PropertyListEncoder()
        for table in ["SleepNightRecord", "ExperimentRecord", "StudyGoalRecord", "PlaybookRecord"] {
            var rows: CloudRows = [table + "/example": Data([1])]
            if !emptyCatalog { rows["FocusProfile/profile"] = Data([2]) }
            let old = CloudSnapshot(version: 4, rows: rows, focusProfilesVersion: 1)
            let restored = try CloudSnapshot.decode(encoder.encode(old))
            let current = CloudSnapshot.forSync(rows: restored.rows, tracksPlaybooks: false,
                                                tracksProfiles: restored.focusProfilesVersion != nil)
            #expect(current.version == 5 && current.focusProfilesVersion == 1)
            #expect(try CloudSnapshot.decode(encoder.encode(current)) == current)
            #expect(current.rows == rows)
        }
    }

    @Test func mixedPrivateTablesPreserveTheHighestVersionAndBothDeletionMarkers() throws {
        let encoder = PropertyListEncoder()
        let base: CloudRows = ["RecallDeckRecord/deck": Data([1]), "DecisionRecord/card": Data([2]),
                               "PlaybookRecord/plan": Data([3]), "SleepNightRecord/night": Data([4])]
        for version in [1, 2] {
            let legacy = CloudSnapshot(version: version, rows: base)
            #expect(throws: CloudFailure.newerVersion) { try CloudSnapshot.decode(encoder.encode(legacy)) }
        }
        #expect(CloudSnapshot.requiredVersion(for: base) == 5)
        let interim = CloudSnapshot(version: 3, rows: base)
        #expect(try CloudSnapshot.decode(encoder.encode(interim)) == interim)
        let tracked = CloudSnapshot.forSync(rows: base, tracksPlaybooks: true, tracksProfiles: true)
        #expect(tracked.version == 5 && tracked.focusProfilesVersion == 1)
        #expect(try CloudSnapshot.decode(encoder.encode(tracked)) == tracked)
        var mixed = base
        mixed["FocusProfile/profile"] = Data([5])
        for rows in [mixed, Dictionary(uniqueKeysWithValues: mixed.sorted { $0.key > $1.key })] {
            let snapshot = CloudSnapshot.forSync(rows: rows, tracksPlaybooks: true, tracksProfiles: false)
            #expect(snapshot.version == 5 && snapshot.playbooksVersion == 1 && snapshot.focusProfilesVersion == 1)
            #expect(try CloudSnapshot.decode(encoder.encode(snapshot)) == snapshot)
        }
        let unmarked = CloudSnapshot(version: 5, rows: mixed)
        #expect(throws: CloudFailure.invalidData) { try CloudSnapshot.decode(encoder.encode(unmarked)) }
        let empty = CloudSnapshot.forSync(rows: ["settings/example": Data([0])], tracksPlaybooks: true, tracksProfiles: true)
        #expect(empty.version == 4 && empty.playbooksVersion == 1 && empty.focusProfilesVersion == 1)
        #expect(try CloudSnapshot.decode(encoder.encode(empty)) == empty)
    }

    @Test func privateSnapshotSyncsOnlyTagwerkNightsAndPropagatesEditsAndDeletions() async throws {
        let db = Database()
        let first = try Device(db)
        let second = try Device(db)
        defer { first.cleanUp(); second.cleanUp() }
        // An older device's initial snapshot has no sleep rows.
        first.context.insert(LocalTask(title: "Baseline"))
        await first.sync.sync()
        let history = SleepHistoryStore(context: second.context)
        let original = Night(start: testNow(), end: testNow().addingTimeInterval(3600), snores: 13, timeZoneID: "Europe/Berlin")
        let foreign = SleepNightRecord(Night(start: original.start, end: original.end, snores: 42))
        foreign.sourceRaw = "healthKit"
        second.context.insert(foreign)
        try history.insert([original])
        await second.sync.sync()
        #expect(second.sync.failure == nil)
        #expect(db.snapshot?.version == 3)
        let key = "SleepNightRecord/" + original.id.uuidString
        let rows = try #require(db.snapshot?.rows)
        #expect(rows.keys.filter { $0.hasPrefix("SleepNightRecord/") } == [key])
        let data = try #require(rows[key])
        #expect(try JSONDecoder().decode(SleepNightBackup.self, from: data).night == original)
        #expect(!String(decoding: data, as: UTF8.self).contains(foreign.id.uuidString))
        await first.sync.sync()
        let other = SleepHistoryStore(context: first.context)
        #expect(try other.nights() == [original])
        let shorter = try #require(original.shortened(to: original.end.addingTimeInterval(-120)))
        try other.setEnd(of: original, to: shorter.end)
        await first.sync.sync()
        await second.sync.sync()
        #expect(try history.nights() == [shorter])
        try other.remove([shorter])
        await first.sync.sync()
        await second.sync.sync()
        #expect(try history.nights().isEmpty)
        #expect(try second.context.fetch(FetchDescriptor<SleepNightRecord>()).map(\.id) == [foreign.id])
        #expect(db.snapshot?.rows[key] == nil)
    }

    @Test func studyGoalsMergeSeparatelyAndConcurrentRatingsRequireAFreshChoice() async throws {
        let db = Database()
        let a = try Device(db)
        let b = try Device(db)
        defer { a.cleanUp(); b.cleanUp() }
        a.context.insert(LocalTask(title: "Earlier snapshot"))
        await a.sync.sync()
        try #require(db.snapshot != nil)
        let first = try StudyGoalBackupTests.sample()
        let second = try StudyGoalBackupTests.sample()
        a.context.insert(try StudyGoalBackup(first).makeRecord())
        b.context.insert(try StudyGoalBackup(second).makeRecord())
        await a.sync.sync()
        await b.sync.sync()
        await a.sync.sync()
        #expect(a.sync.failure == nil && b.sync.failure == nil)
        #expect(try StudyGoalBackup.collect(in: a.context).count == 2)
        #expect(try StudyGoalBackup.collect(in: b.context).count == 2)
        a.settings.studyGoalsModuleEnabled = true
        b.settings.studyGoalsModuleEnabled = true
        let local = StudyGoalStore(context: a.context, settings: a.settings)
        let other = StudyGoalStore(context: b.context, settings: b.settings)
        let unit = first.goal.units[0].id
        let day = PlanDay(year: 2028, month: 5, day: 1)
        try local.record(.init(unitID: unit, day: day, rating: .hard), in: first)
        try other.record(.init(unitID: unit, day: day, rating: .easy), in: first)
        await a.sync.sync()
        await b.sync.sync()
        #expect(b.sync.failure == .conflict)
        let review = try #require(b.sync.review)
        #expect(review.items.count == 1)
        #expect(review.items.first?.title == String(localized: "Lernziel"))
        let before = try #require(local.load().first { $0.id == first.id })
        try local.delete(before)
        await a.sync.sync()
        await b.sync.sync(resolution: CloudResolution(review: review, choice: .remote))
        #expect(b.sync.failure == .conflict)
        #expect(try other.load().first { $0.id == first.id }?.answers.last?.rating == .easy)
        let updated = try #require(b.sync.review)
        #expect(updated.items.first?.remoteState == .deleted)
        await b.sync.sync(resolution: CloudResolution(review: updated, choice: .remote))
        #expect(b.sync.failure == nil)
        #expect(try other.load() == [second])
    }

    @Test func invalidStudyRowsNeverRepublishOrReplaceNewerLocalAnswers() async throws {
        let db = Database()
        let device = try Device(db)
        defer { device.cleanUp() }
        let value = try StudyGoalBackup(StudyGoalBackupTests.sample())
        device.context.insert(value.makeRecord())
        await device.sync.sync()
        let published = db.writes
        db.snapshot?.rows[value.cloudKey] = Data()
        device.context.insert(LocalTask(title: "Unrelated change"))
        await device.sync.sync()
        #expect(device.sync.failure == .invalidData && db.writes == published)
        #expect(try StudyGoalBackup.collect(in: device.context) == [value])
        db.snapshot?.rows[value.cloudKey] = Data(#"{"version":3}"#.utf8)
        await device.sync.sync()
        #expect(device.sync.failure == .newerVersion && db.writes == published)
        var stale = try device.store.read()
        stale[value.cloudKey] = nil
        var latest = try value.archive()
        try latest.record(.init(unitID: latest.goal.units[0].id, day: .init(year: 2028, month: 5, day: 1), rating: .hard))
        try StudyGoalBackup.replace([StudyGoalBackup(latest)], in: device.context)
        try device.context.save()
        #expect(throws: CloudFailure.changed) { try device.store.apply(stale, downloads: [:]) }
        #expect(try StudyGoalBackup.collect(in: device.context).first?.archive() == latest)
    }

    @Test func invalidSleepRowsAreRejectedBeforePublishAndConflictLabelsArePrivate() async throws {
        let db = Database()
        let device = try Device(db)
        defer { device.cleanUp() }
        let original = Night(start: testNow(), end: testNow().addingTimeInterval(3600), snores: 99)
        let history = SleepHistoryStore(context: device.context)
        try history.insert([original])
        await device.sync.sync()
        let writes = db.writes
        let key = "SleepNightRecord/" + original.id.uuidString
        let record = SleepNightRecord(original)
        record.sourceRaw = "healthKit"
        db.snapshot?.rows[key] = try JSONEncoder().encode(SleepNightBackup(record))
        device.context.insert(LocalTask(title: "Unrelated local edit"))
        await device.sync.sync()
        #expect(device.sync.failure == .invalidData && db.writes == writes)
        #expect(try history.nights() == [original])
        let other = Night(start: original.start, end: original.end, snores: nil)
        db.snapshot?.rows[key] = try JSONEncoder().encode(SleepNightBackup(SleepNightRecord(other)))
        await device.sync.sync()
        #expect(device.sync.failure == .invalidData && db.writes == writes)
        #expect(try history.nights() == [original])
        let labels = CloudConflictDescriber.describe(keys: [key], local: [key: Data(#"{"title":"private"}"#.utf8)], remote: [:])
        #expect(labels.first?.title == "Schlafverlauf" && labels.first?.category == "Schlafverlauf")
    }

    @Test func staleSnapshotCannotDeleteANightRecordedDuringDownload() throws {
        let device = try Device(Database())
        defer { device.cleanUp() }
        let history = SleepHistoryStore(context: device.context)
        let first = Night(start: testNow(), end: testNow().addingTimeInterval(3600), snores: nil)
        let later = Night(start: first.end, end: first.end.addingTimeInterval(3600), snores: 0)
        try history.insert([first])
        device.store.enableChangeTracking()
        var incoming = try device.store.read()
        incoming["SleepNightRecord/" + first.id.uuidString] = nil
        // No save observer has run yet, so the incremental cache still holds only the first row.
        try history.insert([later])
        #expect(throws: CloudFailure.changed) { try device.store.apply(incoming, downloads: [:]) }
        #expect(try history.nights() == [later, first])
        #expect(try device.store.read()["SleepNightRecord/" + later.id.uuidString] != nil)
    }

    @Test func privateExperimentsSyncFromOlderSnapshotAndObserveSeparateWriter() async throws {
        let db = Database()
        let first = try Device(db)
        let second = try Device(db)
        defer { first.cleanUp(); second.cleanUp() }
        first.context.insert(LocalTask(title: "Baseline"))
        await first.sync.sync()
        try #require(db.snapshot != nil)
        let ids = try ExperimentSamples.insert(in: second.container)
        second.experiments.reload()
        first.sync.observe(first.context, experiments: first.experiments)
        second.sync.observe(second.context, experiments: second.experiments)
        await second.sync.sync()
        await first.sync.sync()
        #expect(first.sync.failure == nil && second.sync.failure == nil)
        #expect(first.experiments.experiments == second.experiments.experiments)
        let rows = try #require(db.snapshot?.rows)
        #expect(db.snapshot?.version == 3)
        let full = "ExperimentRecord/" + ids.full.uuidString
        let sparse = "ExperimentRecord/" + ids.sparse.uuidString
        #expect(Set(rows.keys.filter { $0.hasPrefix("Experiment") }) == [full, sparse])
        let data = try #require(rows[sparse])
        let decoded = try JSONDecoder().decode(ExperimentBackup.self, from: data)
        #expect(decoded.details.drawSeed == UInt64.max && decoded.days.count == 4)
        #expect(first.experiments.experiment(ids.full)?.rated == 2)
        let writes = db.writes
        await first.sync.sync()
        await second.sync.sync()
        #expect(db.writes == writes)
        #expect(try first.context.fetchCount(FetchDescriptor<ExperimentDayRecord>()) == 12)

        // Independent edits to two experiments merge. This store has its own ModelContext.
        try first.experiments.record(.rating(2), id: ids.sparse, on: ExperimentSamples.second)
        try second.experiments.conclude(ids.full, with: .tryB)
        await first.sync.sync()
        await second.sync.sync()
        await first.sync.sync()
        #expect(first.sync.failure == nil && second.sync.failure == nil)
        #expect(first.experiments.experiments == second.experiments.experiments)
        #expect(first.experiments.experiment(ids.full)?.details.conclusion == .tryB)
        #expect(second.experiments.active?.entry(on: ExperimentSamples.second)?.rating == 2)
        try first.experiments.delete(ids.sparse)
        await first.sync.sync()
        await second.sync.sync()
        #expect(second.experiments.active == nil && second.experiments.experiments.map(\.id) == [ids.full])
        #expect(try second.context.fetchCount(FetchDescriptor<ExperimentDayRecord>()) == 8)
        #expect(db.snapshot?.rows[sparse] == nil && db.snapshot?.rows[full] != nil)
    }

    @Test func competingEditsAndDeletionsRequireReviewOfTheWholePrivateExperiment() async throws {
        let db = Database()
        let first = try Device(db)
        let second = try Device(db)
        defer { first.cleanUp(); second.cleanUp() }
        let ids = try ExperimentSamples.insert(in: first.container)
        first.experiments.reload()
        await first.sync.sync()
        await second.sync.sync()
        try first.experiments.record(.rating(4), id: ids.sparse, on: ExperimentSamples.second)
        try second.experiments.record(.rating(1), id: ids.sparse, on: ExperimentSamples.second)
        await first.sync.sync()
        let writes = db.writes
        await second.sync.sync()
        let review = try #require(second.sync.review)
        #expect(second.sync.failure == .conflict && db.writes == writes)
        #expect(review.items.count == 1 && review.items.first?.title == "Experiment")
        #expect(review.items.first?.category == "Experiment")
        #expect(!String(describing: review.items).contains(ExperimentSamples.question))
        let key = "ExperimentRecord/" + ids.sparse.uuidString
        let labels = CloudConflictDescriber.describe(keys: [key], local: [key: Data(#"{"title":"private"}"#.utf8)], remote: [:])
        #expect(labels.first?.title == "Experiment")
        await second.sync.sync(resolution: CloudResolution(review: review, choice: .remote))
        #expect(second.experiments.active?.entry(on: ExperimentSamples.second)?.rating == 4)
        #expect(second.experiments.active?.days.count == 4)

        try first.experiments.delete(ids.sparse)
        try second.experiments.record(.rating(5), id: ids.sparse, on: ExperimentSamples.second)
        await first.sync.sync()
        await second.sync.sync()
        let deletion = try #require(second.sync.review)
        #expect(deletion.items.first?.remoteState == .deleted)
        #expect(!deletion.matches(review))
        await second.sync.sync(resolution: CloudResolution(review: deletion, choice: .local))
        await first.sync.sync()
        #expect(first.experiments.active?.entry(on: ExperimentSamples.second)?.rating == 5)
        #expect(first.experiments.experiments == second.experiments.experiments)
        #expect(try first.context.fetchCount(FetchDescriptor<ExperimentDayRecord>()) == 12)
    }

    @Test func invalidExperimentIDsPairsAndUnreadableLocalRowsCannotBeRepublished() async throws {
        let db = Database()
        let device = try Device(db)
        defer { device.cleanUp() }
        let ids = try ExperimentSamples.insert(in: device.container)
        await device.sync.sync()
        let current = try #require(db.snapshot)
        let writes = db.writes
        let values = try ExperimentBackup.collect(in: device.context)
        let sparse = try #require(values.first { $0.id == ids.sparse })
        let key = "ExperimentRecord/" + ids.sparse.uuidString
        let incomplete = ExperimentBackup(id: ids.sparse, details: sparse.details, days: Array(sparse.days.dropLast()))
        let alias = ExperimentBackup(id: UUID(), details: sparse.details, days: sparse.days)
        let collision = ExperimentBackup(id: ids.sparse, details: .init(plan: sparse.details.plan,
            createdAt: testNow(), drawSeed: sparse.details.drawSeed), days: sparse.days)
        device.context.insert(LocalTask(title: "Unrelated change"))
        for invalid in [incomplete, alias, collision] {
            db.snapshot = current
            db.snapshot?.rows[key] = try JSONEncoder().encode(invalid)
            await device.sync.sync()
            #expect(device.sync.failure == .invalidData && db.writes == writes)
            #expect(try ExperimentBackup.collect(in: device.context) == values)
        }
        db.snapshot = current
        db.snapshot?.rows["ExperimentDayRecord/orphan"] = Data()
        await device.sync.sync()
        #expect(device.sync.failure == .invalidData && db.writes == writes)

        db.snapshot = current
        let row = try #require(device.context.fetch(FetchDescriptor<ExperimentDayRecord>()).first)
        row.dayData = Data()
        try device.context.save()
        await device.sync.sync()
        #expect(device.sync.failure == .invalidData && db.snapshot == current && db.writes == writes)
        #expect(ExperimentSamples.open(device.container).loadFailed)
    }

    @Test func consecutiveOfflineDrawsSyncWhenOnlyBerlinHasReachedTheNextRoutineDay() async throws {
        let db = Database()
        let west = try Device(db)
        let east = try Device(db)
        defer { west.cleanUp(); east.cleanUp() }
        let berlin = testCalendar()
        var pacific = berlin
        pacific.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let clock = ExperimentSamples.Clock()
        clock.now = ExperimentSamples.start.date(wallMinutes: 600, calendar: pacific)
        let local = ExperimentStore(container: west.container, now: { clock.now }, calendar: pacific)
        let earlier = try local.start(ExperimentSamples.focusPlan(start: ExperimentSamples.start, calendar: pacific)) { true }
        clock.now = ExperimentSamples.next.date(wallMinutes: 600, calendar: berlin)
        let later = try east.experiments.start(ExperimentSamples.focusPlan(start: ExperimentSamples.next, calendar: berlin)) { true }
        #expect(local.today == ExperimentSamples.second && east.experiments.today == ExperimentSamples.next)
        await west.sync.sync()
        await east.sync.sync()
        await west.sync.sync()
        local.reload()
        #expect(west.sync.failure == nil && east.sync.failure == nil)
        #expect(!local.loadFailed && local.experiments == east.experiments.experiments)
        #expect(local.active?.id == earlier && local.focusSuggestion == .b)
        #expect(east.experiments.active?.id == later && east.experiments.focusSuggestion == .a)
        #expect(local.openExperiments.map(\.id) == [earlier, later])
        let writes = db.writes
        await east.sync.sync()
        #expect(db.writes == writes)
    }

    @Test func simultaneousOfflineStartsWaitForOneStopAndKeepBothHistories() async throws {
        let db = Database()
        let first = try Device(db)
        let second = try Device(db)
        defer { first.cleanUp(); second.cleanUp() }
        let left = try ExperimentSamples.insert(in: first.container)
        let right = try ExperimentSamples.insert(in: second.container)
        second.experiments.reload()
        await first.sync.sync()
        let published = try #require(db.snapshot)
        await second.sync.sync()
        #expect(second.sync.failure == .overlappingExperiments && db.snapshot == published)
        #expect(second.experiments.active?.id == right.sparse)
        try second.experiments.stop(right.sparse)
        await second.sync.sync()
        await first.sync.sync()
        #expect(first.sync.failure == nil && second.sync.failure == nil)
        #expect(first.experiments.active?.id == left.sparse && second.experiments.active?.id == left.sparse)
        #expect(first.experiments.experiments.count == 4 && second.experiments.experiments.count == 4)
        #expect(first.experiments.experiment(right.sparse)?.rated == 1)
    }

    @Test func staleCloudReadCannotReplaceANewObservation() throws {
        let device = try Device(Database())
        defer { device.cleanUp() }
        let ids = try ExperimentSamples.insert(in: device.container)
        device.experiments.reload()
        device.store.enableChangeTracking()
        var incoming = try device.store.read()
        let key = "ExperimentRecord/" + ids.sparse.uuidString
        incoming[key] = nil
        try device.experiments.record(.rating(5), id: ids.sparse, on: ExperimentSamples.second)
        #expect(throws: CloudFailure.changed) { try device.store.apply(incoming, downloads: [:]) }
        #expect(ExperimentSamples.open(device.container).active?.entry(on: ExperimentSamples.second)?.rating == 5)
        #expect(try device.store.read()[key] != nil)
        #expect(device.store.markDirty(entityNames: ["ExperimentDayRecord"]))
    }

    @Test func observedStorePerformsIncrementalReadsOnlyForDirtyTables() async throws {
        let db = Database()
        let device = try Device(db)
        defer { device.cleanUp() }

        device.sync.observe(device.context)
        device.context.insert(LocalTask(title: "Erste Aufgabe"))
        await device.sync.sync()
        let initialFetches = device.store.tableFetchCount
        #expect(initialFetches > 10)

        // Idle sync with no local or remote change skips all table fetches.
        await device.sync.sync()
        #expect(device.store.tableFetchCount == initialFetches)

        // Modifying only LocalTask re-fetches only the LocalTask table.
        device.context.insert(LocalTask(title: "Zweite Aufgabe"))
        await device.sync.sync()
        #expect(device.store.tableFetchCount == initialFetches + 1)
        #expect(db.snapshot?.rows.keys.filter { $0.hasPrefix("LocalTask/") }.count == 2)

        let links = EventLinkStore(context: device.context)
        let task = TaskID(source: .local, rawValue: UUID().uuidString)
        try #require(links.link(eventID: "event", to: task))
        await device.sync.sync()
        try #require(db.snapshot?.rows["EventTaskLink/event"] != nil)
        try #require(links.unlink(eventID: "event"))
        let beforeUnlink = device.store.tableFetchCount
        await device.sync.sync()
        #expect(device.store.tableFetchCount == beforeUnlink + 1)
        #expect(db.snapshot?.rows["EventTaskLink/event"] == nil)
        #expect(db.snapshot?.rows.keys.filter { $0.hasPrefix("LocalTask/") }.count == 2)
    }
}

extension CloudSyncTests {
    @Test func playbookEditsInSeparateContextsSyncByIDAndLegacySnapshotsPreserveLocalTemplates() async throws {
        let db = Database()
        let first = try Device(db)
        let second = try Device(db)
        defer { first.cleanUp(); second.cleanUp() }
        first.sync.observe(first.context)
        second.sync.observe(second.context)
        let a = PlaybookStore(container: first.container)
        let b = PlaybookStore(container: second.container)
        first.context.insert(LocalTask(title: "Baseline"))
        await first.sync.sync()
        let legacy = try #require(db.snapshot)
        #expect(legacy.playbooksVersion == nil)
        let initial = PlaybookTemplate(title: "Initial", steps: [
            PlaybookStep(title: "Prepare", offsetDays: -2, movesToPreviousWorkday: true, source: .github),
            PlaybookStep(title: "Follow up", offsetDays: 3, source: .reminders)
        ], holidays: [PlanDay(year: 2027, month: 12, day: 31), PlanDay(year: 2027, month: 1, day: 1)])
        try a.save(initial)
        await first.sync.sync()
        let key = "PlaybookRecord/" + initial.id.uuidString
        let firstRow = try #require(db.snapshot?.rows[key])
        #expect(db.snapshot?.playbooksVersion == 1)
        await second.sync.sync()
        #expect(try b.templates() == [initial])
        #expect(try second.store.read(forceFullRefresh: true)[key] == firstRow)

        // Even with a checkpoint, missing support must not look like deletion of the last row.
        db.snapshot = legacy
        await first.sync.sync()
        #expect(try a.templates() == [initial])
        #expect(db.snapshot?.rows[key] == firstRow)
        var edited = initial
        edited.steps.reverse()
        let independent = PlaybookTemplate(title: "Another", steps: [PlaybookStep(title: "Other")])
        try a.save(edited, replacing: initial)
        try b.save(independent)
        let localBytes = try #require(try second.context.fetch(FetchDescriptor<PlaybookRecord>()).first { $0.id == independent.id }?.payload)
        await first.sync.sync()
        await second.sync.sync()
        await first.sync.sync()
        #expect(first.sync.failure == nil && second.sync.failure == nil)
        #expect(try a.templates() == [independent, edited])
        #expect(try b.templates() == [independent, edited])
        #expect(try second.context.fetch(FetchDescriptor<PlaybookRecord>()).first { $0.id == independent.id }?.payload == localBytes)
        let writes = db.writes
        await second.sync.sync()
        #expect(db.writes == writes)
        try b.delete(edited)
        try b.delete(independent)
        await second.sync.sync()
        await first.sync.sync()
        #expect(try a.templates().isEmpty)
        #expect(db.snapshot?.playbooksVersion == 1 && db.snapshot?.rows[key] == nil)
    }

    @Test func playbookConflictRedactsContentAndRequiresFreshReviewAfterDeletion() async throws {
        let db = Database()
        let first = try Device(db)
        let second = try Device(db)
        defer { first.cleanUp(); second.cleanUp() }
        let a = PlaybookStore(container: first.container)
        let b = PlaybookStore(container: second.container)
        let initial = PlaybookTemplate(title: "Private title", steps: [PlaybookStep(title: "Private step", note: "Private note")])
        try a.save(initial)
        await first.sync.sync()
        await second.sync.sync()
        var here = initial
        here.steps[0].offsetDays = -1
        var there = initial
        there.steps[0].offsetDays = 1
        try a.save(here, replacing: initial)
        try b.save(there, replacing: initial)
        await first.sync.sync()
        await second.sync.sync()
        let original = try #require(second.sync.review)
        let item = try #require(original.items.first)
        #expect(item.category == "Playbook" && item.title == "Playbook")
        #expect(item.localState == .modified && item.remoteState == .modified)
        try a.delete(here)
        await first.sync.sync()
        await second.sync.sync(resolution: CloudResolution(review: original, choice: .remote))
        #expect(second.sync.failure == .conflict)
        #expect(try b.templates() == [there])
        let current = try #require(second.sync.review)
        #expect(current.items.first?.remoteState == .deleted)
        await second.sync.sync(resolution: CloudResolution(review: current, choice: .local))
        await first.sync.sync()
        #expect(try a.templates() == [there])
    }

    @Test func invalidPlaybookRowsBlockPublicationAndNeverOverwriteLocalContent() async throws {
        let db = Database()
        let device = try Device(db)
        defer { device.cleanUp() }
        let store = PlaybookStore(container: device.container)
        let original = PlaybookTemplate(title: "Original", steps: [PlaybookStep(title: "Step")])
        try store.save(original)
        await device.sync.sync()
        let snapshot = try #require(db.snapshot)
        let key = "PlaybookRecord/" + original.id.uuidString
        let row = try #require(snapshot.rows[key])
        var extra = try #require(try JSONSerialization.jsonObject(with: row) as? [String: Any])
        extra["deviceOnly"] = "Synthetic marker"
        let unexpected = try JSONSerialization.data(withJSONObject: extra, options: .sortedKeys)
        let writes = db.writes
        device.context.insert(LocalTask(title: "Separate change"))
        for (invalidKey, bytes) in [("PlaybookRecord", row), ("PlaybookRecord/" + UUID().uuidString, row),
                                    (key, Data([0])), (key, unexpected)] {
            db.snapshot = snapshot
            db.snapshot?.rows[invalidKey] = bytes
            await device.sync.sync()
            #expect(device.sync.failure == .invalidData && db.writes == writes)
            #expect(try store.templates() == [original])
        }
        db.snapshot = snapshot
        db.snapshot?.playbooksVersion = 2
        await device.sync.sync()
        #expect(device.sync.failure == .newerVersion && db.writes == writes)
        db.snapshot = snapshot
        device.context.insert(PlaybookRecord(id: UUID(), payload: Data([0])))
        await device.sync.sync()
        #expect(device.sync.failure == .invalidData && db.writes == writes)
    }

    @Test func staleCloudReadCannotDeleteAPlaybookSavedDuringDownload() throws {
        let device = try Device(Database())
        defer { device.cleanUp() }
        let store = PlaybookStore(container: device.container)
        let first = PlaybookTemplate(title: "First", steps: [PlaybookStep(title: "Step")])
        let later = PlaybookTemplate(title: "Later", steps: [PlaybookStep(title: "Step")])
        try store.save(first)
        device.store.enableChangeTracking()
        var incoming = try device.store.read()
        incoming["PlaybookRecord/" + first.id.uuidString] = nil
        try store.save(later)
        #expect(throws: CloudFailure.changed) { try device.store.apply(incoming, downloads: [:]) }
        #expect(try store.templates() == [first, later])
    }
}

extension CloudSyncTests {
    @Test func incompatibleCounterHeadPreservesCheckpointAndAssetsUntilUpgrade() async throws {
        let db = Database()
        let writer = try Device(db)
        let reader = try Device(db)
        defer { writer.cleanUp(); reader.cleanUp() }
        writer.context.insert(LocalTask(title: "Retained task"))
        await writer.sync.sync()
        await reader.sync.sync()
        try #require(reader.sync.failure == nil)
        let checkpoint = reader.directory.appending(path: "checkpoint")
        let bytes = try Data(contentsOf: checkpoint)
        let local = try reader.store.read()
        let root = CounterRow(.counter, label: "Example")
        writer.context.insert(root.makeRecord())
        await writer.sync.sync()
        try #require(writer.sync.failure == nil)
        var head = try #require(db.snapshot)
        try #require(head.version == 6)
        for version in 1...5 {
            var mislabeled = head
            mislabeled.version = version
            let data = try PropertyListEncoder().encode(mislabeled)
            #expect(throws: CloudFailure.newerVersion) { try CloudSnapshot.decode(data) }
        }
        // The rejected payload must not even request its referenced asset.
        let asset = UUID()
        let key = "NoteAttachmentRecord/" + asset.uuidString
        head.files[key] = asset
        head.rows[key] = Data([1])
        db.files[asset] = Data([2])
        db.snapshot = head
        let attempts = db.publishAttempts
        let operations = db.assetOperations
        for ceiling in 1...5 {
            db.readerCeiling = ceiling
            await reader.sync.sync()
            #expect(reader.sync.failure == .newerVersion)
            #expect(try reader.store.read() == local)
            #expect(try Data(contentsOf: checkpoint) == bytes)
            #expect(db.snapshot == head && db.files == [asset: Data([2])])
            #expect(db.publishAttempts == attempts && db.assetOperations == operations)
        }
    }

    @Test func replacedStoreDefersBaselineResetAcrossRejectedHeadAndRestart() async throws {
        let db = Database()
        let writer = try Device(db)
        let empty = try Device(db)
        defer { writer.cleanUp(); empty.cleanUp() }
        writer.context.insert(LocalTask(title: "Restore me"))
        await writer.sync.sync()
        let checkpoint = writer.directory.appending(path: "checkpoint")
        let old = try Data(contentsOf: checkpoint)
        writer.context.insert(CounterRow(.counter, label: "Example").makeRecord())
        await writer.sync.sync()
        try #require(db.snapshot?.version == 6)
        try old.write(to: checkpoint)
        let defaults = try #require(UserDefaults(suiteName: empty.suite))
        db.readerCeiling = 1
        let first = CloudSync(local: empty.store, database: db, defaults: defaults,
                              checkpointURL: checkpoint, freshInstall: true)
        await first.sync()
        #expect(first.failure == .newerVersion)
        #expect(try Data(contentsOf: checkpoint) == old)
        db.readerCeiling = nil
        let upgraded = CloudSync(local: empty.store, database: db, defaults: defaults,
                                 checkpointURL: checkpoint, freshInstall: false)
        await upgraded.sync()
        #expect(upgraded.failure == nil)
        #expect(try empty.context.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Restore me"])
        #expect(try empty.context.fetchCount(FetchDescriptor<CounterRecord>()) == 1)
    }

    @Test func counterOfflineEventsMergeWithExistingDataAndResetNeedsReview() async throws {
        let db = Database()
        let a = try Device(db)
        let b = try Device(db)
        defer { a.cleanUp(); b.cleanUp() }
        let root = CounterRow(.counter, label: "Steps", amount: "3")
        a.context.insert(LocalTask(title: "Retained task"))
        a.context.insert(root.makeRecord())
        await a.sync.sync()
        await b.sync.sync()
        try #require(a.sync.failure == nil && b.sync.failure == nil)
        let left = CounterRow(.tap, owner: root.id, amount: "3")
        let right = CounterRow(.tap, owner: root.id, amount: "10")
        db.offline = true
        a.context.insert(left.makeRecord())
        b.context.insert(right.makeRecord())
        try a.context.save()
        try b.context.save()
        await a.sync.sync()
        await b.sync.sync()
        #expect(a.sync.failure == .unavailable && b.sync.failure == .unavailable)
        db.offline = false
        await b.sync.sync()
        await a.sync.sync()
        await b.sync.sync()
        for device in [a, b] {
            try #require(device.sync.failure == nil)
            let rows = try device.context.fetch(FetchDescriptor<CounterRecord>()).map(CounterRow.init)
            #expect(Set(rows.map(\.id)) == Set([root.id, left.id, right.id]))
            #expect(CounterRow.sum(CounterRow.active(rows)) == "13")
            #expect(try device.context.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Retained task"])
        }
        a.context.insert(CounterRow(.reset, owner: root.id, amount: "0").makeRecord())
        b.context.insert(CounterRow(.tap, owner: root.id, amount: "5").makeRecord())
        await a.sync.sync()
        try #require(a.sync.failure == nil)
        let resetHead = db.snapshot
        await b.sync.sync()
        #expect(b.sync.failure == .conflict && db.snapshot == resetHead)
        let review = try #require(b.sync.review)
        await b.sync.sync(resolution: CloudResolution(review: review, choice: .remote))
        #expect(b.sync.failure == nil)
        let final = try b.context.fetch(FetchDescriptor<CounterRecord>()).map(CounterRow.init)
        #expect(final.contains { $0.kind == .reset })
        #expect(final.filter { $0.kind == .tap }.count == 2)
    }
}

extension CloudSyncTests {
    /// Insert the fixture in one transaction. Calling the editor once per card would reload the whole archive.
    private func seedLearning(_ device: Device, count: Int) throws {
        let deck = RecallDeckBackup(id: UUID(), position: 0, name: "Synthetic")
        device.context.insert(deck.makeRecord())
        let answer = String(repeating: "x", count: count == 1 ? 900_000 : 128)
        for index in 0..<count {
            let card = try RecallCardBackup(id: UUID(), position: index, deckID: deck.id, front: "Question \(index)",
                                            back: answer, source: nil, reviews: [], learning: RecallLearning())
            device.context.insert(card.makeRecord())
        }
        try device.context.save()
    }

    @Test func largeLearningLibraryConvergesAfterOfflineAnswersAndFailedPublication() async throws {
        let db = Database()
        let first = try Device(db)
        let second = try Device(db, onDisk: true)
        defer { first.cleanUp(); second.cleanUp() }
        try seedLearning(first, count: 5_000)
        await first.sync.sync()
        let initial = try #require(db.snapshot)
        let assets = try #require(initial.learningAssets?.assets)
        #expect(initial.version == 7 && assets.count > 1)
        #expect(!initial.rows.keys.contains { $0.hasPrefix(RecallCardBackup.modelName + "/") })
        #expect(try PropertyListEncoder().encode(initial).count < 100_000)
        await second.sync.sync()
        let a = RecallStore(context: first.context)
        let b = RecallStore(context: second.context)
        let library = try a.library()
        #expect(library.cards.count == 5_000)
        #expect(try b.library() == library)
        let card = try #require(library.cards.first)
        let day = PlanDay(year: 2028, month: 2, day: 29)
        let left = RecallReview(day: day, rating: .good, reviewedAtMilliseconds: 10)
        let right = RecallReview(day: day, rating: .hard, reviewedAtMilliseconds: 20)
        db.offline = true
        try a.review(card, event: left)
        try b.review(card, event: right)
        await second.sync.sync()
        #expect(second.sync.failure == .unavailable)
        db.offline = false
        await first.sync.sync()
        let remote = try #require(db.snapshot)
        let replacements = try #require(remote.learningAssets?.assets)
        #expect(Set(assets.map(\.id)).subtracting(replacements.map(\.id)).count == 1)
        let url = second.directory.appending(path: "checkpoint")
        let before = try Data(contentsOf: url)
        let knownFiles = Set(db.files.keys)
        db.rejectStagedPublish = true
        await second.sync.sync()
        #expect(second.sync.failure == .unavailable && db.snapshot == remote)
        let abandoned = Set(db.files.keys).subtracting(knownFiles)
        #expect(db.stagedURLs.count == 1 && abandoned.count == 1)
        #expect(db.stagedURLs.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        #expect(try Data(contentsOf: url) == before)
        #expect(try b.library().card(id: card.id)?.reviews == [right])
        db.rejectStagedPublish = false
        db.losePublishResponse = true
        await second.sync.sync()
        #expect(second.sync.failure == .unavailable && db.snapshot != remote)
        #expect(try Data(contentsOf: url) == before)
        db.losePublishResponse = false
        let writes = db.writes
        // Recover using only the on-disk checkpoint and the new authoritative head.
        let restarted = CloudSync(local: second.store, database: db, defaults: try #require(UserDefaults(suiteName: second.suite)),
                                  checkpointURL: url, freshInstall: false)
        await restarted.sync()
        await first.sync.sync()
        #expect(first.sync.failure == nil && restarted.failure == nil && db.writes == writes)
        #expect(abandoned.isDisjoint(with: db.files.keys))
        let live = try #require(db.snapshot?.assetIDs)
        #expect(live.isSubset(of: db.files.keys))
        let expected = try a.library()
        #expect(expected.cards.count == 5_000 && expected.card(id: card.id)?.reviews == [left, right])
        #expect(try b.library() == expected)

        db.offline = true
        let backup = BackupService(context: second.context, settings: second.settings, keyStore: .inMemory(),
                                   safetyCopyDirectory: second.directory.appending(path: "safety"))
        #expect(try backup.inspectFile(backup.makeBackupFile().data).entities.recall == nil)
        try backup.enableEncryption(with: .init(key: Data(repeating: 3, count: 32),
                                                salt: Data(repeating: 4, count: 16), iterations: 1_000))
        let file = try backup.makeBackupFile().data
        #expect(BackupCrypto.isEncrypted(file))
        try b.deleteCard(try #require(expected.card(id: card.id)))
        try backup.restore(backup.inspectFile(file))
        #expect(try b.library() == expected)
    }

    @Test func learningAssetsRejectLegacyWritersDamageAndDowngradeAfterDeletion() async throws {
        let db = Database()
        let writer = try Device(db)
        let reader = try Device(db)
        defer { writer.cleanUp(); reader.cleanUp() }
        reader.settings.bufferMinutes = 21
        await reader.sync.sync()
        await writer.sync.sync()
        try seedLearning(writer, count: 1)
        await writer.sync.sync()
        let head = try #require(db.snapshot)
        let asset = try #require(head.learningAssets?.assets.first)
        let file = try #require(db.files[asset.id])
        let attempts = db.publishAttempts
        let operations = db.assetOperations
        let checkpoint = reader.directory.appending(path: "checkpoint")
        let before = try Data(contentsOf: checkpoint)
        reader.settings.bufferMinutes = 24
        for ceiling in [5, 6] {
            db.readerCeiling = ceiling
            await reader.sync.sync()
            #expect(reader.sync.failure == .newerVersion && db.assetOperations == operations)
        }
        db.readerCeiling = nil
        var stripped = head
        stripped.learningVersion = nil
        #expect(throws: CloudFailure.newerVersion) { try CloudSnapshot.decode(PropertyListEncoder().encode(stripped)) }
        stripped = head
        stripped.learningAssets = nil
        #expect(throws: CloudFailure.newerVersion) { try CloudSnapshot.decode(PropertyListEncoder().encode(stripped)) }
        var damaged = file
        damaged[0] ^= 1
        db.files[asset.id] = damaged
        await reader.sync.sync()
        #expect(reader.sync.failure == .invalidData && db.publishAttempts == attempts)
        #expect(try Data(contentsOf: checkpoint) == before)
        #expect(try reader.context.fetchCount(FetchDescriptor<RecallCardRecord>()) == 0)
        db.files[asset.id] = file
        await reader.sync.sync()
        let store = RecallStore(context: reader.context)
        let library = try store.library()
        try store.deleteDeck(try #require(library.decks.first), cards: library.cards)
        await reader.sync.sync()
        await writer.sync.sync()
        #expect(try RecallStore(context: writer.context).library() == RecallLibrary())
        let empty = try #require(db.snapshot)
        #expect(empty.version == 7 && empty.learningAssets?.assets.isEmpty == true)
        db.snapshot = CloudSnapshot.forSync(rows: empty.rows, tracksPlaybooks: false, tracksProfiles: false,
                                            tracksLearning: true)
        await writer.sync.sync()
        #expect(writer.sync.failure == .newerVersion)
    }

    @Test func corruptNoteAttachmentCannotBeRepublishedWithPendingLearningEdits() async throws {
        let db = Database()
        let first = try Device(db)
        let second = try Device(db)
        defer { first.cleanUp(); second.cleanUp() }
        let note = NoteRecord(text: "Synthetic")
        first.context.insert(note)
        let bytes = Data([1, 2, 3])
        let attachment = try first.files.addData(bytes, fileName: "sample.pdf", type: .pdf, role: .plain, to: note.id)
        await first.sync.sync()
        let head = try #require(db.snapshot)
        let id = try #require(head.files[NoteAttachmentBackup.modelName + "/" + attachment.id.uuidString])
        db.files[id] = Data([3, 2, 1])
        try seedLearning(second, count: 1)
        let attempts = db.publishAttempts
        await second.sync.sync()
        #expect(second.sync.failure == .invalidData && db.publishAttempts == attempts)
        #expect(second.sync.lastSync == nil && db.snapshot == head)
        #expect(second.files.records().isEmpty)
        db.files[id] = bytes
        await second.sync.sync()
        #expect(second.sync.failure == nil && second.files.data(for: attachment.id) == bytes)
        #expect(db.snapshot?.learningAssets != nil)
    }
}

extension CloudSyncTests {
    @Test func changedManifestDuringLearningDownloadCannotAdvanceTheCheckpoint() async throws {
        let db = Database()
        let writer = try Device(db)
        let reader = try Device(db)
        defer { writer.cleanUp(); reader.cleanUp() }
        writer.settings.bufferMinutes = 21
        await writer.sync.sync()
        await reader.sync.sync()
        let url = reader.directory.appending(path: "checkpoint")
        let baseline = try Data(contentsOf: url)
        try seedLearning(writer, count: 1)
        await writer.sync.sync()
        let previous = try #require(db.snapshot)
        let changed = try JSONEncoder().encode(23)
        db.afterNextDownload = { db.snapshot?.rows["settings/bufferMinutes"] = changed }
        await reader.sync.sync()
        #expect(try Data(contentsOf: url) == baseline)
        #expect(try reader.context.fetchCount(FetchDescriptor<RecallCardRecord>()) == 0)
        #expect(db.snapshot != previous)
        await reader.sync.sync()
        #expect(reader.sync.failure == nil && reader.settings.bufferMinutes == 23)
        #expect(try reader.context.fetchCount(FetchDescriptor<RecallCardRecord>()) == 1)
    }

    @Test func changedAttachmentOwnerCannotRebindAnImageCard() async throws {
        let db = Database()
        let writer = try Device(db)
        let reader = try Device(db)
        defer { writer.cleanUp(); reader.cleanUp() }
        let note = NoteRecord(text: "Diagram")
        writer.context.insert(note)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { canvas in
            UIColor.blue.setFill()
            canvas.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let attachment = try writer.files.addImage(image, to: note.id)
        let data = try #require(writer.files.data(for: attachment.id))
        note.text = "![Diagram](attachment:\(attachment.id))"
        let mask = RecallOcclusion.Mask(left: 0, top: 0, right: 100, bottom: 100)
        let media = RecallOcclusion(attachmentID: attachment.id, digest: CloudSnapshot.digest(data),
                                    masks: [mask], targetID: mask.id, hideAll: false)
        let deck = RecallDeckBackup(id: UUID(), position: 0, name: "Synthetic")
        writer.context.insert(deck.makeRecord())
        let card = try RecallCardBackup(id: UUID(), position: 0, deckID: deck.id, front: "Question", back: "Answer",
                                        source: RecallSource(kind: .note, id: note.id), reviews: [],
                                        learning: RecallLearning(occlusion: media))
        writer.context.insert(card.makeRecord())
        await writer.sync.sync()
        let key = NoteAttachmentBackup.modelName + "/" + attachment.id.uuidString
        let metadata = try #require(db.snapshot?.rows[key])
        var replacement = try JSONDecoder().decode(NoteAttachmentBackup.self, from: metadata)
        replacement.noteID = UUID()
        db.snapshot?.rows[key] = try JSONEncoder().encode(replacement)
        reader.settings.bufferMinutes = 24
        let attempts = db.publishAttempts
        await reader.sync.sync()
        #expect(reader.sync.failure == .invalidData && db.publishAttempts == attempts)
        #expect(reader.files.records().isEmpty)
        #expect(try reader.context.fetchCount(FetchDescriptor<RecallCardRecord>()) == 0)
    }
}

extension CloudSyncTests {
    @Test func learningManifestRejectsAliasesForeignRowsAndDuplicateKeys() async throws {
        let db = Database()
        let device = try Device(db)
        defer { device.cleanUp() }
        var snapshot = CloudSnapshot.forSync(rows: try device.store.defaults(), tracksPlaybooks: false,
                                             tracksProfiles: true, tracksLearning: true)
        snapshot.learningVersion = LearningCloud.marker
        let key = RecallDeckBackup.modelName + "/" + UUID().uuidString
        let row = LearningCloud.Row(key: key, value: Data())
        let settings = LearningCloud.Row(key: "settings/bufferMinutes", value: Data())
        for entries in [[settings], [row, row]] {
            let bytes = try JSONEncoder().encode(entries)
            let asset = LearningCloud.Asset(id: UUID(), byteCount: bytes.count, digest: CloudSnapshot.digest(bytes))
            db.files[asset.id] = bytes
            snapshot.learningAssets = try LearningCloud.Manifest(assets: [asset, asset])
            #expect(throws: CloudFailure.invalidData) { try snapshot.validateLearningVersion() }
            snapshot.learningAssets = try LearningCloud.Manifest(assets: [asset])
            snapshot.rows[key] = row.value
            #expect(throws: CloudFailure.invalidData) { try snapshot.validateLearningVersion() }
            snapshot.rows[key] = nil
            db.snapshot = snapshot
            await device.sync.sync()
            #expect(device.sync.failure == .invalidData && db.publishAttempts == 0)
            #expect(!FileManager.default.fileExists(atPath: device.directory.appending(path: "checkpoint").path))
        }
    }
}
