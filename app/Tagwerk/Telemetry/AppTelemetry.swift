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
        #if TAGWERK_PRIVATE_TELEMETRY
        if let directory, let origin = bundle.object(forInfoDictionaryKey: "TelemetryOrigin") as? String,
           let encoded = bundle.object(forInfoDictionaryKey: "TelemetryAdmissionKey") as? String,
           let key = Data(base64Encoded: encoded),
           let transport = PrivateTelemetryTransport(origin: origin, admissionKey: key) {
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
