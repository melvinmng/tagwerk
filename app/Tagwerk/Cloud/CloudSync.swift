import Foundation
import Observation
import SwiftData

@Observable
@MainActor
final class CloudSync {
    private struct Checkpoint: Codable {
        var account: String
        var hashes: CloudRows?
        var date: Date?
    }

    private(set) var enabled: Bool
    private(set) var running = false
    private(set) var lastSync: Date?
    private(set) var failure: CloudFailure?
    @ObservationIgnored private let local: CloudLocalStore
    @ObservationIgnored private let database: any CloudDatabase
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let checkpointURL: URL
    @ObservationIgnored private let flush: () -> Void
    @ObservationIgnored private let refresh: () async -> Void
    @ObservationIgnored private var discover: Bool
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var observer: (any NSObjectProtocol)?
    @ObservationIgnored private var requested = false
    @ObservationIgnored private var resetHistory = false
    private static let preference = "tagwerk.cloud.enabled"

    init(local: CloudLocalStore, database: any CloudDatabase, defaults: UserDefaults = .standard,
         checkpointURL: URL = URL.applicationSupportDirectory.appending(path: "cloud-checkpoint.plist"),
         freshInstall: Bool, flush: @escaping () -> Void = {}, refresh: @escaping () async -> Void = {}) {
        self.local = local
        self.database = database
        self.defaults = defaults
        self.checkpointURL = checkpointURL
        self.flush = flush
        self.refresh = refresh
        // Never apply an old deletion baseline to a newly created SwiftData store.
        if freshInstall, FileManager.default.fileExists(atPath: checkpointURL.path) {
            self.resetHistory = true
        }
        self.enabled = defaults.bool(forKey: Self.preference)
        self.discover = defaults.object(forKey: Self.preference) == nil &&
            (freshInstall || defaults.bool(forKey: "tagwerk.cloud.discover"))
        defaults.set(discover, forKey: "tagwerk.cloud.discover")
        lastSync = (try? checkpoint())?.date
    }

    func observe(_ context: ModelContext) {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.enabled else { return }
                self.schedule()
            }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func setEnabled(_ value: Bool) {
        guard !running else { return }
        discover = false
        defaults.set(false, forKey: "tagwerk.cloud.discover")
        defaults.set(value, forKey: Self.preference)
        enabled = value
        failure = nil
        scheduled?.cancel()
        if value { Task { await sync() } }
    }

    private func schedule() {
        scheduled?.cancel()
        scheduled = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            self?.scheduled = nil
            await self?.sync()
        }
    }

    private func checkpoint() throws -> Checkpoint? {
        guard FileManager.default.fileExists(atPath: checkpointURL.path) else { return nil }
        return try PropertyListDecoder().decode(Checkpoint.self, from: Data(contentsOf: checkpointURL))
    }

    private func save(_ checkpoint: Checkpoint) throws {
        try FileManager.default.createDirectory(at: checkpointURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListEncoder().encode(checkpoint).write(to: checkpointURL, options: [.atomic, .completeFileProtection])
        lastSync = checkpoint.date
    }

    func sync(choice: CloudChoice? = nil) async {
        guard enabled || discover else { return }
        guard !running else { requested = true; return }
        running = true
        defer {
            running = false
            if requested { requested = false; schedule() }
        }
        do {
            try await reconcile(choice: choice)
            failure = nil
        } catch CloudFailure.changed {
            requested = true
        } catch let error as CloudFailure {
            failure = error
        } catch is DecodingError {
            failure = .invalidData
        } catch {
            failure = .unavailable
        }
    }

    private func reconcile(choice: CloudChoice?) async throws {
        var state = try checkpoint()
        if resetHistory {
            state?.hashes = nil
            state?.date = nil
            if let state { try save(state) }
            resetHistory = false
        }
        let account = try await database.account()
        if let state, state.account != account { throw CloudFailure.accountChanged }
        let remote = try await database.load()
        try Task.checkCancellation()
        guard try await database.account() == account else { throw CloudFailure.accountChanged }
        if remote == nil, state?.hashes != nil { throw CloudFailure.missingSnapshot }
        if discover {
            // An empty installation may resume an existing account's synchronization. Never
            // create a snapshot for a new user without an explicit decision.
            discover = false
            defaults.set(false, forKey: "tagwerk.cloud.discover")
            guard remote != nil else { return }
            enabled = true
            defaults.set(true, forKey: Self.preference)
        }
        if state == nil { try save(Checkpoint(account: account)) }
        flush()
        let original = try local.read()
        let merged: CloudRows
        if let remote {
            let here = state?.hashes == nil ? try local.aligned(with: remote.rows) : original
            let initial = try local.defaults()
            guard initial.keys.allSatisfy({ remote.rows[$0] != nil }) else { throw CloudFailure.invalidData }
            merged = try CloudMerge.merge(local: here, remote: remote.rows, baseline: state?.hashes, defaults: initial, choice: choice)
        } else {
            merged = original
        }

        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        var snapshot = CloudSnapshot(rows: merged)
        var uploads: [UUID: URL] = [:]
        var downloads: [String: URL] = [:]
        for (key, value) in merged where CloudSnapshot.isFile(key) {
            if let remote, value == remote.rows[key], let id = remote.files[key] {
                snapshot.files[key] = id
                if original[key] != value {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let url = folder.appending(path: id.uuidString)
                    try await database.download(id, to: url)
                    downloads[key] = url
                }
            } else {
                let id = UUID()
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appending(path: id.uuidString)
                try FileManager.default.copyItem(at: local.file(for: key), to: url)
                let metadata = try JSONDecoder().decode(NoteAttachmentBackup.self, from: value)
                guard try CloudSnapshot.digest(Data(contentsOf: url, options: .mappedIfSafe)) == metadata.data else {
                    throw CloudFailure.changed
                }
                uploads[id] = url
                snapshot.files[key] = id
            }
        }
        try Task.checkCancellation()
        if snapshot != remote {
            try await database.publish(snapshot, uploads: uploads, replacing: remote, account: account)
        }
        if merged != original {
            guard try await database.account() == account else { throw CloudFailure.accountChanged }
            try Task.checkCancellation()
            flush()
            guard try local.read() == original else { throw CloudFailure.changed }
            try local.apply(merged, downloads: downloads)
        }
        try save(Checkpoint(account: account, hashes: merged.mapValues(CloudSnapshot.digest), date: Date()))
        if merged != original { await refresh() }
    }
}
