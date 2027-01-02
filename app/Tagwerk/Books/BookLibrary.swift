import CloudKit
import Foundation
import Observation
import TagwerkCore

/// A separate private snapshot keeps large uploads out of the daily planner's sync transaction.
@Observable @MainActor
final class BookLibrary {
    private struct State: Codable, Equatable {
        var books: [String: ReadingBook] = [:]
        var activeIDs: Set<String> = []
        /// Unconfirmed reading time belongs to this device, outside snapshots and cloud rows.
        var readingFocusIDs: [String: UUID] = [:]
        var owner: String?
        var baseline: CloudRows = [:]
        var files: [String: UUID] = [:]
        var cleanup: Set<UUID> = []

        private enum CodingKeys: CodingKey { case books, activeIDs, owner, baseline, files, cleanup, readingFocusIDs }
        private enum LegacyKeys: CodingKey { case active }

        init() {}

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            books = try values.decode([String: ReadingBook].self, forKey: .books)
            guard books.allSatisfy({ $0.key == $0.value.id && $0.value.valid }) else { throw CloudFailure.invalidData }
            if values.contains(.activeIDs) {
                activeIDs = try values.decode(Set<String>.self, forKey: .activeIDs)
            } else {
                let legacy = try decoder.container(keyedBy: LegacyKeys.self)
                if let id = try legacy.decodeIfPresent(String.self, forKey: .active) { activeIDs = [id] }
            }
            activeIDs.formIntersection(books.keys)
            readingFocusIDs = try values.decodeIfPresent([String: UUID].self, forKey: .readingFocusIDs) ?? [:]
            owner = try values.decodeIfPresent(String.self, forKey: .owner)
            baseline = BookPlanSync.migrateBaseline(try values.decode(CloudRows.self, forKey: .baseline))
            files = try values.decode([String: UUID].self, forKey: .files)
            cleanup = try values.decodeIfPresent(Set<UUID>.self, forKey: .cleanup) ?? []
        }

