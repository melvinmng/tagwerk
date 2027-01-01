import Foundation
import Observation
import TagwerkCore

/// The focus timer: one session at a time, started from a time block, a task or freely.
///
/// The state of a session is only its timestamps (`FocusTimerState`); phase and remaining time are computed from them
/// at the moment they are shown, so closing or losing the app never loses time. The Live Activity and the single
/// notification are brought in line after every change and after every restart.
@MainActor
@Observable
final class FocusTimerModel {
    /// The running session as the views see it.
    struct Session: Equatable {
        let id: UUID
        let taskKey: String?
        let blockEventID: String?
        /// Title of the task or block; empty for a free session. Stays on the device.
        let title: String
        var state: FocusTimerState
        var profile: FocusProfileRun?
        let readingID: UUID?
        let study: StudyReviewTarget?
    }

    /// A request to start a session; the start sheet is shown for it (FO7b).
    struct StartRequest: Identifiable, Equatable {
        let id = UUID()
        var study: StudyReviewTarget?
        let task: TaskItem?
        let block: CalendarEvent?
        var initialProfile: FocusProfile?
    }

    /// A session older than this is treated as lost when the app starts again.
    static let staleAge: TimeInterval = 12 * 3600

    let shield: FocusShieldController
    let profiles: FocusProfileStore
    @ObservationIgnored private let taskLoad: (TaskItem) -> CognitiveLoad?
    @ObservationIgnored private var submitted: (request: StartRequest, choice: FocusStartChoice, profile: FocusProfile?)?
    @ObservationIgnored private var latestSessionID: UUID?
    @ObservationIgnored var canContinueReading: (UUID) -> Bool = { _ in false }
    private(set) var session: Session?
    /// The focus sheet is shown.
    var isPresented = false {
        didSet { if !isPresented { studyReview = nil } }
    }
    private(set) var studyReview: StudyReviewTarget?
    var studyStartFailed = false
    @ObservationIgnored var validateStudy: (StudyReviewTarget) throws -> Void = { _ in
        throw StudyGoalStore.Failure.disabled
    }
    /// The start sheet is shown for this request.
    var pendingStart: StartRequest?
    /// The piece the last ended session left; `nil` when none.
    private(set) var lastPiece: FocusRewardPiece?
    /// Completes a task of the list (`TaskID.key`); set by the app environment.
    @ObservationIgnored var completeTask: ((String) async -> Void)?
    /// Moves a task to tomorrow (`TaskID.key`); set by the app environment.
    @ObservationIgnored var postponeTask: ((String) async -> Void)?

    @ObservationIgnored private let store: FocusStore
    @ObservationIgnored private let settings: () -> FocusTimerSettings
    /// Whether "Dauer beim Start fragen" is on.
    @ObservationIgnored private let asksDurationAtStart: () -> Bool
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored private let activity: FocusActivityControlling
    @ObservationIgnored private let notifications: FocusNotificationScheduling
    @ObservationIgnored private let wakesAtPhaseEnd: Bool
    /// Where the focus control reads its state (App Group); `nil` in tests and without the group.
    @ObservationIgnored private let controlState: ControlState?
    @ObservationIgnored private let controlReloader: ControlReloading?
    @ObservationIgnored private var record: FocusSessionRecord?
    /// A link of the Live Activity arrived before the session was restored; the sheet opens once it is.
    @ObservationIgnored var showsWhenRestored = false
    @ObservationIgnored private var wake: Task<Void, Never>?
    @ObservationIgnored private var outputGeneration = 0
    @ObservationIgnored private var desiredNotice: FocusPhaseNotice?

    init(store: FocusStore, settings: @escaping () -> FocusTimerSettings, activity: FocusActivityControlling,
         notifications: FocusNotificationScheduling, now: @escaping () -> Date = Date.init, wakesAtPhaseEnd: Bool = true,
         controlState: ControlState? = nil, controlReloader: ControlReloading? = nil,
         profiles: FocusProfileStore = FocusProfileStore(), taskLoad: @escaping (TaskItem) -> CognitiveLoad? = { _ in nil },
         shield: FocusShieldController = FocusShieldController(), asksDurationAtStart: @escaping () -> Bool = { true }) {
        self.store = store
        self.shield = shield
        self.profiles = profiles
        self.taskLoad = taskLoad
        self.settings = settings
        self.asksDurationAtStart = asksDurationAtStart
        self.activity = activity
        self.notifications = notifications
        self.now = now
        self.wakesAtPhaseEnd = wakesAtPhaseEnd
        self.controlState = controlState
        self.controlReloader = controlReloader
        profiles.connectControls(state: controlState, reloader: controlReloader)
    }

