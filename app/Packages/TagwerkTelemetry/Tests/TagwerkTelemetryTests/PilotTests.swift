import Foundation
import Testing
@testable import TagwerkTelemetry

private actor Offline: TelemetryTransport {
    var attempts = 0

    func deliver(_ body: Data) async -> DeliveryResult {
        attempts += 1
        return .retry
    }
}

@MainActor
struct PilotTests {
    private let release = TelemetryRelease(version: "1.0", build: "42")!
    private let offline = Offline()

    @Test func onlyReviewedReleaseAndExpectedOriginCanSend() throws {
        func pilot(_ host: String, build: String = "42", id: String = "com.melvinmng.tagwerk") -> TelemetryPilot? {
            TelemetryPilot(configuration: ["approval": "funnel-v1", "release": "1.0:42", "host": host],
                           bundleID: id, version: "1.0", build: build)
        }
        let host = "receiver.example.ts.net"
        #expect(TelemetryPilot.destination(host: host) == "https://receiver.example.ts.net:10000")
        #expect(TelemetryPilot(configuration: ["host": host], bundleID: "com.melvinmng.tagwerk",
                               version: "1.0", build: "42") == nil)
        for invalid in ["", "http://localhost", "a.b.ts.net/", "a.b.ts.net:443", "a.b.ts.net.evil.com",
                        "name@a.b.ts.net", "a.b.ts.net?token", "a.b.ts.net#x", "a.-b.ts.net", "a.b.ts.net\n"] {
            #expect(pilot(invalid) == nil)
        }
        #expect(pilot(host, build: "43") == nil)
        #expect(pilot(host, id: "local.tagwerk.telemetry.test") == nil)
        #expect(TelemetryPilot(configuration: [:], bundleID: nil, version: "", build: "") == nil)
        let configuration = try #require(pilot(host))
        let transport = try #require(PrivateTelemetryTransport(pilot: configuration))
        let request = transport.request(Data(), day: 1)
        #expect(request.url?.absoluteString == "https://receiver.example.ts.net:10000/v1/events")
        #expect(transport.result(for: 409) == .retry)
        #expect(transport.result(for: 204) == .accepted)
        #expect(transport.result(for: 200) == .rejected)
        let challenge = transport.ticketRequest()
        #expect(challenge.url == request.url && challenge.httpBody == Data("{}".utf8))
        #expect(challenge.value(forHTTPHeaderField: "X-Tagwerk-Ticket") == "request")
        let ticket = String(repeating: "a", count: 48)
        let url = try #require(request.url)
        for (status, value) in [(200, ticket), (200, "bad"), (200, ticket + "0"), (503, ticket)] {
            let response = try #require(HTTPURLResponse(url: url, statusCode: status,
                                                     httpVersion: nil, headerFields: ["X-Tagwerk-Ticket": value]))
            #expect(PrivateTelemetryTransport.ticket(from: response) == (status == 200 && value == ticket ? ticket : nil))
        }
        #expect(request.httpMethod == "POST")
        #expect(request.httpShouldHandleCookies == false)
        #expect(request.allHTTPHeaderFields?.keys.sorted() == ["Accept-Language", "Content-Type", "User-Agent"])
    }

    @Test func firstLaunchUpgradeRefusalAndWithdrawal() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        func launch(_ policy: String = "v1", build: String = "42") -> TelemetryLaunchChoice {
            TelemetryLaunchChoice(policy: policy, defaults: defaults,
                                  release: TelemetryRelease(version: "1.0", build: build)!,
                                  transport: offline, directory: root)
        }
        let first = launch()
        #expect(first.needsDecision)
        first.client.setActive(true)
        first.client.record(.taskFailed)
        first.client.setActive(false)
        #expect(first.client.usage.pendingCount == 0 && first.client.diagnostics.pendingCount == 0)
        #expect(await offline.attempts == 0)
        // Launch interrupted without any choice. Existing onboarding state is irrelevant.
        let interrupted = launch()
        #expect(interrupted.needsDecision)
        interrupted.decide(usage: false, diagnostics: false)
        interrupted.decide(usage: true, diagnostics: true)
        #expect(!interrupted.client.usage.isEnabled && !interrupted.client.diagnostics.isEnabled)
        let upgrade = launch(build: "43")
        #expect(!upgrade.needsDecision)
        upgrade.client.setEnabled(.usage, true)
        upgrade.client.setActive(true)
        upgrade.client.record(.taskFailed)
        #expect(upgrade.client.diagnostics.pendingCount == 0)
        await upgrade.client.usage.sendOne()
        #expect(await offline.attempts == 1)
        upgrade.client.setActive(false)
        upgrade.client.usage.flushStorage()
        let resumed = launch(build: "43")
        #expect(resumed.client.usage.pendingCount == 1 && !resumed.needsDecision)
        resumed.client.setEnabled(.usage, false)
        let withdrawn = launch()
        #expect(!withdrawn.needsDecision && !withdrawn.client.usage.isEnabled)
        #expect(withdrawn.client.usage.pendingCount == 0)
        withdrawn.client.setActive(true)
        withdrawn.client.record(.taskFailed)
        await withdrawn.client.usage.sendOne()
        withdrawn.client.setActive(false)
        withdrawn.client.usage.flushStorage()
        #expect(withdrawn.client.usage.pendingCount == 0)
        #expect(await offline.attempts == 1)
        #expect(launch().client.usage.pendingCount == 0)
        withdrawn.client.setEnabled(.diagnostics, true)
        let changed = launch("new-recipient")
        #expect(changed.needsDecision && !changed.client.diagnostics.isEnabled)
        changed.decide(usage: false, diagnostics: true)
        #expect(changed.client.diagnostics.isEnabled && !changed.client.usage.isEnabled)
        changed.client.setEnabled(.diagnostics, false)
    }

    @Test func expandedUsageAllowsCalendarWithoutExpandingDiagnostics() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let choice = TelemetryLaunchChoice(policy: "v1", defaults: defaults, release: release,
                                           transport: offline, directory: nil)
        choice.decide(usage: true, diagnostics: true)
        let client = choice.client
        client.setActive(true)
        for outcome: TelemetryOutcome in [.calendarSaved, .calendarSystemSaved, .calendarCancelled, .calendarFailed] {
            client.record(outcome)
        }
        #expect(client.usage.pendingCount == 4 && client.diagnostics.pendingCount == 0)
        client.record(.syncOffline)
        #expect(client.usage.pendingCount == 5 && client.diagnostics.pendingCount == 1)
        client.setEnabled(.diagnostics, false)
        #expect(client.usage.pendingCount == 5 && client.diagnostics.pendingCount == 0)
        client.setActive(false)
    }

    @Test func build24DecisionAndBothQueuesAreDiscardedBeforeDelivery() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let previous = root.appending(path: suite + "-beta-aggregates-v3")
        let old = TelemetryClient(release: release, transport: offline, directory: previous)
        old.setEnabled(.usage, true)
        old.setEnabled(.diagnostics, true)
        old.setActive(true)
        old.record(.syncOffline)
        old.setActive(false)
        old.usage.flushStorage()
        old.diagnostics.flushStorage()
        defaults.set("beta-aggregates-v3.synthetic", forKey: "telemetry.answeredPolicy")
        let receipt = root.appending(path: "decision-v3")
        try Data("beta-aggregates-v3.synthetic".utf8).write(to: receipt)
        let choice = TelemetryLaunchChoice(policy: "synthetic", defaults: defaults, release: release,
                                           transport: offline, directory: root)
        #expect(choice.needsDecision)
        #expect(!FileManager.default.fileExists(atPath: previous.path))
        #expect(!FileManager.default.fileExists(atPath: receipt.path))
        choice.client.setActive(true)
        #expect(choice.client.begin() == nil)
        choice.decide(usage: false, diagnostics: true)
        #expect(!choice.client.usage.isEnabled && choice.client.diagnostics.isEnabled)
        #expect(choice.client.diagnostics.pendingCount == 0)
    }

    @Test(arguments: ["", "usage-v2."])
    func upgradeRequiresFreshConsentForBothChannels(prefix: String) throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let policy = "funnel-v1.receiver.example.ts.net"
        defaults.set(prefix + policy, forKey: "telemetry.answeredPolicy")
        let old = TelemetryClient(release: release, transport: offline, directory: root)
        old.setEnabled(.usage, true)
        old.setEnabled(.diagnostics, true)
        old.setActive(true)
        old.record(.syncOffline)
        old.setActive(false)
        old.usage.flushStorage()
        old.diagnostics.flushStorage()
        try Data((prefix + policy).utf8).write(to: root.appending(path: "decision-v2"))
        let legacy = root.appending(path: "usage/consent-v1.json")
        let current = root.appending(path: "usage/consent-v2.json")
        let fixture = try #require(Bundle.module.url(forResource: "usage", withExtension: "json", subdirectory: "Fixtures"))
        let batch = try JSONDecoder().decode(Batch.self, from: Data(contentsOf: fixture))
        try JSONEncoder().encode([Envelope(batch: batch, day: Int(Date.now.timeIntervalSince1970 / 86400))]).write(to: legacy)
        func launch() -> TelemetryLaunchChoice {
            TelemetryLaunchChoice(policy: policy, defaults: defaults, release: release, transport: offline, directory: root)
        }
        let first = launch()
        #expect(first.needsDecision && !first.client.diagnostics.isEnabled && !first.client.usage.isEnabled)
        #expect(!FileManager.default.fileExists(atPath: legacy.path))
        #expect(!FileManager.default.fileExists(atPath: current.path))
        first.client.setActive(true)
        first.client.record(.syncOffline)
        #expect(first.client.diagnostics.pendingCount == 0)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "diagnostics").path))
        first.client.record(.alarmSave)
        #expect(first.client.usage.pendingCount == 0)
        first.client.setActive(false)
        first.client.diagnostics.flushStorage()
        let retry = launch()
        #expect(retry.needsDecision && !retry.client.diagnostics.isEnabled)
        retry.decide(usage: true, diagnostics: false)
        #expect(!retry.client.diagnostics.isEnabled && retry.client.diagnostics.pendingCount == 0)
        #expect(retry.client.usage.isEnabled && retry.client.usage.pendingCount == 0)
        retry.client.diagnostics.flushStorage()
        try FileManager.default.removeItem(at: root.appending(path: "decision-v4"))
        let restored = launch()
        #expect(restored.needsDecision && !restored.client.usage.isEnabled)
        #expect(!restored.client.diagnostics.isEnabled)
    }
}
