import CryptoKit
import Foundation
import HealthBridge
import Observation

/// Device preferences and the outbox contain no Health observations. Only a locally stopped
/// timer can enroll an ID. Migration, restore and cloud refresh never enroll historical rows.
@MainActor @Observable
final class SleepHealthSync {
    private enum Key {
        static let read = "wake.health.read"
        static let write = "wake.health.write"
        static let legacyExports = "wake.health.exports.v1"
        static let exports = "wake.health.exports.v2"
    }

    private struct Export: Codable, Equatable {
        enum Action: String, Codable { case save, delete, complete }
        let version: Int
        var action: Action
        let fingerprint: Data

        init(night: Night, version: Int, action: Action) {
            self.version = version
            self.action = action
            fingerprint = Self.fingerprint(of: night)
        }

        func matches(_ night: Night) -> Bool { fingerprint == Self.fingerprint(of: night) }

        // Bind exactly the fields sent to Health. Absolute instants retain subsecond precision
        // across launches without putting dates or the time zone in the preferences.
        private static func fingerprint(of night: Night) -> Data {
            let start = night.start.timeIntervalSinceReferenceDate.bitPattern
            let end = night.end.timeIntervalSinceReferenceDate.bitPattern
            let payload = "\(night.id.uuidString)|\(start)|\(end)|\(night.timeZoneID ?? "")"
            return Data(SHA256.hash(data: Data(payload.utf8)))
        }
    }

    private let health: (any SleepHealthStoring)?
    private let defaults: UserDefaults
    private let history: SleepHistoryStore
    private(set) var reads: Bool
    private(set) var writes: Bool
    private(set) var requesting: SleepPermission?
    private(set) var readGeneration = UUID()
    private(set) var requestFailed = false
    private(set) var writeDenied = false
    private(set) var writeFailed = false
    @ObservationIgnored private var writeGeneration = UUID()
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var exports: [UUID: Export] {
        didSet {
            if exports.isEmpty { defaults.removeObject(forKey: Key.exports) }
            else { defaults.set(try? JSONEncoder().encode(exports), forKey: Key.exports) }
        }
    }

    init(health: (any SleepHealthStoring)?, defaults: UserDefaults, history: SleepHistoryStore) {
        self.health = health
        self.defaults = defaults
        self.history = history
        reads = health != nil && defaults.bool(forKey: Key.read)
        writes = health != nil && defaults.bool(forKey: Key.write)
        exports = defaults.data(forKey: Key.exports).flatMap { try? JSONDecoder().decode([UUID: Export].self, from: $0) } ?? [:]
        // The previous format cannot prove which times were confirmed locally. Never
        // reconstruct a fingerprint from the current store, which may have been replaced.
        defaults.removeObject(forKey: Key.legacyExports)
    }

    func enable(_ permission: SleepPermission) async {
        guard requesting == nil else { return }
        guard let health else { requestFailed = true; return }
        requesting = permission
        requestFailed = false
        defer { requesting = nil }
        let generation = permission == .read ? readGeneration : writeGeneration
        do {
            try await health.requestSleepPermission(permission)
            switch permission {
            case .read:
                guard generation == readGeneration, !Task.isCancelled else { return }
                // The system never discloses a read denial. This flag records only the app preference.
                defaults.set(true, forKey: Key.read)
                reads = true
                readGeneration = UUID()
            case .write:
                guard generation == writeGeneration, !Task.isCancelled else { return }
                let access = await health.sleepWriteAccess()
                guard generation == writeGeneration, !Task.isCancelled else { return }
                guard access == .allowed else { denyWrite(); return }
                defaults.set(true, forKey: Key.write)
                writes = true
                writeDenied = false
            }
        } catch { requestFailed = true }
    }

    func disableAll() {
        disable(.read)
        disable(.write)
    }

