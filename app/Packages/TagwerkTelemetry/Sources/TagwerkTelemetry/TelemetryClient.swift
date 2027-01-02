import Foundation
import Observation

struct TelemetryClock: Sendable {
    let now: @Sendable () -> Duration
    let minute: @Sendable () -> Int
    let newSession: @Sendable () -> UUID

    static func live() -> Self {
        let origin = ContinuousClock.now
        return Self(now: { origin.duration(to: .now) }, minute: { Int(Date.now.timeIntervalSince1970 / 60) },
                    newSession: { UUID() })
    }
}

/// Return nil if the system declines, otherwise return the matching end operation.
public typealias TelemetryBackgroundStart = @MainActor (
    _ expire: @escaping @MainActor @Sendable () -> Void
) -> (@MainActor () -> Void)?

/// One consent, queue, session and upload task per purpose. No common session token exists.
@MainActor @Observable
public final class TelemetryLane {
    public private(set) var isEnabled: Bool
    public private(set) var couldNotSave = false
    public private(set) var pendingCount = 0
    public private(set) var lastReceipt: String?
    public let channel: TelemetryChannel
    private let release: TelemetryRelease?
    private let transport: (any TelemetryTransport)?
    private let storage: Outbox?
    private let clock: TelemetryClock
    private let pilot: Bool
    private let automatic: Bool
    private let delay: Duration
    @ObservationIgnored private var queue: [Envelope] = []
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private var delivery: Task<Void, Never>?
    @ObservationIgnored private var receiptExpiry: Task<Void, Never>?
    @ObservationIgnored private var endBackground: (@MainActor () -> Void)?
    @ObservationIgnored private var active = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var deliveryGeneration = 0

    init(_ channel: TelemetryChannel, release: TelemetryRelease?, transport: (any TelemetryTransport)?,
         directory: URL?, clock: TelemetryClock, automatic: Bool, delay: Duration, pilot: Bool, restore: Bool) {
        self.channel = channel
        self.release = release
        self.transport = transport
        self.clock = clock
        self.pilot = pilot
        self.automatic = automatic
        self.delay = delay
        let box = directory.map { Outbox(root: $0, channel: channel) }
        storage = box
        // Invalidate both old receipts before a new policy can acquire an answered marker.
        if !restore { box?.erase() }
        let restored = restore ? box?.load() : nil
        isEnabled = release != nil && transport != nil && restored != nil
        if isEnabled {
            queue = Array((restored ?? []).suffix(120))
            prune()
            persist()
        } else if restored != nil {
            box?.erase()
        }
    }