    var isRunning: Bool { session != nil }

    /// An open record can still be waiting for foreground restoration.
    var canStartReading: Bool { canStartLinkedSession }
    var canStartStudy: Bool { canStartLinkedSession }

    private var hasSessionOrRequest: Bool {
        isRunning || isPresented || pendingStart != nil || submitted != nil
    }

    private var canStartLinkedSession: Bool {
        guard !hasSessionOrRequest else { return false }
        do { return try store.fetchRunningSession() == nil }
        catch { return false }
    }

    func stopReading(_ id: UUID) async {
        if !isRunning, store.runningSession()?.readingID == id { await restore() }
        if session?.readingID == id { await stop() }
    }

    func readingSeconds(for id: UUID) throws -> Int {
        try store.readingSeconds(for: id)
    }

    /// The state of the running session at `date`.
    func snapshot(at date: Date) -> FocusTimerSnapshot? {
        session.map { FocusTimerRules.snapshot(of: $0.state, at: date) }
    }

    /// Whether the running session belongs to this time block (the event ID).
    func isRunning(forBlockID id: String) -> Bool { session?.blockEventID == id }

    /// Whether the running session belongs to this task (`TaskID.key`).
    func isRunning(forTaskKey key: String) -> Bool { session?.taskKey == key }

    // MARK: Start and control

    /// Reserve the same start sheet as a normal session. Never assign a unit to a timer already in flight.
    func requestStudyFocus(goalID: UUID, unitID: UUID, original: StudyGoalArchive, booking: StudyBlockFocus? = nil) async {
        guard let target = StudyReviewTarget(goalID: goalID, unitID: unitID, original: original, booking: booking) else {
            studyStartFailed = true
            return
        }
        await requestStart(task: nil, block: nil, study: target)
    }

    /// Shows the start sheet, or starts at once with the settings when "Dauer beim Start fragen" is off. While a session
    /// runs, that session is opened instead. Siri, the control and shortcuts call `start` and never show the sheet.
    func requestStart(task: TaskItem?, block: CalendarEvent?, quickChoice: FocusStartChoice? = nil,
                      study: StudyReviewTarget? = nil) async {
        if let study {
            // A second tap must not replace the first request or present an alert over its sheet.
            guard !hasSessionOrRequest else { return }
            guard task == nil, block == nil, canStartLinkedSession, (try? validateStudy(study)) != nil else {
                studyStartFailed = true
                return
            }
            studyStartFailed = false
        }
        submitted = nil
        guard session == nil else {
            isPresented = true
            return
        }
        let profile = profiles.preferred
        // A quick start must never silently discard the task or bypass the profile filter.
        let excluded = task.map { profile?.matches($0) == false } ?? false
        if excluded || (quickChoice == nil && asksDurationAtStart()) {
            pendingStart = StartRequest(study: study, task: task, block: block, initialProfile: profile)
        } else {
            await start(task: task, block: block, choice: profile?.choice ?? quickChoice, profile: profile, study: study)
        }
    }

    /// Hand off one complete selection to the sheet dismissal. A newer request or direct start invalidates it.
    func submit(_ request: StartRequest, task: TaskItem?, choice: FocusStartChoice, profile: FocusProfile?) {
        guard let pendingStart, pendingStart.id == request.id, session == nil,
              pendingStart.study == nil || task == nil else { return }
        let block = task?.id == pendingStart.task?.id ? pendingStart.block : nil
        submitted = (StartRequest(study: pendingStart.study, task: task, block: block), choice, profile)
        self.pendingStart = nil
    }

    func startSubmitted() async {
        guard let submitted, pendingStart == nil, session == nil else { return }
        self.submitted = nil
        if let study = submitted.request.study {
            let profileAvailable = submitted.profile.map { profiles.catalog.profiles.contains($0) } ?? true
            guard profileAvailable, canStartLinkedSession, (try? validateStudy(study)) != nil else {
                studyStartFailed = true
                return
            }
        }
        await start(task: submitted.request.task, block: submitted.request.block, choice: submitted.choice,
                    profile: submitted.profile, study: submitted.request.study)
    }

    func load(for task: TaskItem?, profile: FocusProfile) -> CognitiveLoad? {
        task.flatMap(taskLoad) ?? profile.defaultLoad
    }

