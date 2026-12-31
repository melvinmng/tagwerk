import CloudKit
import Foundation
import Observation
import TagwerkCore

/// A separate private snapshot keeps large uploads out of the daily planner's sync transaction.
@Observable @MainActor
final class BookLibrary {
    private struct State: Codable, Equatable {
        var books: [String: ReadingBook] = [:]
        var active: String?
        var owner: String?
        var baseline: CloudRows = [:]
        var files: [String: UUID] = [:]
        var cleanup: Set<UUID> = []
    }
    private var state = State()
    private let folder: URL
    private var readable = true
    private var database: (any CloudDatabase)?
    private weak var cloud: CloudSync?
    @ObservationIgnored private var syncing: Task<Void, Never>?
    private var retry = false
    private var generation = 0
    private var localIDs = Set<String>()
    private(set) var busy = false
    private(set) var review: CloudConflictReview?
    private(set) var syncError: String?
    var error: String?
    var books: [ReadingBook] { state.books.values.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
    var active: ReadingBook? { state.active.flatMap { state.books[$0] } }
    var enabled: Bool { cloud?.enabled == true }
    var configured: Bool { database != nil }
    var pending: Bool {
        if state.books.isEmpty && state.baseline.isEmpty && state.cleanup.isEmpty { return false }
        return !state.cleanup.isEmpty || (try? rows(state).mapValues(CloudSnapshot.digest)) != state.baseline
    }

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "ReadingBooks")) {
        self.folder = folder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try BookPDF.protect(folder)
            let file = folder.appending(path: "library.plist")
            if FileManager.default.fileExists(atPath: file.path) {
                state = try PropertyListDecoder().decode(State.self, from: Data(contentsOf: file))
            }
            for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                let key = url.deletingPathExtension().lastPathComponent
                if url.pathExtension == "pdf", state.books[key] != nil { localIDs.insert(key) }
                else if url.pathExtension == "pdf" || url.pathExtension == "partial" { try? FileManager.default.removeItem(at: url) }
            }
        } catch {
            readable = false
            self.error = String(localized: "Bibliothek gesperrt oder beschädigt. Entsperre das Gerät und starte Tagwerk erneut.")
        }
    }

    func connect(_ database: any CloudDatabase, cloud: CloudSync) {
        self.database = database
        self.cloud = cloud
        cloud.books = self
    }

    func file(_ id: String) -> URL { folder.appending(path: id + ".pdf") }
    func temporary() -> URL { folder.appending(path: UUID().uuidString + ".partial") }
    func stored(_ id: String) -> Bool { localIDs.contains(id) }
    func uploaded(_ id: String) -> Bool { state.files["BookFile/" + id] != nil }
    func book(_ id: String) -> ReadingBook? { state.books[id] }

    private func persist(_ next: State) throws {
        guard readable else { throw CloudFailure.invalidData }
        try PropertyListEncoder().encode(next).write(to: folder.appending(path: "library.plist"),
                                                    options: [.atomic, .completeFileProtection])
        let removed = Set(state.books.keys).subtracting(next.books.keys)
        state = next
        for id in removed { removeDownload(id) }
    }

    func removeDownload(_ id: String) {
        guard uploaded(id) || state.books[id] == nil else { return }
        guard stored(id) else { return }
        do {
            try FileManager.default.removeItem(at: file(id))
            localIDs.remove(id)
        } catch { self.error = error.localizedDescription }
    }

    func install(_ book: ReadingBook, copy: URL) throws {
        guard book.valid else { throw CloudFailure.invalidData }
        if !stored(book.id) {
            try FileManager.default.moveItem(at: copy, to: file(book.id))
            localIDs.insert(book.id)
        }
        guard state.books[book.id] == nil else { return }
        var next = state
        next.books[book.id] = book
        next.active = book.id
        do { try persist(next) } catch { removeDownload(book.id); throw error }
        requestSync()
    }

    func update(_ expected: ReadingBook, activate: Bool? = nil, delete: Bool = false,
                change: (inout ReadingBook) -> Void = { _ in }) {
        do {
            try saveUpdate(expected, activate: activate, delete: delete, change: change)
        } catch {
            self.error = error.message
        }
    }

    enum UpdateFailure: Error, Equatable {
        case changed
        case write(String)

        var message: String {
            switch self {
            case .changed: String(localized: "Der Lesestand hat sich geändert. Prüfe den Abschnitt erneut.")
            case .write(let detail): detail
            }
        }
    }

    func saveUpdate(_ expected: ReadingBook, activate: Bool? = nil, delete: Bool = false,
                    change: (inout ReadingBook) -> Void) throws(UpdateFailure) {
        guard state.books[expected.id] == expected else { throw .changed }
        var next = state
        var item = expected
        change(&item)
        next.books[item.id] = delete ? nil : item
        if delete || activate == false {
            if next.active == item.id { next.active = nil }
        } else if activate == true { next.active = item.id }
        do { try persist(next) } catch { throw .write(error.localizedDescription) }
        requestSync()
    }

    private func rows(_ value: State) throws -> CloudRows {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var data: CloudRows = ["library/version": Data([1])]
        for item in value.books.values { data["BookFile/" + item.id] = try encoder.encode(item) }
        if let active = value.active { data["library/active"] = Data(active.utf8) }
        return data
    }

    func download(_ id: String) async throws {
        guard enabled, let database, let asset = state.files["BookFile/" + id],
              let owner = state.owner, try await database.account() == owner else { throw CloudFailure.unavailable }
        let url = temporary()
        defer { try? FileManager.default.removeItem(at: url) }
        try await database.download(asset, to: url)
        try BookPDF.protect(url)
        let hash = try await Task.detached { try BookPDF.digest(url) }.value
        guard hash == id, enabled, try await database.account() == owner,
              state.books[id] != nil, state.files["BookFile/" + id] == asset else { throw BookPDF.Failure.damaged }
        if stored(id) { return }
        try FileManager.default.moveItem(at: url, to: file(id))
        localIDs.insert(id)
    }

    func waitForSync() async {
        while let current = syncing { await current.value }
    }

    func stopSync() {
        review = nil
        generation += 1
        syncing?.cancel()
        retry = false
    }

    func requestSync(_ resolution: CloudResolution? = nil) {
        guard readable, enabled, let database else { return }
        guard syncing == nil else { retry = true; return }
        review = nil
        let token = generation
        busy = true
        syncing = Task {
            defer {
                busy = false
                syncing = nil
                if retry { retry = false; requestSync() }
            }
            do {
                try await reconcile(database, resolution: resolution)
                syncError = nil
                review = nil
            } catch CloudFailure.conflict {
                syncError = String(localized: "Bücher wurden auf beiden Geräten geändert. Welche Änderungen sollen bei Konflikten gelten?")
            } catch CloudFailure.changed {
                retry = true
            } catch CloudFailure.accountChanged {
                syncError = String(localized: "Der Apple Account hat gewechselt. Melde dich mit dem bisherigen Account an, um fortzufahren.")
            } catch let failure as CKError where failure.code == .quotaExceeded {
                syncError = String(localized: "iCloud-Speicher voll. Schaffe Platz und versuche es erneut.")
            } catch {
                if token == generation { syncError = String(localized: "Bücher noch nicht abgeglichen. Prüfe iCloud und die Verbindung.") }
            }
        }
    }

    private func reconcile(_ database: any CloudDatabase, resolution: CloudResolution?) async throws {
        let owner = try await database.account()
        if let previous = state.owner, previous != owner { throw CloudFailure.accountChanged }
        try cloud?.verifyAccount(owner)
        if state.owner == nil && !state.books.isEmpty {
            var next = state
            next.owner = owner
            try persist(next)
        }
        let remote = try await database.load()
        try Task.checkCancellation()
        guard remote != nil || state.baseline.isEmpty else { throw CloudFailure.missingSnapshot }
        guard try await database.account() == owner else { throw CloudFailure.accountChanged }
        if !state.cleanup.isEmpty {
            // A timed-out manifest write may actually have succeeded. Never remove a live asset.
            let live = Set(remote?.files.values.map { $0 } ?? [])
            var remaining = state.cleanup.subtracting(live)
            for id in state.cleanup.subtracting(live) {
                try Task.checkCancellation()
                try await database.removeAsset(id, account: owner)
                remaining.remove(id)
            }
            var clean = state
            clean.cleanup = remaining
            try persist(clean)
        }
        if remote == nil && state.books.isEmpty { return }
        guard remote == nil || remote?.rows["library/version"] == Data([1]) else { throw CloudFailure.newerVersion }
        let original = state
        let here = try rows(original)
        let merged: CloudRows
        switch CloudMerge.merge(local: here, remote: remote?.rows ?? [:], baseline: original.baseline,
                                defaults: [:], resolution: resolution) {
        case .merged(let rows):
            merged = rows
        case .needsReview(let current):
            review = current
            throw CloudFailure.conflict
        }
        guard merged["library/version"] == Data([1]) else { throw CloudFailure.newerVersion }
        var next = original
        next.owner = owner
        next.books = [:]
        next.active = merged["library/active"].flatMap { String(data: $0, encoding: .utf8) }
        var snapshot = CloudSnapshot(rows: merged)
        var uploads: [UUID: URL] = [:]
        for (key, data) in merged where key.hasPrefix("BookFile/") {
            let item = try JSONDecoder().decode(ReadingBook.self, from: data)
            guard item.valid, key == "BookFile/" + item.id else { throw CloudFailure.invalidData }
            next.books[item.id] = item
            if let asset = remote?.files[key] {
                snapshot.files[key] = asset
            } else {
                let url = file(item.id)
                guard stored(item.id), try await Task.detached(operation: { try BookPDF.digest(url) }).value == item.id
                else { throw CloudFailure.invalidData }
                let asset = UUID()
                uploads[asset] = url
                snapshot.files[key] = asset
            }
        }
        if let active = next.active, next.books[active] == nil {
            next.active = nil
            snapshot.rows["library/active"] = nil
        }
        try Task.checkCancellation()
        guard state == original else { throw CloudFailure.changed }
        if snapshot != remote {
            let replaced = Set(remote?.files.values.map { $0 } ?? []).subtracting(snapshot.files.values)
            var journal = original
            journal.cleanup = replaced.union(uploads.keys)
            if journal != original { try persist(journal) }
            try await database.publish(snapshot, uploads: uploads, replacing: remote, account: owner)
        }
        if resolution != nil, snapshot == remote {
            guard try await database.load() == remote else { throw CloudFailure.changed }
        }
        try Task.checkCancellation()
        guard try await database.account() == owner else { throw CloudFailure.accountChanged }
        try Task.checkCancellation()
        next.cleanup = state.cleanup.subtracting(snapshot.files.values)
        next.files = snapshot.files
        next.baseline = snapshot.rows.mapValues(CloudSnapshot.digest)
        var comparison = state
        comparison.cleanup = original.cleanup
        if comparison != original {
            // Preserve edits made during an upload and merge against the acknowledged local rows.
            var latest = state
            for key in Set(here.keys).union(next.baseline.keys) where here[key] == snapshot.rows[key] {
                latest.baseline[key] = next.baseline[key]
                latest.files[key] = next.files[key]
            }
            try persist(latest)
            throw CloudFailure.changed
        }
        if next != state { try persist(next) }
        if !next.cleanup.isEmpty { retry = true }
    }
}
