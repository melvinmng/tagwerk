import Foundation

/// A destination alone does not authorize either collection or transport.
public struct TelemetryPilot: Sendable {
    public let origin: String
    public let release: TelemetryRelease
    public let policy: String

    public static func destination(host: String) -> String? {
        guard host.wholeMatch(of: /[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.ts\.net/) != nil
        else { return nil }
        return "https://" + host + ":10000"
    }

    public init?(configuration: [String: String], bundleID: String?, version: String, build: String) {
        guard bundleID == "com.melvinmng.tagwerk",
              let host = configuration["host"], let destination = Self.destination(host: host),
              configuration == ["host": host, "release": version + ":" + build, "approval": "funnel-v1"],
              let release = TelemetryRelease(version: version, build: build) else { return nil }
        origin = destination
        self.release = release
        // Version the decision independently of app updates. A different recipient must never inherit it.
        policy = "funnel-v1." + host
    }
}

/// A remembered refusal only suppresses the question. It can never grant either permission.
@MainActor
public final class TelemetryLaunchChoice {
    private let defaults: UserDefaults
    private let policy: String
    private let key = "telemetry.answeredPolicy"
    public let client: TelemetryClient
    public private(set) var needsDecision: Bool
    private let receipt: URL?

    public init(policy: String, defaults: UserDefaults = .standard, release: TelemetryRelease,
                transport: any TelemetryTransport, directory: URL?) {
        let contract = "background-v4." + policy
        self.policy = contract
        self.defaults = defaults
        // A restored preferences domain cannot stand in for the local decision, even for a refusal.
        receipt = directory?.appending(path: "decision-v4")
        let previous = defaults.string(forKey: key)
        let hasReceipt = receipt.map { (try? Data(contentsOf: $0)) == Data(contract.utf8) } ?? true
        let pending = previous != self.policy || !hasReceipt
        needsDecision = pending
        // Never open a previous contract's queues, even if protected files cannot be removed yet.
        let storage = directory.map {
            $0.appending(path: $0.lastPathComponent + "-background-v4", directoryHint: .isDirectory)
        }
        // Retry removal on later launches if the previous files were protected during migration.
        if let directory {
            let previousStorage = directory.appending(path: directory.lastPathComponent + "-beta-aggregates-v3")
            try? FileManager.default.removeItem(at: previousStorage)
            try? FileManager.default.removeItem(at: directory.appending(path: "decision-v3"))
        }
        if pending {
            defaults.removeObject(forKey: key)
            if let directory {
                Outbox(root: directory, channel: .usage).erase()
                Outbox(root: directory, channel: .diagnostics).erase()
            }
        }
        client = TelemetryClient(release: release, transport: transport, directory: storage,
                                 clock: .live(), automatic: true, pilot: true, restore: !pending)
    }

    public func decide(usage: Bool, diagnostics: Bool) {
        guard needsDecision else { return }
        client.setEnabled(.usage, usage)
        client.setEnabled(.diagnostics, diagnostics)
        if let receipt {
            do {
                var folder = receipt.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try folder.setResourceValues(values)
                #if os(iOS)
                try Data(policy.utf8).write(to: receipt, options: [.atomic, .completeFileProtection])
                #else
                try Data(policy.utf8).write(to: receipt, options: .atomic)
                #endif
            } catch {
                // A failed receipt must lead to a new question, never implicit consent on the next launch.
                defaults.removeObject(forKey: key)
                needsDecision = false
                return
            }
        }
        defaults.set(policy, forKey: key)
        needsDecision = false
    }
}
