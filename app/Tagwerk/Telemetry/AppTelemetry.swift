import Foundation
import TagwerkTelemetry

@MainActor
enum AppTelemetry {
    static let client = makeClient()

    private static func makeClient() -> TelemetryClient {
        let bundle = Bundle.main
        let release = TelemetryRelease(version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                                       build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
        #if DEBUG && targetEnvironment(simulator)
        if UITestMode.isActive {
            return TelemetryClient(release: release, transport: SyntheticReceipt(), directory: nil)
        }
        #endif
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "Telemetry", directoryHint: .isDirectory)
        #if DEBUG && targetEnvironment(simulator)
        // The separate test project can only use a local TLS listener. The key stays out of project files and app bundles.
        if let directory, bundle.bundleIdentifier == "local.tagwerk.telemetry.test",
           let encoded = ProcessInfo.processInfo.environment["TAGWERK_TEST_ADMISSION"],
           let key = Data(base64Encoded: encoded),
           let transport = PrivateTelemetryTransport(origin: "https://localhost:8443", admissionKey: key) {
            return TelemetryClient(release: release, transport: transport, directory: directory)
        }
        #endif
        // Ordinary builds have no destination, cannot opt in and remove any obsolete test queues.
        return TelemetryClient(release: release, transport: nil, directory: directory)
    }

    #if DEBUG && targetEnvironment(simulator)
    private struct SyntheticReceipt: TelemetryTransport {
        func deliver(_ body: Data) async -> DeliveryResult {
            ProcessInfo.processInfo.arguments.contains("-TagwerkUITestTelemetryOffline") ? .retry : .accepted
        }
    }
    #endif
}