    var permission: Int? { active && isEnabled ? generation : nil }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        if enabled {
            guard release != nil, transport != nil else { return }
            guard storage?.grant() ?? true else {
                couldNotSave = true
                return
            }
        }
        generation += 1
        isEnabled = enabled
        couldNotSave = false
        session = nil
        if !enabled {
            cancelDelivery()
            queue = []
            pendingCount = 0
            clearReceipt()
            storage?.erase()
        }
    }

    func rotate() { session = nil }

    private func finishBackground() {
        let end = endBackground
        endBackground = nil
        end?()
    }

    private func cancelDelivery() {
        deliveryGeneration += 1
        delivery?.cancel()
        delivery = nil
        sending = nil
        finishBackground()
    }

    func setActive(_ value: Bool, background: TelemetryBackgroundStart?) {
        guard value != active else { return }
        active = value
        prune()
        if value {
            finishBackground()
            schedule()
            return
        }

        session = nil
        generation += 1
        clearReceipt()
        // Stop the foreground timer, but adopt an in-flight request without replaying it.
        if sending == nil { cancelDelivery() }
        guard automatic, isEnabled, let background, sending != nil || hasDueBatch else {
            cancelDelivery()
            return
        }
        let epoch = generation
        endBackground = background { [weak self] in
            guard let self, !self.active, self.generation == epoch, self.endBackground != nil else { return }
            self.cancelDelivery()
        }
        guard endBackground != nil else {
            cancelDelivery()
            return
        }
        schedule()
    }

    private var hasDueBatch: Bool {
        let now = clock.minute()
        return queue.contains { $0.dueMinute <= now }
    }

    func record(_ signal: Signal?, elapsed: Duration, permission ticket: Int?) {
        guard let signal, signal.channel == channel, let release, let ticket, ticket == permission else { return }
        guard !pilot || signal.allowedInPilot else { return }
        let now = clock.now()
        let today = clock.minute() / 1440
        prune()
        if session?.isCurrent(at: now) != true {
            session = Session(id: clock.newSession(), start: now, last: now)
        }
        guard var current = session else { return }
        if signal.oncePerSession && !current.entries.insert(signal).inserted { return }
        let sample = current.record(signal, at: now, elapsed: elapsed)
        session = current
        // Never mutate a batch that might already have been delivered.
        if let last = queue.indices.last, queue[last].batch.session == current.id,
           queue[last].day == today, queue[last].failures == 0, queue[last].batch.events.count < 20,
           last != sendingIndex {
            queue[last].batch.events.append(sample)
        } else {
            let batch = Batch(schema: channel.schema, channel: channel, version: release.version, build: release.build,
                              session: current.id, events: [sample])
            queue.append(Envelope(batch: batch, day: today))
        }
        trim()
        persist()
        schedule()
    }

    private typealias BatchKey = (session: UUID, sequence: Int)
    @ObservationIgnored private var sending: BatchKey?
    private var sendingIndex: Int? {
        guard let sending else { return nil }
        return queue.firstIndex { $0.batch.session == sending.session && $0.batch.events.first?.seq == sending.sequence }
    }

    private func trim() {
        var count = queue.reduce(0) { $0 + $1.batch.events.count }
        while count > 120 { count -= queue.removeFirst().batch.events.count }
        pendingCount = count
    }

    func flushStorage() { storage?.flush() }

    private func persist() {
        pendingCount = queue.reduce(0) { $0 + $1.batch.events.count }
        storage?.persist(queue)
    }

    private func prune() {
        guard !queue.isEmpty else { return }
        let before = queue.count
        let today = clock.minute() / 1440
        queue.removeAll { envelope in
            !envelope.valid(channel: channel, today: today)
                || (pilot && !envelope.batch.events.allSatisfy { $0.kind.allowedInPilot })
        }
        trim()
        if before != queue.count { persist() }
    }

    private func clearReceipt() {
        receiptExpiry?.cancel()
        receiptExpiry = nil
        lastReceipt = nil
    }

    private func showReceipt(_ data: Data, day: Int) {
        clearReceipt()
        let remainingMinutes = (day + 7) * 1440 - clock.minute()
        guard remainingMinutes > 0 else { return }
        lastReceipt = String(decoding: data, as: UTF8.self)
        receiptExpiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(60 * min(remainingMinutes, 15))) } catch { return }
            self?.clearReceipt()
        }
    }

    private func schedule() {
        guard automatic, delivery == nil, isEnabled, !queue.isEmpty, active || endBackground != nil else { return }
        let wait = active
        delivery = Task { [weak self, delay] in
            if wait {
                do { try await Task.sleep(for: delay) } catch { return }
            }
            guard let self, !Task.isCancelled else { return }
            // Never sleep or poll for connectivity under a background assertion.
            while true {
                let progressed = await self.sendOne()
                guard !Task.isCancelled else { return }
                if self.active || !progressed || !self.hasDueBatch { break }
            }
            if self.endBackground != nil {
                await self.storage?.drain()
                guard !Task.isCancelled else { return }
                self.finishBackground()
            }
            self.delivery = nil
            self.schedule()
        }
    }

    /// Only a terminal response permits draining another due batch in the same window.
    @discardableResult
    func sendOne() async -> Bool {
        prune()
        guard isEnabled, active || endBackground != nil, sending == nil, let transport, !Task.isCancelled,
              let envelope = queue.first(where: { $0.dueMinute <= clock.minute() }),
              let first = envelope.batch.events.first, let data = try? envelope.batch.encoded() else { return false }
        sending = (envelope.batch.session, first.seq)
        let attempt = deliveryGeneration
        let result = await transport.deliver(data)
        guard !Task.isCancelled, attempt == deliveryGeneration, isEnabled, active || endBackground != nil else { return false }
        defer { sending = nil }
        prune()
        guard let index = sendingIndex else { return false }
        switch result {
        case .accepted:
            if active { showReceipt(data, day: envelope.day) }
            queue.remove(at: index)
        case .rejected:
            queue.remove(at: index)
        case .retry:
            // Keep the original creation day and payload. The retention window, not the attempt count,
            // bounds the lifetime of an offline batch. Saturating also accepts queues from older builds.
            let minutes = [1, 5, 15, 60, 240]
            let step = min(queue[index].failures, minutes.count - 1)
            queue[index].failures = min(step + 1, minutes.count - 1)
            queue[index].dueMinute = clock.minute() + minutes[step]
        }
        persist()
        return result != .retry
    }
}