    /// Starts a session. While one runs, it is shown instead. Without a `choice` the settings apply, and a block without
    /// Pomodoro sets the work time to what is left of the block (at least 5 minutes).
    func start(task: TaskItem?, block: CalendarEvent?, choice: FocusStartChoice? = nil, profile: FocusProfile? = nil,
               readingID: UUID? = nil, present: Bool = true) async {
        await start(task: task, block: block, choice: choice, profile: profile, readingID: readingID, present: present, study: nil)
    }

    private func start(task: TaskItem?, block: CalendarEvent?, choice: FocusStartChoice? = nil, profile: FocusProfile? = nil,
                       readingID: UUID? = nil, present: Bool = true, study: StudyReviewTarget?) async {
        submitted = nil
        guard session == nil else {
            isPresented = true
            return
        }
        if let profile, let task, !profile.matches(task) { return }
        pendingStart = nil
        let run = profile.map {
            FocusProfileRun(name: $0.name, load: load(for: task, profile: $0), selectionID: profiles.selectionID(for: $0),
                            taskFilter: $0.taskFilter)
        }
        let moment = now()
        let remaining = block.map { FocusStart.remainingMinutes(blockStart: $0.start, blockEnd: $0.end, now: moment) }
        let timerSettings = FocusStart.settings(base: profile?.timer ?? settings(), choice: choice ?? profile?.choice,
                                                blockRemainingMinutes: remaining)
        let state = FocusTimerState(start: moment, settings: timerSettings)
        // The title also goes to history, the Live Activity and phase notifications.
        let title: String
        if study != nil { title = String(localized: "Lernfokus") }
        else if readingID != nil { title = String(localized: "Lesefokus") }
        else { title = task?.title ?? block?.title ?? "" }
        let new = FocusSessionRecord(taskKey: task?.id.key, blockEventID: block?.id, title: title,
                                     state: state, profile: run)
        new.readingID = readingID
        store.insert(new)
        activate(new, study: study)
        lastPiece = nil
        // Keep the PDF and the evening sheet reachable while the timer runs inline.
        isPresented = present && readingID == nil
        _ = bumpOutputGeneration()
        shield.sync(session?.state, profile: session?.profile)
        if let content = currentContent() {
            await activity.start(content)
            guard session?.id == new.id else {
                if session == nil { await activity.end() }
                return
            }
        }
        await syncOutputs(shieldPrepared: true)
    }

    func pause() async {
        guard var current = session, current.state.pausedSince == nil, snapshot(at: now())?.phase != .finished else { return }
        _ = bumpOutputGeneration()
        current.state.pausedSince = now()
        update(current)
        await syncOutputs()
    }

    func resume() async {
        guard var current = session, current.state.pausedSince != nil else { return }
        _ = bumpOutputGeneration()
        closePause(in: &current.state, at: now())
        update(current)
        await syncOutputs()
    }

    /// Ends a running break at once; the next work phase starts now.
    func skipBreak() async {
        let moment = now()
        guard var current = session, snapshot(at: moment)?.phase.isBreak == true else { return }
        _ = bumpOutputGeneration()
        // Persist both changes before the first suspension so they always belong to the same session.
        closePause(in: &current.state, at: moment)
        current.state.skips.append(moment)
        update(current)
        await syncOutputs()
    }

    /// The user ends the session before its phase is over. Within the first minute nothing is left of it; later it
    /// stays as an early-ended piece (`aborted`) in the stage reached (FO9b).
    func stop() async {
        guard let snap = snapshot(at: now()) else { return }
        await end(snap.phase == .finished ? .completed : FocusReward.outcomeOfStop(focusedSeconds: snap.focusedSeconds))
    }

    /// Only this explicit action offers a rating. A stop, timeout or background control never records one.
    func finishStudy(sessionID: UUID) async {
        guard isPresented, let current = session, current.id == sessionID, let study = current.study else { return }
        studyReview = study.forSession(sessionID)
        await end(.completed, dismissSheet: false)
    }

    func recordStudyReview(_ target: StudyReviewTarget, rating: RecallRating, in store: StudyGoalStore) throws -> PlanDay {
        guard studyReview == target, session == nil, isPresented else { throw StudyGoalStore.Failure.changed }
        try validateStudy(target)
        let answer = target.answer(rating, on: PlanDay(date: now(), calendar: .tagwerk))
        return try store.record(answer, in: target.original)
    }

