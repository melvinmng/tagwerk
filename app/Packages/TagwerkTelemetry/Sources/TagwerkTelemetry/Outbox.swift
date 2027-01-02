import Foundation

/// Local scheduling metadata uses coarse UTC units and is never part of a Batch.
struct Envelope: Codable, Sendable {
    var batch: Batch
    let day: Int
    var failures = 0
    var dueMinute = 0

    func valid(channel: TelemetryChannel, today: Int) -> Bool {
        guard day > today - 7, day <= today, (0..<8).contains(failures), batch.schema == channel.schema,
              batch.channel == channel, (1...20).contains(batch.events.count),
              TelemetryRelease(version: batch.version, build: String(batch.build)) != nil,
              batch.session.uuidString.wholeMatch(of: /[0-9A-F]{8}-[0-9A-F]{4}-4[0-9A-F]{3}-[89AB][0-9A-F]{3}-[0-9A-F]{12}/) != nil
        else { return false }
        var previous = 0
        var offset = 0
        for sample in batch.events {
            guard sample.kind.channel == channel, sample.kind.measuresDuration == (sample.duration != nil),
                  (1...120).contains(sample.seq), sample.seq > previous, (offset..<240).contains(sample.offset)
            else { return false }
            previous = sample.seq
            offset = sample.offset
        }
        return true
    }
}

/// A missing or unreadable local consent receipt means no permission. Never use an App Group or an app backup.
final class Outbox: Sendable {
    private let directory: URL
    private let file: URL
    private let deniedKey: String
    private let worker = DispatchQueue(label: "de.tagwerk.telemetry.storage", qos: .utility)

    init(root: URL, channel: TelemetryChannel) {
        directory = root.appending(path: channel.rawValue, directoryHint: .isDirectory)
        file = directory.appending(path: "consent-v\(channel.schema).json")
        // A withdrawal applies only to its own sandbox and purpose. Keep the legacy test key.
        let scope = root.lastPathComponent == "Telemetry" ? "" : root.lastPathComponent + "."
        deniedKey = "telemetry.withdrawn." + scope + channel.rawValue
    }

    func load() -> [Envelope]? {
        if UserDefaults.standard.bool(forKey: deniedKey) {
            // Retry erasure after the first unlock if file protection prevented it during withdrawal.
            if FileManager.default.fileExists(atPath: directory.path) { erase() }
            return nil
        }
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        do {
            let data = try handle.read(upToCount: 131073) ?? Data()
            guard data.count <= 131072, let queue = try? JSONDecoder().decode([Envelope].self, from: data) else {
                erase()
                return nil
            }
            return queue
        } catch {
            // An inaccessible file does not establish permission. A later launch can try again.
            return nil
        }
    }

    func grant() -> Bool {
        worker.sync {
            do {
                var folder = directory
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try folder.setResourceValues(values)
                try save([])
                UserDefaults.standard.removeObject(forKey: deniedKey)
                return true
            } catch {
                return false
            }
        }
    }

    func persist(_ snapshot: [Envelope]) {
        worker.async { [self] in
            // A failed write may lose samples. It must not disturb the action being measured.
            try? save(snapshot)
        }
    }

    private func save(_ snapshot: [Envelope]) throws {
        let data = try JSONEncoder().encode(snapshot)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }

    func drain() async {
        await withCheckedContinuation { continuation in
            worker.async { continuation.resume() }
        }
    }

    func flush() { worker.sync {} }

    func erase() {
        // Deny even if protected storage is temporarily unavailable. The barrier drains earlier writes first.
        UserDefaults.standard.set(true, forKey: deniedKey)
        worker.sync { try? FileManager.default.removeItem(at: directory) }
    }
}