        func rows() throws -> CloudRows {
            try BookPlanSync.localRows(books: books, activeIDs: activeIDs)
        }
    }

    private enum SyncFailure: Error {
        case missingPDF(String)
    }

    @ObservationIgnored weak var readingTimer: FocusTimerModel? {
        didSet {
            readingTimer?.canContinueReading = { [weak self] token in
                guard let self else { return false }
                return state.readingFocusIDs.contains { id, value in
                    value == token && state.activeIDs.contains(id)
                }
            }
        }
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
    private(set) var conflict: Conflict?
    var review: CloudConflictReview? { conflict?.review }
    private(set) var syncError: String?
    var error: String?
    var books: [ReadingBook] {
        state.books.values.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    var activeIDs: Set<String> { state.activeIDs }
    var activeBooks: [ReadingBook] { books.filter { activeIDs.contains($0.id) } }
    /// Compatibility for the import editor's presence check.
    var active: ReadingBook? { activeBooks.first }

    func sessions(on day: PlanDay) -> [ReadingBook] {
        activeBooks.filter { $0.due(day) || $0.position.action == day }
    }

    /// A single, immutable metadata revision. Account, cache and sync state are device-specific.
    struct Snapshot: Codable, Equatable, Sendable {
        let books: [String: ReadingBook]
        let activeIDs: Set<String>
    }

    /// Freeze both sides with the review, so a later edit cannot silently change what a choice means.
    struct Conflict {
        let review: CloudConflictReview
        let local: Snapshot
        let remote: Snapshot

        var bookIDs: [String] {
            Set(review.items.compactMap { $0.key.split(separator: "/").last.map(String.init) }).sorted()
        }
    }

    func snapshot() throws -> Snapshot {
        guard readable else { throw CloudFailure.invalidData }
        return Snapshot(books: state.books, activeIDs: state.activeIDs)
    }

    func backupMetadata() throws -> ReadingLibraryBackup {
        let current = try snapshot()
        return try ReadingLibraryBackup(books: Array(current.books.values), activeIDs: current.activeIDs)
    }

    func checkRestore(_ metadata: ReadingLibraryBackup) throws {
        guard readable, !busy, conflict == nil else { throw CloudFailure.changed }
        try metadata.validate()
    }

    struct MetadataRestore {
        let commit: @MainActor () -> Void
        let rollback: @MainActor () throws -> Void
    }

    /// Stage the fallible file write first. The synchronous restore publishes the plan and
    /// releases invalidated timers only after the other stores, including alarms, succeed.
    func stageMetadataRestore(_ metadata: ReadingLibraryBackup) throws -> MetadataRestore {
        try checkRestore(metadata)
        let previous = state
        var next = state
        for book in metadata.books {
            next.books[book.id] = book
            next.activeIDs.remove(book.id)
        }
        next.activeIDs.formUnion(metadata.activeIDs)
        let staged = reconcilingDrafts(in: next)
        if previous != staged { try write(staged) }
        return MetadataRestore(commit: { [self] in
            if previous != staged { publish(staged) }
        }, rollback: { [self] in
            guard state == previous else { throw CloudFailure.changed }
            if previous != staged { try write(previous) }
        })
    }

    /// Restored plans may precede their PDFs. Keep such plans local until reimport or a matching
    /// cloud asset appears. Never hide a formerly synced book from deletion/conflict detection.
    private func awaitingPDF(in value: State, remote: CloudSnapshot? = nil) -> Set<String> {
        Set(value.books.keys.filter { id in
            let key = "BookFile/" + id
            return !stored(id) && value.baseline[key] == nil && value.files[key] == nil && remote?.files[key] == nil
        })
    }

    var enabled: Bool { cloud?.enabled == true }
    var configured: Bool { database != nil }
    var hasPlansAwaitingPDF: Bool { !awaitingPDF(in: state).isEmpty }
    var pending: Bool {
        var ready = state
        for id in awaitingPDF(in: state) { ready.books[id] = nil }
        if ready.books.isEmpty && ready.baseline.isEmpty && ready.cleanup.isEmpty { return false }
        return !ready.cleanup.isEmpty || (try? ready.rows().mapValues(CloudSnapshot.digest)) != ready.baseline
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
    func stored(_ id: String) -> Bool {
        localIDs.contains(id) && FileManager.default.fileExists(atPath: file(id).path)
    }
    func uploaded(_ id: String) -> Bool { state.files["BookFile/" + id] != nil }
    func book(_ id: String) -> ReadingBook? { state.books[id] }

    func readingFocusID(for id: String) -> UUID? { state.readingFocusIDs[id] }

    /// An unreadable library cannot establish that a local session is safe to replace.
    var pendingReadingIDs: Set<UUID>? { readable ? Set(state.readingFocusIDs.values) : nil }

    func setReadingFocusID(_ id: UUID?, for expected: ReadingBook) throws(UpdateFailure) {
        guard book(expected.id) == expected, activeIDs.contains(expected.id) else { throw .changed }
        guard state.readingFocusIDs[expected.id] != id else { return }
        var next = state
        next.readingFocusIDs[expected.id] = id
        do { try persist(next) } catch { throw .write(error.localizedDescription) }
    }

    private func persist(_ proposed: State) throws {
        let next = reconcilingDrafts(in: proposed)
        try write(next)
        publish(next)
    }

    private func reconcilingDrafts(in proposed: State) -> State {
        var next = proposed
        // Consume a draft atomically with its section. A bookmark or title change leaves it intact.
        for (id, token) in state.readingFocusIDs where next.readingFocusIDs[id] == token {
            guard next.activeIDs.contains(id), let old = state.books[id], let new = next.books[id] else {
                next.readingFocusIDs[id] = nil
                continue
            }
            if old.position.read != new.position.read || old.position.action != new.position.action ||
                old.position.next != new.position.next || old.position.budget != new.position.budget ||
                old.last != new.last || old.chapters != new.chapters {
                next.readingFocusIDs[id] = nil
            }
        }
        return next
    }

    private func write(_ next: State) throws {
        guard readable else { throw CloudFailure.invalidData }
        try PropertyListEncoder().encode(next).write(to: folder.appending(path: "library.plist"),
                                                    options: [.atomic, .completeFileProtection])
    }

    private func publish(_ next: State) {
        let removed = Set(state.books.keys).subtracting(next.books.keys)
        // A plan can also be paused, replaced or deleted on another device.
        if let timer = readingTimer, let id = timer.session?.readingID,
           state.readingFocusIDs.values.contains(id), !next.readingFocusIDs.values.contains(id) {
            Task {
                guard timer.session?.readingID == id else { return }
                await timer.stop()
            }
        }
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
        // The scanner already verified the digest. A restored plan may contain corrected chapter titles.
        guard (state.books[book.id] ?? book).valid else { throw CloudFailure.invalidData }
        let installsFile = !stored(book.id)
        if installsFile {
            try FileManager.default.moveItem(at: copy, to: file(book.id))
            localIDs.insert(book.id)
        }
        guard state.books[book.id] == nil else {
            if installsFile { requestSync() }
            return
        }
        var next = state
        next.books[book.id] = book
        next.activeIDs.insert(book.id)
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
        guard delete || activate != nil || activeIDs.contains(expected.id) else { throw .changed }
        var next = state
        var item = expected
        change(&item)
        guard item.id == expected.id, item.valid else { throw .changed }
        next.books[item.id] = delete ? nil : item
        if delete || activate == false {
            next.activeIDs.remove(item.id)
        } else if activate == true {
            next.activeIDs.insert(item.id)
        }
        guard next != state else { return }
        do { try persist(next) } catch { throw .write(error.localizedDescription) }
        requestSync()
    }

    func resume(_ book: ReadingBook, on day: PlanDay) {
        guard !activeIDs.contains(book.id), book.position.read < book.last else { return }
        update(book, activate: true) { item in
            if item.position.next < day { item.change { $0.next = day } }
        }
    }

    func download(_ id: String) async throws {
        guard enabled, let database, let asset = state.files["BookFile/" + id],
              let owner = state.owner, try await database.account() == owner else { throw CloudFailure.unavailable }
        let url = temporary()
        defer { try? FileManager.default.removeItem(at: url) }
        try await database.download(asset, to: url)
        try Task.checkCancellation()
        try BookPDF.protect(url)
        let hash = try await Task.detached { try BookPDF.digest(url) }.value
        guard hash == id, enabled, try await database.account() == owner,
              state.books[id] != nil, state.files["BookFile/" + id] == asset else { throw BookPDF.Failure.damaged }
        try Task.checkCancellation()
        if stored(id) { return }
        try FileManager.default.moveItem(at: url, to: file(id))
        localIDs.insert(id)
    }

    func waitForSync() async {
        while let current = syncing { await current.value }
    }

    func stopSync() {
        conflict = nil
        generation += 1
        syncing?.cancel()
        retry = false
    }

    func requestSync(_ resolution: CloudResolution? = nil) {
        guard readable, enabled, let database else { return }
        guard syncing == nil else { retry = true; return }
        conflict = nil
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
                conflict = nil
            } catch CloudFailure.conflict {
                syncError = String(localized: "Bücher wurden auf beiden Geräten geändert. Welche Änderungen sollen bei Konflikten gelten?")
            } catch CloudFailure.changed {
                retry = true
            } catch SyncFailure.missingPDF(let title) {
                syncError = String(localized: "Für „\(title)“ fehlt die PDF-Datei in iCloud. Importiere das Original erneut, um die lokale Fassung zu behalten.")
            } catch CloudFailure.newerVersion {
                syncError = String(localized: "Aktualisiere Tagwerk, um den iCloud-Stand zu lesen.")
            } catch CloudFailure.invalidData, is DecodingError {
                syncError = String(localized: "Die Daten konnten nicht vollständig gelesen werden. Der Abgleich wurde angehalten.")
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
        let there = try BookPlanSync.remoteRows(remote)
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
        let original = state
        var deferred = awaitingPDF(in: original, remote: remote)
        var ready = original
        for id in deferred { ready.books[id] = nil }
        if remote == nil && ready.books.isEmpty { return }
        let here = try ready.rows()
        var merged: CloudRows
        switch CloudMerge.merge(local: here, remote: there, baseline: original.baseline,
                                defaults: [:], resolution: resolution) {
        case .merged(let rows):
            merged = try BookPlanSync.keepingPairs(rows, local: here, remote: there)
        case .needsReview(let current):
            conflict = try Conflict(review: current, local: snapshot(), remote: BookPlanSync.contents(of: there))
            throw CloudFailure.conflict
        }
        // A conflict can keep local progress after another device removed the only PDF.
        // Acknowledge the deletion of the asset without discarding the local plan or blocking other uploads.
        for id in ready.books.keys where !stored(id) && remote?.files["BookFile/" + id] == nil {
            if BookPlanSync.deferUpload(of: id, in: &merged) { deferred.insert(id) }
        }
        let contents = try BookPlanSync.contents(of: merged)
        var next = original
        next.owner = owner
        next.books = contents.books
        next.activeIDs = contents.activeIDs
        for id in deferred {
            next.books[id] = original.books[id]
            if original.activeIDs.contains(id) { next.activeIDs.insert(id) }
        }
        var snapshot = try BookPlanSync.manifest(merged, activeIDs: contents.activeIDs)
        var uploads: [UUID: URL] = [:]
        for item in contents.books.values {
            let key = "BookFile/" + item.id
            if let asset = remote?.files[key] {
                snapshot.files[key] = asset
            } else {
                let url = file(item.id)
                guard stored(item.id) else { throw SyncFailure.missingPDF(item.title) }
                guard try await Task.detached(operation: { try BookPDF.digest(url) }).value == item.id else {
                    throw CloudFailure.invalidData
                }
                let asset = UUID()
                uploads[asset] = url
                snapshot.files[key] = asset
            }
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
        next.baseline = merged.mapValues(CloudSnapshot.digest)
        var comparison = state
        comparison.cleanup = original.cleanup
        if comparison != original {
            // Preserve edits made during an upload and merge against the acknowledged local rows.
            var latest = state
            // Commit both rows of each unchanged book, including a confirmed remote deletion or
            // a locally deferred PDF. A separate edit must not cause the same review to reappear.
            for id in Set(original.books.keys).union(next.books.keys)
                where latest.books[id] == original.books[id]
                    && latest.activeIDs.contains(id) == original.activeIDs.contains(id) {
                latest.books[id] = next.books[id]
                if next.activeIDs.contains(id) { latest.activeIDs.insert(id) }
                else { latest.activeIDs.remove(id) }
                for key in ["BookFile/" + id, "library/activeIDs/" + id] {
                    latest.baseline[key] = next.baseline[key]
                    latest.files[key] = next.files[key]
                }
            }
            for key in Set(here.keys).union(next.baseline.keys) where here[key] == merged[key] {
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