    /// The choices during a phase and at its end. "Erledigt" (`.complete`) ends the session as completed in every
    /// phase, with the stage reached so far (FO1b, FO9b). The session is ended and saved before the task is changed,
    /// so the effort of the completion sees this session's focus time.
    func finish(_ action: FocusEndAction) async {
        guard let current = session, let snap = snapshot(at: now()) else { return }
        switch action {
        case .complete:
            await end(.completed)
            if let key = current.taskKey { await completeTask?(key) }
        case .postpone:
            await end(snap.phase.isWork ? FocusReward.outcomeOfStop(focusedSeconds: snap.focusedSeconds) : .completed)
            if let key = current.taskKey { await postponeTask?(key) }
        case .keepGoing:
            if snap.phase.isBreak {
                await skipBreak()
            } else if snap.phase == .finished {
                // A finished session is closed with its piece, the next one starts for the same task. The sheet stays open
                // meanwhile: closing it and presenting it again right away would drop the second presentation.
                guard await end(.completed, dismissSheet: false) else { return }
                await startFollowUp(of: current)
            }
        }
    }

    /// The task was completed somewhere else (list, assistant). Its running session ends as completed.
    func didComplete(taskKey: String) async {
        guard session?.taskKey == taskKey else { return }
        await end(.completed)
    }

    // MARK: Restart

    /// Takes over a session from the store after the app started again, or brings the outputs back in line after it came
    /// to the foreground. A session older than 12 hours is ended; the Live Activity is taken over, never doubled.
    func restore() async {
        // A link that came in before the restore opens the sheet, but only for a session that is really there.
        defer {
            if showsWhenRestored && session != nil { isPresented = true }
            showsWhenRestored = false
        }
        if let session {
            shield.sync(session.state, verifySchedules: true)
            await syncOutputs(shieldPrepared: true)
            return
        }
        let open = store.openSessions().sorted { $0.start > $1.start }
        guard let newest = open.first else {
            shield.sync(nil)
            if activity.adopt(for: nil) { await activity.end() }
            publishControlState()
            await shield.settle()
            return
        }
        for leftover in open.dropFirst() { close(leftover, at: now(), as: nil) }
        let moment = now()
        if moment.timeIntervalSince(newest.start) > Self.staleAge {
            shield.sync(nil)
            let generation = bumpOutputGeneration()
            close(newest, at: moment, as: nil)
            if activity.adopt(for: nil) { await activity.end() }
            if outputGeneration == generation { await setNotice(nil) }
            publishControlState()
            await shield.settle()
            return
        }
        activate(newest)
        shield.sync(session?.state, profile: session?.profile)
        if !activity.adopt(for: newest.id), let content = currentContent() { await activity.start(content) }
        await syncOutputs(shieldPrepared: true)
    }

    /// Brings the Live Activity and the notification in line with the current phase.
    func refresh() async {
        await syncOutputs()
    }

    // MARK: Private

    private func activate(_ record: FocusSessionRecord, study: StudyReviewTarget? = nil) {
        submitted = nil
        studyReview = nil
        latestSessionID = record.id
        self.record = record
        session = Session(id: record.id, taskKey: record.taskKey, blockEventID: record.blockEventID, title: record.title,
                          state: record.state, profile: record.profile, readingID: record.readingID, study: study)
    }

    private func startFollowUp(of previous: Session) async {
        guard session == nil, latestSessionID == previous.id else { return }
        // The plan can change while the previous activity and notification are being torn down.
        if let id = previous.readingID, !canContinueReading(id) {
            isPresented = false
            return
        }
        let moment = now()
        let state = FocusTimerState(start: moment, settings: previous.state.settings)
        let new = FocusSessionRecord(taskKey: previous.taskKey, blockEventID: previous.blockEventID, title: previous.title,
                                     state: state, profile: previous.profile)
        new.readingID = previous.readingID
        store.insert(new)
        activate(new, study: previous.study)
        isPresented = true
        _ = bumpOutputGeneration()
        shield.sync(session?.state, profile: session?.profile)
        if let content = currentContent() {
            await activity.start(content)
            guard session?.id == new.id else {
                if session == nil { await activity.end() }
                return
            }
        }
        await syncOutputs(shieldPrepared: true)
    }

    private func bumpOutputGeneration() -> Int {
        outputGeneration += 1
        return outputGeneration
    }

    private func update(_ changed: Session) {
        session = changed
        record?.apply(changed.state)
        store.save()
    }

