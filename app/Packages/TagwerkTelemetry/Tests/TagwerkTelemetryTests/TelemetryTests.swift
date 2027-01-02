import Foundation
import Synchronization
import Testing
@testable import TagwerkTelemetry

private final class TimeSource: Sendable {
    private let elapsed = Mutex<Duration>(.zero)
    func advance(_ amount: Duration) { elapsed.withLock { $0 += amount } }
    func clock(fixedID: UUID? = nil) -> TelemetryClock {
        TelemetryClock(now: { self.elapsed.withLock { $0 } },
                       minute: { self.elapsed.withLock { 28_800_000 + Int($0.components.seconds / 60) } },
                       newSession: { fixedID ?? UUID() })
    }
}

private actor Recorder: TelemetryTransport {
    var received: [Data] = []
    let result: DeliveryResult

    init(_ result: DeliveryResult = .accepted) { self.result = result }

    func deliver(_ body: Data) async -> DeliveryResult {
        received.append(body)
        return result
    }

    func batches() throws -> [Batch] {
        try received.map { try JSONDecoder().decode(Batch.self, from: $0) }
    }
}

private struct PausedTransport: TelemetryTransport {
    let events: AsyncStream<String>.Continuation

    func deliver(_ body: Data) async -> DeliveryResult {
        events.yield("started")
        do { try await Task.sleep(for: .seconds(5)) } catch { events.yield("cancelled") }
        events.finish()
        return .accepted
    }
}

@MainActor
struct TelemetryTests {
    private let release = TelemetryRelease(version: "1.0", build: "42")

    private func make(_ transport: any TelemetryTransport, time: TimeSource = TimeSource(),
                      directory: URL? = nil, fixedID: UUID? = nil) -> TelemetryClient {
        let client = TelemetryClient(release: release, transport: transport, directory: directory,
                                     clock: time.clock(fixedID: fixedID), automatic: false)
        client.setActive(true)
        return client
    }

    @Test(.timeLimit(.minutes(1)))
    func backgroundDrainsOnlyDueBatchesAndNeverCollects() async {
        let recorder = Recorder()
        let client = TelemetryClient(release: release, transport: recorder, directory: nil)
        let ends = AsyncStream<Int>.makeStream()
        var iterator = ends.stream.makeAsyncIterator()
        var starts = 0
        let window: TelemetryBackgroundStart = { _ in
            starts += 1
            return { ends.continuation.yield(1) }
        }
        client.setActive(true)
        client.setActive(false, background: window)
        #expect(starts == 0)
        client.setActive(true)
        client.setEnabled(.usage, true)
        for _ in 0..<21 { client.record(.taskSaved) }
        let stale = client.begin()
        client.setActive(false, background: window)
        client.setActive(false, background: window)
        client.record(.taskSaved)
        #expect(client.begin() == nil)
        _ = await iterator.next()
        #expect(starts == 1)
        #expect(await recorder.received.count == 2)
        #expect(client.usage.pendingCount == 0 && client.usage.lastReceipt == nil)
        client.setActive(true)
        stale?.finish(.taskSaved)
        #expect(client.usage.pendingCount == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func offlineBackgroundRetrySurvivesRestartWithIdenticalBytes() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let time = TimeSource()
        let offline = Recorder(.retry)
        let online = Recorder()
        func launch(_ recorder: Recorder) -> TelemetryClient {
            let client = TelemetryClient(release: release, transport: recorder, directory: root,
                                         clock: time.clock(), automatic: true)
            client.setActive(true)
            return client
        }
        let ends = AsyncStream<Int>.makeStream()
        var iterator = ends.stream.makeAsyncIterator()
        var starts = 0
        let window: TelemetryBackgroundStart = { _ in
            starts += 1
            return { ends.continuation.yield(1) }
        }
        let first = launch(offline)
        first.setEnabled(.usage, true)
        first.record(.taskSaved)
        first.setActive(false, background: window)
        _ = await iterator.next()
        #expect(first.usage.pendingCount == 1 && first.usage.lastReceipt == nil)
        let next = launch(online)
        next.setActive(false, background: window)
        #expect(starts == 1)
        time.advance(.seconds(60))
        next.setActive(true)
        next.setActive(false, background: window)
        _ = await iterator.next()
        let sent = await offline.received
        #expect(sent.count == 1)
        #expect(await online.received == sent)
        #expect(launch(online).usage.pendingCount == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func rapidTransitionsAdoptOneRequestAndIgnoreOldExpiration() async {
        let stream = AsyncStream<String>.makeStream()
        var iterator = stream.stream.makeAsyncIterator()
        let client = TelemetryClient(release: release, transport: PausedTransport(events: stream.continuation),
                                     directory: nil, clock: .live(), automatic: true, delay: .milliseconds(1))
        var expirations: [@MainActor @Sendable () -> Void] = []
        var ends = 0
        let window: TelemetryBackgroundStart = { expire in
            expirations.append(expire)
            return { ends += 1 }
        }
        client.setActive(true)
        client.setEnabled(.usage, true)
        client.record(.calendarSaved)
        let start = await iterator.next()
        #expect(start == "started")
        client.setActive(false, background: window)
        client.setActive(true)
        client.setActive(false, background: window)
        expirations[0]()
        #expect(ends == 1)
        expirations[1]()
        expirations[1]()
        let stop = await iterator.next()
        #expect(stop == "cancelled" && ends == 2)
        #expect(client.usage.pendingCount == 1 && client.usage.lastReceipt == nil)
        client.setActive(true)
        client.setActive(false) { _ in nil }
        #expect(client.usage.pendingCount == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func backgroundWithdrawalCancelsOnlyItsOwnLane() async {
        let stream = AsyncStream<String>.makeStream()
        var iterator = stream.stream.makeAsyncIterator()
        let client = TelemetryClient(release: release, transport: PausedTransport(events: stream.continuation),
                                     directory: nil)
        client.setActive(true)
        client.setEnabled(.usage, true)
        client.setEnabled(.diagnostics, true)
        client.record(.syncOffline)
        var ends = 0
        client.setActive(false) { _ in { ends += 1 } }
        _ = await iterator.next()
        _ = await iterator.next()
        client.setEnabled(.usage, false)
        let stop = await iterator.next()
        #expect(stop == "cancelled" && ends == 1)
        #expect(client.usage.pendingCount == 0 && client.usage.lastReceipt == nil)
        #expect(client.diagnostics.pendingCount == 1 && client.diagnostics.isEnabled)
        client.setEnabled(.diagnostics, false)
        #expect(ends == 2)
    }

