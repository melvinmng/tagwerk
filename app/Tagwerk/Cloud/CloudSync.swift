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
        var profileGeneration: UUID?
        var learningVersion: Int?
    }

    private(set) var enabled: Bool
    private(set) var running = false
    private(set) var lastSync: Date?
    private(set) var failure: CloudFailure?
    private(set) var review: CloudConflictReview?
    @ObservationIgnored private let local: CloudLocalStore
    @ObservationIgnored private let database: any CloudDatabase
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let checkpointURL: URL
    @ObservationIgnored private let flush: () -> Void
    @ObservationIgnored private let refresh: () async -> Void
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var observer: (any NSObjectProtocol)?
    @ObservationIgnored nonisolated(unsafe) private var batchObserver: (any NSObjectProtocol)?
    @ObservationIgnored nonisolated(unsafe) private var unlinkObserver: (any NSObjectProtocol)?
    @ObservationIgnored nonisolated(unsafe) private var playbookObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var requested = false
    private var resetMarker: URL { checkpointURL.appendingPathExtension("reset") }
    @ObservationIgnored private var resetHistory = false
    @ObservationIgnored private var lastSyncedRemote: CloudSnapshot?
    @ObservationIgnored private var learningCache: LearningCloud.Cache = [:]
    @ObservationIgnored weak var books: BookLibrary?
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
        // New installations and upgrades start enabled unless this device explicitly opted out.
        self.enabled = defaults.object(forKey: Self.preference) == nil || defaults.bool(forKey: Self.preference)
        lastSync = freshInstall || FileManager.default.fileExists(atPath: resetMarker.path) ? nil : (try? checkpoint())?.date
    }

    func observe(_ context: ModelContext, experiments: ExperimentStore? = nil) {
        guard observer == nil else { return }
        local.enableChangeTracking()
        local.focusProfiles.catalogDidChange = { [weak self] in
            guard let self, self.enabled else { return }
            self.schedule()
        }
        // The experiment writer has its own rollback scope. Its saves do not appear
        // in the main context's notification stream.
        experiments?.didSave = { [weak self] in
            guard let self else { return }
            self.local.markDirty(entityNames: [ExperimentBackup.modelName])
            if self.enabled { self.schedule() }
        }
        batchObserver = NotificationCenter.default.addObserver(forName: TaskBatchAppWriter.didCommit,
                                                                object: context.container.mainContext, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.didSave([LocalTaskBackup.modelName, TaskLoadBackup.modelName, TaskActivityBackup.modelName,
                               WaitingMarkBackup.modelName, NoteBackup.modelName, FriendBackup.modelName,
                               FriendContactBackup.modelName])
            }
        }
        unlinkObserver = NotificationCenter.default.addObserver(forName: EventLinkStore.didUnlink, object: context,
                                                                 queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.didSave([EventTaskLinkBackup.modelName]) }
        }
        playbookObserver = NotificationCenter.default.addObserver(forName: PlaybookStore.didCommit, object: context,
                                                                   queue: nil) { [weak self] _ in
            // PlaybookStore posts synchronously on the main actor after a successful save.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.local.markDirty(entityNames: [PlaybookBackup.modelName])
                if self.enabled { self.schedule() }
            }
        }
        observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { [weak self] notification in
            let entityNames = Self.changedEntityNames(in: notification)
            // A save between a download and the final read must invalidate the cache before
            // another main-actor task can resume and overwrite that edit.
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.didSave(entityNames) }
            } else {
                Task { @MainActor in self?.didSave(entityNames) }
            }
        }
    }

    /// DecisionStore saves through isolated contexts outside the main-context observer.
    func decisionsDidChange() {
        didSave([DecisionBackup.modelName])
    }

    private func didSave(_ entityNames: Set<String>?) {
        if let entityNames = entityNames ?? local.savingEntityNames {
            guard local.markDirty(entityNames: entityNames) else { return }
        } else {
            local.markAllDirty()
        }
        if enabled { schedule() }
    }

    private nonisolated static func changedEntityNames(in notification: Notification) -> Set<String>? {
        guard let userInfo = notification.userInfo else { return nil }
        let keys: [ModelContext.NotificationKey] = [.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers]
        var names: Set<String> = []
        var foundKey = false
        for key in keys {
            guard let value = userInfo[key] ?? userInfo[key.rawValue] else { continue }
            foundKey = true
            if let identifiers = value as? [PersistentIdentifier] {
                names.formUnion(identifiers.map(\.entityName))
            } else if let identifiers = value as? Set<PersistentIdentifier> {
                names.formUnion(identifiers.map(\.entityName))
            } else {
                return nil
            }
        }
        return foundKey ? names : nil
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let batchObserver { NotificationCenter.default.removeObserver(batchObserver) }
        if let unlinkObserver { NotificationCenter.default.removeObserver(unlinkObserver) }
        if let playbookObserver { NotificationCenter.default.removeObserver(playbookObserver) }
    }

    func setEnabled(_ value: Bool) {
        guard !running else { return }
        defaults.set(value, forKey: Self.preference)
        enabled = value
        if !value {
            books?.stopSync()
            learningCache = [:]
        }
        failure = nil
        review = nil
        scheduled?.cancel()
        if value {
            local.markAllDirty()
            lastSyncedRemote = nil
            Task { await sync() }
        }
    }

    private func schedule() {
        scheduled?.cancel()
        scheduled = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            self?.scheduled = nil
            await self?.sync()
        }
    }

    func verifyAccount(_ account: String) throws {
        if let saved = try checkpoint(), saved.account != account { throw CloudFailure.accountChanged }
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

    func sync(resolution: CloudResolution? = nil) async {
        guard enabled else { return }
        guard !running else { requested = true; return }
        running = true
        defer {
            running = false
            if requested { requested = false; schedule() }
        }
        do {
            do {
                try await reconcile(resolution: resolution)
            } catch CloudFailure.changed where resolution != nil {
                // A concurrent write invalidated the attempt. Never replay a destructive choice.
                try await reconcile(resolution: nil)
            }
            books?.requestSync()
            failure = nil
            review = nil
        } catch CloudFailure.changed {
            requested = true
        } catch let error as CloudFailure {
            failure = error
            if error != .conflict { review = nil }
        } catch is DecodingError {
            failure = .invalidData
            review = nil
        } catch {
            failure = .unavailable
            review = nil
        }
    }

    private func reconcile(resolution: CloudResolution?) async throws {
        var state = try checkpoint()
        // A replaced local store cannot use old deletion hashes, even after an
        // offline restart. Keep the checkpoint intact until the reader accepts the head.
        if resetHistory {
            try Data().write(to: resetMarker, options: [.atomic, .completeFileProtection])
            resetHistory = false
        }
        let account = try await database.account()
        if let state, state.account != account { throw CloudFailure.accountChanged }
        let remote = try await database.load()
        try Task.checkCancellation()
        guard try await database.account() == account else { throw CloudFailure.accountChanged }

        if let remote {
            try remote.validateLearningVersion()
            guard (remote.learningVersion ?? 0) >= (state?.learningVersion ?? 0) else {
                throw CloudFailure.newerVersion
            }
            if let version = remote.playbooksVersion, version != 1 { throw CloudFailure.newerVersion }
            try FocusProfileCloud.validateVersion(of: remote)
            try RecallCloud.validateKeys(in: remote.rows)
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        if FileManager.default.fileExists(atPath: resetMarker.path) {
            if let remote { _ = try CounterCloud.decode(remote.rows) }
            state?.hashes = nil
            state?.date = nil
            if let state { try save(state) }
            try FileManager.default.removeItem(at: resetMarker)
        }
        if remote == nil, state?.hashes != nil { throw CloudFailure.missingSnapshot }
        if state == nil { try save(Checkpoint(account: account)) }
        flush()
        let checkingConflicts = review != nil || resolution != nil
        if !checkingConflicts, !local.hasPendingLocalChanges, let remote, remote == lastSyncedRemote, state?.hashes != nil {
            return
        }
        var expanded: CloudRows?
        if let remote, remote.learningAssets != nil {
            expanded = try await database.expandedRows(for: remote, using: learningCache, in: folder)
            guard try await database.account() == account else { throw CloudFailure.accountChanged }
            try Task.checkCancellation()
            flush()
        }
        // Reading consumes dirty flags. A failed publish must retry even when the remote did not change.
        lastSyncedRemote = nil
        let original = try local.read(forceFullRefresh: checkingConflicts)
        let merged: CloudRows
        let playbookPrefix = PlaybookBackup.modelName + "/"
        let hasLocalPlaybooks = original.keys.contains { $0.hasPrefix(playbookPrefix) }
        var tracksPlaybooks = false
        if let remote {
            let incoming = expanded ?? remote.rows
            _ = try FocusProfileCloud.catalog(in: incoming)
            try local.checkFocusHistory(in: incoming)
            let playbooks = try CloudLocalStore.playbooks(from: incoming)
            tracksPlaybooks = remote.playbooksVersion != nil || !playbooks.isEmpty
            var baseline = FocusProfileCloud.baseline(state?.hashes, for: remote)
            // The excluded index can disappear while SwiftData and its checkpoint survive.
            // Keep other tables' history even if a new profile was saved before reconnecting.
            if remote.focusProfilesVersion != nil, !local.focusProfiles.matchesCheckpoint(generation: state?.profileGeneration) {
                baseline = baseline?.filter { !FocusProfileCloud.isProfile($0.key) }
            }
            if !tracksPlaybooks && hasLocalPlaybooks {
                // Older clients cannot express a playbook deletion, even after a previous sync.
                baseline = baseline?.filter { !$0.key.hasPrefix(playbookPrefix) }
            }
            _ = try CloudLocalStore.sleepNights(from: incoming)
            let remoteExperiments = try CloudLocalStore.experiments(from: incoming)
            let localExperiments = try CloudLocalStore.experiments(from: original)
            do { try ExperimentBackup.checkIdentities(remoteExperiments, against: localExperiments) }
            catch { throw CloudFailure.invalidData }
            try CloudLocalStore.studyGoals(from: incoming)
            let here = state?.hashes == nil ? try local.aligned(with: incoming) : original
            let initial = try local.defaults()
            guard local.requiredPreferenceKeys.allSatisfy({ incoming[$0] != nil }) else { throw CloudFailure.invalidData }
            let remoteRows = try DecisionCloud.migrate(remote: incoming, local: here, baseline: &baseline, defaults: initial)
            var linked = try RecallCloud.linkedConflicts(local: here, remote: remoteRows, baseline: baseline)
            linked.formUnion(try CounterCloud.conflicts(here, remoteRows, baseline))
            linked.formUnion(try LocalTaskCloud.linkedConflicts(local: here, remote: remoteRows, baseline: baseline))
            let reconciled = try RecallCloud.reconcileReviews(local: here, remote: remoteRows,
                                                              baseline: baseline, linked: linked)
            switch CloudMerge.merge(local: reconciled.local, remote: reconciled.remote, baseline: baseline,
                                    defaults: initial, resolution: resolution, linkedConflicts: linked) {
            case .merged(let rows):
                // Individually valid snapshots can still contain two independently started plans.
                _ = try CloudLocalStore.experiments(from: rows)
                // Sharing a unit or answer ID across independently edited goals is invalid.
                if rows != incoming && rows != original { try CloudLocalStore.studyGoals(from: rows) }
                merged = rows
            case .needsReview(let current):
                review = current
                lastSyncedRemote = nil
                throw CloudFailure.conflict
            }
        } else {
            // Wait for portable content or a changed setting before creating the first snapshot.
            guard original != (try local.defaults()) else { return }
            merged = original
        }

        _ = try CounterCloud.decode(merged)
        try CloudLocalStore.validateLearning(in: merged)
        // An older installation with a newer checkpoint could otherwise mistake unsupported rows for local deletions.
        // Each decision is independent and both inputs were validated before the merge.
        _ = try local.requiresDecisionProtection(for: merged)
        var snapshot = CloudSnapshot.forSync(rows: merged, tracksPlaybooks: tracksPlaybooks || hasLocalPlaybooks,
                                             tracksProfiles: remote?.focusProfilesVersion != nil,
                                             tracksLearning: remote?.learningVersion != nil || state?.learningVersion != nil)
        var uploads: [UUID: URL] = [:]
        let stagedLearning = try LearningCloud.stage(&snapshot, previous: remote?.learningAssets,
                                                     requiresAssets: state?.learningVersion == LearningCloud.marker,
                                                     in: folder, uploads: &uploads)
        var downloads: [String: URL] = [:]
        for (key, value) in merged where CloudSnapshot.isFile(key) {
            if let remote, value == remote.rows[key], let id = remote.files[key] {
                snapshot.files[key] = id
                if original[key] != value {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let url = folder.appending(path: id.uuidString)
                    try await database.download(id, to: url)
                    _ = try CloudLocalStore.checkedAttachment(key, metadata: value, at: url)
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
        // Downloads may have suspended this attempt since the reviewed rows were read.
        if snapshot != remote, !downloads.isEmpty, resolution != nil || snapshot.learningVersion != nil {
            flush()
            guard try local.read(forceFullRefresh: true) == original else { throw CloudFailure.changed }
        }
        try await database.publishLearningIfNeeded(snapshot, uploads: uploads, replacing: remote, account: account,
                                                   recoveryURL: checkpointURL.appendingPathExtension("learning"))
        if merged != original {
            // Pure imports have no conditional publish to detect changes during downloads or review.
            if resolution != nil || !downloads.isEmpty || expanded != nil, snapshot == remote {
                guard try await database.load() == remote else { throw CloudFailure.changed }
            }
            guard try await database.account() == account else { throw CloudFailure.accountChanged }
            try Task.checkCancellation()
            flush()
            guard try local.read(forceFullRefresh: checkingConflicts || snapshot.learningVersion != nil) == original else {
                throw CloudFailure.changed
            }
            try local.apply(merged, downloads: downloads)
        }
        do {
            try save(Checkpoint(account: account, hashes: merged.mapValues(CloudSnapshot.digest), date: Date(),
                                profileGeneration: local.focusProfiles.generation, learningVersion: snapshot.learningVersion))
        } catch {
            // The import has already committed, even when the checkpoint cannot be written.
            if merged != original { await refresh() }
            throw error
        }
        learningCache = stagedLearning
        lastSyncedRemote = snapshot
        if merged != original { await refresh() }
    }
}