    private func currentContent() -> FocusActivityContent? {
        guard let session, let snap = snapshot(at: now()) else { return nil }
        return FocusActivityContent(title: session.title, state: session.state, snapshot: snap,
                                    hasTask: session.taskKey != nil, sessionID: session.id)
    }

    /// Tells the focus control whether a session runs and when it ends, and reloads the control when that changed. A
    /// finished session that waits for a choice counts as not running.
    private func publishControlState() {
        guard let controlState else { return }
        var isRunning = false
        var endsAt: Date?
        if let session, let snap = snapshot(at: now()), snap.phase != .finished {
            isRunning = true
            endsAt = snap.isPaused ? nil : FocusTimerRules.sessionEnd(of: session.state)
        }
        if controlState.writeFocus(isRunning: isRunning, endsAt: endsAt) {
            controlReloader?.reloadControls(ofKind: ControlKind.focus)
        }
    }

    private func syncOutputs(shieldPrepared: Bool = false) async {
        if !shieldPrepared { shield.sync(session?.state) }
        defer { publishControlState() }
        guard let session, let snap = snapshot(at: now()), let content = currentContent() else { return }
        let generation = bumpOutputGeneration()
        let sessionID = session.id
        await activity.update(content)
        guard outputGeneration == generation, self.session?.id == sessionID else { return }
        if let phaseEnd = snap.phaseEnd {
            let kind = FocusActivityContent(title: "", state: session.state, snapshot: snap).kind
            await setNotice(FocusPhaseNotice(endingKind: kind, fireDate: phaseEnd,
                                             taskTitle: session.title.isEmpty ? nil : session.title, taskKey: session.taskKey))
        } else {
            await setNotice(nil)
        }
        guard outputGeneration == generation, self.session?.id == sessionID else { return }
        scheduleWake(at: snap.phaseEnd)
        await shield.settle()
    }

    /// A scheduler call already in flight can finish after a replacement session has published its notice.
    private func setNotice(_ notice: FocusPhaseNotice?) async {
        desiredNotice = notice
        var pending: FocusPhaseNotice?
        repeat {
            pending = desiredNotice
            if let pending {
                await notifications.schedule(pending)
            } else {
                await notifications.cancel()
            }
        } while pending != desiredNotice
    }

    /// Syncs the outputs again right after the phase ended while the app is in use. State itself never depends on it.
    private func scheduleWake(at phaseEnd: Date?) {
        wake?.cancel()
        guard wakesAtPhaseEnd, let phaseEnd else { return }
        let delay = max(0.5, phaseEnd.timeIntervalSince(now()) + 0.5)
        wake = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    /// Ends the running session with `outcome` and removes the Live Activity and the notification. The sheet closes with it
    /// unless `dismissSheet` is false, for an end that is followed by a new session in the same sheet.
    /// Returns whether this end still owns the transition, even if a replacement already started and stopped.
    @discardableResult
    private func end(_ outcome: FocusOutcome, dismissSheet: Bool = true) async -> Bool {
        guard let record else { return false }
        let generation = bumpOutputGeneration()
        shield.sync(nil)
        close(record, at: now(), as: outcome)
        wake?.cancel()
        session = nil
        if dismissSheet { isPresented = false }
        self.record = nil
        publishControlState()
        await activity.end()
        if outputGeneration == generation { await setNotice(nil) }
        await shield.settle()
        return outputGeneration == generation && session == nil
    }

    private func closePause(in state: inout FocusTimerState, at moment: Date) {
        if let since = state.pausedSince {
            state.pauses.append(DateInterval(start: since, end: max(since, moment)))
            state.pausedSince = nil
        }
    }

    /// Writes the end of a session. Without `outcome` it is derived: a session that ran through is completed, any other
    /// is aborted, or discarded when under a minute.
    private func close(_ record: FocusSessionRecord, at moment: Date, as outcome: FocusOutcome?) {
        var state = record.state
        closePause(in: &state, at: moment)
        let before = FocusTimerRules.snapshot(of: state, at: moment)
        let ended = before.finishedAt.map { min($0, moment) } ?? moment
        state.endedAt = outcome == nil ? ended : moment
        let snap = FocusTimerRules.snapshot(of: state, at: moment)
        record.apply(state)
        record.discardTaskFilter()
        record.focusedSeconds = snap.focusedSeconds
        record.outcome = outcome ?? (before.phase == .finished ? .completed : FocusReward.outcomeOfStop(focusedSeconds: snap.focusedSeconds))
        lastPiece = record.piece
        store.save()
    }
}
