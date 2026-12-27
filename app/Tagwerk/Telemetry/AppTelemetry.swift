import Foundation
import TagwerkTelemetry

@MainActor
enum AppTelemetry {
    static let client = makeClient()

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
