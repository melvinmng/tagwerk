import Foundation
import TagwerkTelemetry

@MainActor
enum AppTelemetry {
    static let launch = makeLaunch()
    static let client = launch?.client ?? makeClient()
    static var origin: String? { pilot?.origin }

    private static let pilot: TelemetryPilot? = {
        #if TAGWERK_TELEMETRY_PILOT && !TAGWERK_TELEMETRY_TEST && !DEBUG && os(iOS) && !targetEnvironment(simulator)
        let bundle = Bundle.main
        guard let url = bundle.url(forResource: "TelemetryPilot", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let configuration = try? PropertyListDecoder().decode([String: String].self, from: data),
              let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String else { return nil }
        return TelemetryPilot(configuration: configuration, bundleID: bundle.bundleIdentifier,
                              version: version, build: build)
        #else
        return nil
        #endif
    }()

    private static func makeLaunch() -> TelemetryLaunchChoice? {
        #if DEBUG && targetEnvironment(simulator)
        if UITestMode.isActive, ProcessInfo.processInfo.arguments.contains("-TagwerkUITestTelemetryLaunch"),
           let defaults = UserDefaults(suiteName: "local.tagwerk.telemetry.uitest"),
           let release = TelemetryRelease(version: "1.0", build: "42") {
            if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestTelemetryReset") {
                defaults.removePersistentDomain(forName: "local.tagwerk.telemetry.uitest")
            }
            return TelemetryLaunchChoice(policy: "synthetic", defaults: defaults, release: release,
                                         transport: SyntheticReceipt(), directory: nil)
        }
        #endif
        guard let pilot, let transport = PrivateTelemetryTransport(pilot: pilot),
              let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        return TelemetryLaunchChoice(policy: pilot.policy, release: pilot.release, transport: transport,
                                     directory: support.appending(path: "TelemetryPilot", directoryHint: .isDirectory))
    }

    static func makeClient() -> TelemetryClient {
        #if DEBUG && targetEnvironment(simulator)
        let bundle = Bundle.main
        let release = TelemetryRelease(version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                                       build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
        if UITestMode.isActive {
            return TelemetryClient(release: release, transport: SyntheticReceipt(), directory: nil)
        }
        #if TAGWERK_TELEMETRY_TEST
        // Only the separate simulator target compiles the admission key lookup and the loopback destination.
        if bundle.bundleIdentifier == "local.tagwerk.telemetry.test",
           let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            // A missing key disables delivery and clears obsolete queues in the test sandbox.
            let transport = ProcessInfo.processInfo.environment["TAGWERK_TEST_ADMISSION"]
                .flatMap { Data(base64Encoded: $0) }
                .flatMap { PrivateTelemetryTransport(origin: "https://localhost:8443", admissionKey: $0) }
            return TelemetryClient(release: release, transport: transport,
                                   directory: support.appending(path: "Telemetry", directoryHint: .isDirectory))
        }
        #endif
        #endif
        // The standard app never opens a consent file or restores pending samples.
        return TelemetryClient(release: nil, transport: nil, directory: nil)
    }

    #if DEBUG && targetEnvironment(simulator)
    private struct SyntheticReceipt: TelemetryTransport {
        func deliver(_ body: Data) async -> DeliveryResult {
            ProcessInfo.processInfo.arguments.contains("-TagwerkUITestTelemetryOffline") ? .retry : .accepted
        }
    }
    #endif
}
