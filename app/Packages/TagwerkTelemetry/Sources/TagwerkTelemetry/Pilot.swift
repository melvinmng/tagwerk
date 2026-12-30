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

    public init(policy: String, defaults: UserDefaults = .standard, release: TelemetryRelease,
                transport: any TelemetryTransport, directory: URL?) {
        self.policy = policy
        self.defaults = defaults
        needsDecision = defaults.string(forKey: key) != policy
        if needsDecision { defaults.removeObject(forKey: key) }
        client = TelemetryClient(release: release, transport: transport, directory: directory,
                                 clock: .live(), automatic: true, pilot: true, restore: !needsDecision)
    }

    public func decide(usage: Bool, diagnostics: Bool) {
        guard needsDecision else { return }
        client.setEnabled(.usage, usage)
        client.setEnabled(.diagnostics, diagnostics)
        defaults.set(policy, forKey: key)
        needsDecision = false
    }
}