    func disable(_ permission: SleepPermission) {
        switch permission {
        case .read:
            reads = false
            readGeneration = UUID()
            defaults.removeObject(forKey: Key.read)
        case .write:
            writes = false
            writeGeneration = UUID()
            defaults.removeObject(forKey: Key.write)
            exports = [:]
            worker?.cancel()
            worker = nil
            writeDenied = false
            writeFailed = false
        }
    }

    private func denyWrite() {
        disable(.write)
        writeDenied = true
    }

    func observations(in interval: DateInterval) async throws -> [HealthSleepInterval] {
        guard reads, let health else { return [] }
        let generation = readGeneration
        let observations = try await health.foreignSleep(in: interval)
        guard generation == readGeneration, !Task.isCancelled else { return [] }
        return observations
    }

    /// Enqueue before committing the staged stop, so a failed local save can still be retried.
    func stageStop(_ night: Night) {
        guard writes, night.duration > 0, exports[night.id] == nil else { return }
        exports[night.id] = Export(night: night, version: 1, action: .save)
    }

    func changedEnd(from original: Night, to updated: Night) {
        guard original.id == updated.id, original.start == updated.start, original.timeZoneID == updated.timeZoneID else { return }
        enqueue(updated, replacing: original, action: .save)
        schedule()
    }

    func setDeleted(_ deleted: Bool, for nights: [Night]) {
        for night in nights { enqueue(night, replacing: night, action: deleted ? .delete : .save) }
        schedule()
    }

    private func enqueue(_ night: Night, replacing original: Night, action: Export.Action) {
        guard writes, let previous = exports[original.id] else { return }
        // A local edit of an imported replacement must not inherit the previous timer's enrollment.
        guard previous.matches(original) else {
            exports[original.id] = nil
            return
        }
        exports[night.id] = Export(night: night, version: previous.version + 1, action: action)
    }

    func schedule() {
        guard writes, worker == nil, defaults.object(forKey: SleepSession.pendingKey) == nil,
              exports.values.contains(where: { $0.action != .complete }) else { return }
        let generation = writeGeneration
        worker = Task {
            await drain(generation: generation)
            if generation == writeGeneration { worker = nil }
        }
    }

    func refreshWriteAccess() async {
        guard writes, let health else { return }
        let generation = writeGeneration
        let access = await health.sleepWriteAccess()
        guard generation == writeGeneration else { return }
        if access != .allowed { denyWrite() }
        else { schedule() }
    }

    func flush() async {
        schedule()
        await worker?.value
    }

    private func drain(generation: UUID) async {
        guard let health, generation == writeGeneration, writes else { return }
        writeFailed = false
        while let (id, export) = exports.first(where: { $0.value.action != .complete }) {
            guard defaults.object(forKey: SleepSession.pendingKey) == nil else { return }
            let access = await health.sleepWriteAccess()
            guard generation == writeGeneration, !Task.isCancelled else { return }
            guard access == .allowed else { denyWrite(); return }
            guard exports[id] == export else { continue }
            do {
                let success: Bool
                // Recheck after the suspended access check and pass the same immutable
                // snapshot to Health. Restore and cloud sync may reuse the UUID.
                let current = try history.night(id: id)
                if export.action == .delete {
                    guard current == nil else {
                        exports[id] = nil
                        continue
                    }
                    success = try await health.deleteTimeInBed(id: id)
                } else {
                    guard let night = current, export.matches(night) else {
                        exports[id] = nil
                        continue
                    }
                    success = try await health.saveTimeInBed(id: id, start: night.start, end: night.end,
                                                            timeZoneID: night.timeZoneID, version: export.version)
                }
                guard generation == writeGeneration else { return }
                guard success else { denyWrite(); return }
                // A trim, deletion or undo may have replaced this version during the write.
                if exports[id] == export { exports[id]?.action = .complete }
            } catch {
                guard generation == writeGeneration else { return }
                if exports[id] != export { continue }
                let access = await health.sleepWriteAccess()
                guard generation == writeGeneration else { return }
                if access != .allowed { denyWrite(); return }
                if exports[id] != export { continue }
                writeFailed = true
                return
            }
        }
    }
}