@MainActor
public final class TelemetryClient {
    public let usage: TelemetryLane
    public let diagnostics: TelemetryLane
    public let available: Bool
    private let clock: TelemetryClock

    public convenience init(release: TelemetryRelease?, transport: (any TelemetryTransport)?, directory: URL?) {
        self.init(release: release, transport: transport, directory: directory, clock: .live(), automatic: true)
    }

    init(release: TelemetryRelease?, transport: (any TelemetryTransport)?, directory: URL?,
         clock: TelemetryClock, automatic: Bool, delay: Duration = .seconds(30),
         pilot: Bool = false, restore: Bool = true) {
        self.clock = clock
        available = release != nil && transport != nil
        usage = TelemetryLane(.usage, release: release, transport: transport, directory: directory,
                              clock: clock, automatic: automatic, delay: delay, pilot: pilot, restore: restore)
        diagnostics = TelemetryLane(.diagnostics, release: release, transport: transport, directory: directory,
                                    clock: clock, automatic: automatic, delay: delay, pilot: pilot, restore: restore)
    }

    public func setEnabled(_ channel: TelemetryChannel, _ enabled: Bool) {
        let lane = channel == .usage ? usage : diagnostics
        guard lane.isEnabled != enabled else { return }
        lane.setEnabled(enabled)
        usage.rotate()
        diagnostics.rotate()
    }

    public func setActive(_ active: Bool, background: TelemetryBackgroundStart? = nil) {
        usage.setActive(active, background: background)
        diagnostics.setActive(active, background: background)
    }

    /// A flow that began before consent, before withdrawal or in a previous foreground period cannot report later.
    public func begin() -> TelemetryMeasurement? {
        let usageToken = usage.permission
        let diagnosticToken = diagnostics.permission
        guard usageToken != nil || diagnosticToken != nil else { return nil }
        return TelemetryMeasurement(clock: clock) { [weak self] outcome, elapsed in
            self?.usage.record(outcome.usage, elapsed: elapsed, permission: usageToken)
            self?.diagnostics.record(outcome.diagnostic, elapsed: elapsed, permission: diagnosticToken)
        }
    }

    public func record(_ outcome: TelemetryOutcome) {
        begin()?.finish(outcome)
    }
}

/// Closing an editor after a successful save must not also count as a cancellation.
@MainActor
public final class TelemetryMeasurement {
    private let clock: TelemetryClock
    private let start: Duration
    private var submit: ((TelemetryOutcome, Duration) -> Void)?

    init(clock: TelemetryClock, submit: @escaping (TelemetryOutcome, Duration) -> Void) {
        self.clock = clock
        start = clock.now()
        self.submit = submit
    }

    public func finish(_ outcome: TelemetryOutcome) {
        guard let submit else { return }
        self.submit = nil
        submit(outcome, clock.now() - start)
    }
}