    @Test func noImplicitConsentOrCrossPurposeCollection() async throws {
        let recorder = Recorder()
        let client = make(recorder)
        #expect(client.begin() == nil)
        for event in TelemetryOutcome.allCases { client.record(event) }
        await client.usage.sendOne()
        await client.diagnostics.sendOne()
        let noConsentCount = await recorder.received.count
        #expect(noConsentCount == 0)
        client.setEnabled(.diagnostics, true)
        client.record(.taskSaved)
        let before = client.begin()
        client.setEnabled(.usage, true)
        before?.finish(.taskFailed)
        #expect(client.usage.pendingCount == 0)
        #expect(client.diagnostics.pendingCount == 1)
        client.setEnabled(.diagnostics, false)
        client.record(.taskFailed)
        await client.usage.sendOne()
        let batches = try await recorder.batches()
        #expect(batches.count == 1)
        #expect(batches.first?.events.first?.kind == .taskFailed)
        #expect(client.diagnostics.pendingCount == 0)
        #expect(client.usage.lastReceipt != nil)
        client.setEnabled(.usage, false)
        #expect(client.usage.lastReceipt == nil)
    }

    @Test func wireMatchesSharedServerFixtureAndContainsNoLocalMetadata() async throws {
        let recorder = Recorder()
        let time = TimeSource()
        let client = make(recorder, time: time, fixedID: UUID(uuidString: "11111111-2222-4333-8444-555555555555"))
        client.setEnabled(.usage, true)
        let operation = client.begin()
        time.advance(.milliseconds(251))
        operation?.finish(.dayGenerated)
        operation?.finish(.dayCancelled)
        time.advance(.seconds(37))
        client.record(.proposalAccepted)
        await client.usage.sendOne()
        let url = try #require(Bundle.module.url(forResource: "usage-v2", withExtension: "json", subdirectory: "Fixtures"))
        let fixture = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .newlines)
        #expect(client.usage.lastReceipt == fixture)
    }

    @Test func independentSessionsRotateAtIdleHardLimitAndBackground() async throws {
        let recorder = Recorder()
        let time = TimeSource()
        let client = make(recorder, time: time)
        client.setEnabled(.usage, true)
        client.setEnabled(.diagnostics, true)
        client.record(.taskFailed)
        await client.usage.sendOne()
        await client.diagnostics.sendOne()
        time.advance(.seconds(899))
        client.record(.proposalDiscarded)
        await client.usage.sendOne()
        time.advance(.seconds(900))
        client.record(.dayEmpty)
        await client.usage.sendOne()
        for _ in 0..<6 {
            time.advance(.seconds(600))
            client.record(.dayEmpty)
        }
        await client.usage.sendOne()
        await client.usage.sendOne()
        let old = client.begin()
        client.setActive(false)
        #expect(client.begin() == nil)
        client.setActive(true)
        old?.finish(.taskSaved)
        client.record(.dayEmpty)
        await client.usage.sendOne()
        let batches = try await recorder.batches()
        #expect(batches.count == 7)
        let ids = batches.map(\.session)
        #expect(Set(ids).count == 5)
        #expect(batches[0].session != batches[1].session)
        #expect(batches[0].session == batches[2].session)
        #expect(batches[2].events.first?.offset == 59)
        #expect(batches.last?.events.count == 1)
        #expect(batches.last?.events.first?.seq == 1)
    }

    @Test func revocationStopsAnInFlightSendAndItsCompletionCannotRestoreData() async {
        let stream = AsyncStream<String>.makeStream()
        var iterator = stream.stream.makeAsyncIterator()
        let client = TelemetryClient(release: release, transport: PausedTransport(events: stream.continuation),
                                     directory: nil, clock: .live(), automatic: true, delay: .milliseconds(1))
        client.setActive(true)
        client.setEnabled(.usage, true)
        client.record(.calendarSaved)
        let started = await iterator.next()
        #expect(started == "started")
        let old = client.begin()
        client.setEnabled(.usage, false)
        client.setEnabled(.usage, true)
        old?.finish(.proposalAccepted)
        let end = await iterator.next()
        #expect(end == "cancelled")
        #expect(client.usage.pendingCount == 0)
        #expect(client.usage.lastReceipt == nil)
    }

    @Test func queueIsBoundedAndBatchesDoNotMixSessions() async throws {
        let recorder = Recorder()
        let client = make(recorder)
        client.setEnabled(.usage, true)
        for _ in 0..<145 { client.record(.dayEmpty) }
        #expect(client.usage.pendingCount <= 120)
        for _ in 0..<8 { await client.usage.sendOne() }
        let batches = try await recorder.batches()
        #expect(Set(batches.map(\.session)).count == 2)
        #expect(batches.allSatisfy { $0.events.count <= 20 })
        #expect(client.usage.pendingCount == 0)
    }

    @Test func retryUsesTheSameBytesUntilExpiration() async {
        let recorder = Recorder(.retry)
        let time = TimeSource()
        let client = make(recorder, time: time)
        client.setEnabled(.usage, true)
        client.record(.taskSaved)
        for delay in [1, 5, 15, 60, 240, 240, 240, 240, 240] {
            await client.usage.sendOne()
            await client.usage.sendOne()
            time.advance(.seconds(delay * 60))
        }
        let bodies = await recorder.received
        #expect(bodies.count == 9)
        #expect(Set(bodies).count == 1)
        #expect(client.usage.pendingCount == 1)
        time.advance(.seconds(7 * 86400))
        await client.usage.sendOne()
        #expect(await recorder.received.count == 9)
        #expect(client.usage.pendingCount == 0)
        #expect(client.usage.lastReceipt == nil)
    }

    @Test func multiDayOutageSurvivesRestartAndReplaysOnlyUnrevokedBatches() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let time = TimeSource()
        let outage = Recorder(.retry)
        let first = make(outage, time: time, directory: directory)
        first.setEnabled(.usage, true)
        first.setEnabled(.diagnostics, true)
        first.record(.syncOffline)
        for _ in 0..<24 {
            await first.usage.sendOne()
            await first.diagnostics.sendOne()
            time.advance(.seconds(4 * 3600))
        }
        let expected = try #require(await outage.received.first)
        first.setActive(false)
        first.usage.flushStorage()
        first.diagnostics.flushStorage()
        let restored = Recorder()
        let next = make(restored, time: time, directory: directory)
        next.setEnabled(.diagnostics, false)
        await next.diagnostics.sendOne()
        await next.usage.sendOne()
        next.usage.flushStorage()
        #expect(next.usage.pendingCount == 0 && next.diagnostics.pendingCount == 0)
        let relaunched = make(restored, time: time, directory: directory)
        await relaunched.usage.sendOne()
        #expect(await restored.received == [expected])
        relaunched.setEnabled(.usage, false)
    }

    @Test func persistentOfflineQueueExpiresAndRevocationErasesOnlyOnePurpose() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let time = TimeSource()
        let recorder = Recorder()
        let initial = make(recorder, time: time, directory: directory)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        initial.setEnabled(.usage, true)
        initial.setEnabled(.diagnostics, true)
        initial.record(.calendarFailed)
        initial.usage.flushStorage()
        initial.diagnostics.flushStorage()
        let relaunched = make(recorder, time: time, directory: directory)
        relaunched.record(.taskSaved)
        await relaunched.usage.sendOne()
        await relaunched.usage.sendOne()
        let batches = try await recorder.batches()
        #expect(Set(batches.map(\.session)).count == 2)
        relaunched.setEnabled(.usage, false)
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "usage").path))
        #expect(relaunched.diagnostics.pendingCount == 1)
        relaunched.diagnostics.flushStorage()
        time.advance(.seconds(7 * 86400))
        let expired = make(recorder, time: time, directory: directory)
        #expect(!expired.usage.isEnabled)
        #expect(expired.diagnostics.isEnabled)
        await expired.diagnostics.sendOne()
        #expect(expired.diagnostics.pendingCount == 0)
        let deliveredCount = await recorder.received.count
        #expect(deliveredCount == 2)
        expired.setEnabled(.diagnostics, false)

        // A malformed queue must never enable collection or be replayed as raw bytes.
        expired.setEnabled(.usage, true)
        let local = directory.appending(path: "usage/consent-v2.json")
        try Data("{\"note\":\"private\"}".utf8).write(to: local)
        let malformed = make(recorder, time: time, directory: directory)
        #expect(!malformed.usage.isEnabled)
        #expect(!FileManager.default.fileExists(atPath: local.path))
        malformed.setEnabled(.usage, true)
        malformed.record(.taskSaved)
        malformed.usage.flushStorage()
        let disabled = TelemetryClient(release: release, transport: nil, directory: directory)
        #expect(!disabled.usage.isEnabled)
        #expect(!FileManager.default.fileExists(atPath: local.path))
    }

    @Test func changingOnePermissionRotatesSessionsWithoutDeletingTheOtherQueue() async throws {
        let recorder = Recorder()
        let client = make(recorder)
        client.setEnabled(.usage, true)
        client.setEnabled(.diagnostics, true)
        client.record(.taskFailed)
        client.setEnabled(.diagnostics, false)
        #expect(client.diagnostics.pendingCount == 0)
        client.record(.dayEmpty)
        #expect(client.usage.pendingCount == 2)
        await client.usage.sendOne()
        await client.usage.sendOne()
        let batches = try await recorder.batches()
        #expect(Set(batches.map(\.session)).count == 2)
        #expect(batches.allSatisfy { $0.channel == .usage && $0.events.first?.seq == 1 })
        #expect(client.usage.lastReceipt != nil)
        client.setActive(false)
        #expect(client.usage.lastReceipt == nil)
    }

    @Test func permanentFailureIsDroppedAndDisabledBuildCannotRecord() async {
        let client = make(Recorder(.rejected))
        client.setEnabled(.usage, true)
        client.record(.taskSaved)
        await client.usage.sendOne()
        #expect(client.usage.pendingCount == 0)
        #expect(client.usage.lastReceipt == nil)
        let disabled = TelemetryClient(release: release, transport: nil, directory: nil)
        disabled.setActive(true)
        disabled.setEnabled(.usage, true)
        #expect(!disabled.usage.isEnabled)
        #expect(disabled.begin() == nil)
    }

    @Test func partialApplicationsAreOneDecisionAndAnIndependentWriteFailure() async throws {
        let recorder = Recorder()
        let client = make(recorder)
        client.setEnabled(.usage, true)
        client.setEnabled(.diagnostics, true)
        client.record(.proposalPartiallyApplied)
        await client.usage.sendOne()
        await client.diagnostics.sendOne()
        let batches = try await recorder.batches()
        #expect(batches.count == 2)
        #expect(batches.first?.events.map(\.kind) == [.proposalAccepted])
        #expect(batches.last?.events.map(\.kind) == [.proposalWrite])
        #expect(batches.first?.session != batches.last?.session)
    }

    @Test func strictReleaseTimingAndDeliveryContract() throws {
        #expect(TelemetryRelease(version: "a@example.org", build: "23") == nil)
        #expect(TelemetryRelease(version: "1.0", build: "202612271201") == nil)
        #expect(TelemetryRelease(version: "1.0", build: "1\n") == nil)
        let buckets = [0, 250, 1000, 3000, 10000].map { Latency(.milliseconds($0)) }
        #expect(buckets == Latency.allCases)
        let key = Data(repeating: 65, count: 32)
        for origin in ["http://localhost", "https://a@b", "https://example.org/x", "https://example.org?x=3"] {
            #expect(PrivateTelemetryTransport(origin: origin, admissionKey: key) == nil)
        }
        let transport = try #require(PrivateTelemetryTransport(origin: "https://example.invalid", admissionKey: key))
        let request = transport.request(Data("{}".utf8), day: 20000)
        #expect(request.url?.absoluteString == "https://example.invalid/v1/events")
        #expect(request.httpShouldHandleCookies == false)
        #expect(request.value(forHTTPHeaderField: "X-Tagwerk-Signature") == "rEoE7yPVlZSwm2m6SRiPdYRtCkFRitTGlL8Odg2fSdg=")
        #expect(Set(TelemetryOutcome.allCases.compactMap(\.usage)) == Set(Signal.allCases.filter { $0.channel == .usage }))
        #expect(Set(TelemetryOutcome.allCases.compactMap(\.diagnostic)) == Set(Signal.allCases.filter { $0.channel == .diagnostics }))
    }

    @Test func repeatedEntriesAreBoundedAndCommandsRemainIndependent() async throws {
        let recorder = Recorder()
        let client = make(recorder)
        client.setEnabled(.diagnostics, true)
        client.record(.inboxJira)
        client.setEnabled(.usage, true)
        for _ in 0..<2 {
            client.record(.inboxJira)
            client.record(.sourcesGithub)
            client.record(.focusStart)
        }
        #expect(client.usage.pendingCount == 4)
        #expect(client.diagnostics.pendingCount == 0)
        await client.usage.sendOne()
        client.setActive(false)
        client.setActive(true)
        client.record(.inboxJira)
        await client.usage.sendOne()
        let batches = try await recorder.batches()
        #expect(batches.map(\.schema) == [2, 2])
        #expect(batches.first?.events.map(\.kind) == [.inboxJira, .sourcesGithub, .focusStart, .focusStart])
        #expect(batches.allSatisfy { $0.events.allSatisfy { $0.duration == nil } })
        #expect(batches.first?.session != batches.last?.session)
    }

    @Test func filterTimerAndLabelEventsAreBoundedAndCarryNoAttributes() async throws {
        let recorder = Recorder()
        let client = make(recorder)
        client.setEnabled(.usage, true)
        client.setEnabled(.diagnostics, true)
        for _ in 0..<2 {
            for event: TelemetryOutcome in [.tasksFilter, .focusSettings, .labelsOpen, .labelsAssign, .labelsRemove,
                                             .labelsCreate, .labelsEdit, .labelsDelete] {
                client.record(event)
            }
        }
        #expect(client.diagnostics.pendingCount == 0)
        await client.usage.sendOne()
        let batches = try await recorder.batches()
        let batch = try #require(batches.first)
        #expect(batch.events.map(\.kind) == [.tasksFilter, .focusSettings, .labelsOpen, .labelsAssign, .labelsRemove,
                                             .labelsCreate, .labelsEdit, .labelsDelete, .labelsCreate, .labelsEdit, .labelsDelete])
        let data = try JSONEncoder().encode(batch.events)
        let decoded = try JSONSerialization.jsonObject(with: data)
        let rows = try #require(decoded as? [[String: Any]])
        #expect(rows.allSatisfy { Set($0.keys) == ["seq", "offset", "kind"] })
    }
}
