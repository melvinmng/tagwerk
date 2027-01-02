import Foundation
import Observation
import os
import TagwerkCore

/// Events marked as deadlines in Tagwerk (plan deadline-marking): the calendars to read and which of the read
/// events are marked.
struct MarkedDeadlineSource {
    var calendarIDs: @MainActor () -> Set<String>
    var markedIDs: @MainActor ([CalendarEvent]) -> Set<String>

    static var none: MarkedDeadlineSource { MarkedDeadlineSource(calendarIDs: { [] }, markedIDs: { _ in [] }) }
}

/// Keeps the pending deadline notifications in line with tasks, deadline calendars and settings
/// (design 2b §9, Phase 2 §8). Never calls any AI feature (§8.4).
@MainActor
@Observable
final class NotificationScheduler {
    private(set) var authorization: NotificationAuthorization = .notDetermined

    /// Deadline events ahead are read this far.
    static let eventHorizonDays = 60
    /// iOS keeps 64 pending requests per app; Tagwerk plans at most this many task, deadline and review notifications and shares
    /// the rest with the routines and other features (`NotificationBudget`).
    static let limit = NotificationBudget.tasksAndDeadlines
    /// Earliest start of a refill run, so a run that is due right now does not ask for "immediately".
    static let minimumRefillDelay: TimeInterval = 15 * 60
    /// A refill run is asked for this long before the last planned notification fires.
    static let refillLead: TimeInterval = 60 * 60

    /// When more notifications are wanted than fit the budget, the moment to run again so the later ones are added
    /// before the planned ones have all fired; `nil` when everything wanted is planned.
    private(set) var nextRefill: Date?

    @ObservationIgnored private let center: any NotificationCenterClient
    @ObservationIgnored private let taskList: TaskListModel
    /// Events of the given deadline calendars in the interval; `nil` without calendar access.
    @ObservationIgnored private let deadlineEvents: (DateInterval, Set<String>) -> [CalendarEvent]?
    @ObservationIgnored private let markedDeadlines: MarkedDeadlineSource
    /// Events of all calendars in the interval; `nil` without calendar access. Only read while a list for an event exists.
    @ObservationIgnored private let eventsWithReminders: (DateInterval) -> [CalendarEvent]?
    @ObservationIgnored private let settings: AppSettings
    /// The follow-up days of the waiting marks of the sources that are shown (plan waiting-for S3). Only read while the switch
    /// "Wiedervorlagen" is on.
    @ObservationIgnored private let followUps: @MainActor () -> [FollowUpReminder]
    @ObservationIgnored private let decisionReviewDays: @MainActor () throws -> [PlanDay]
    /// Per-entry reminder lists (plan P4); `nil` plans every entry with the defaults.
    @ObservationIgnored private let reminderOverrides: ReminderOverrideStore?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: Calendar
    /// The locale of the texts and formats. Every run replaces the requests of all loaded sources, so a language
    /// change reaches them on the next run; sources that are not loaded keep their requests until they load.
    @ObservationIgnored private let locale: () -> Locale
    @ObservationIgnored private var pendingRun: Task<Void, Never>?
    @ObservationIgnored private let waitForRetry: @MainActor () async -> Void
    @ObservationIgnored private(set) var pendingRetry: Task<Void, Never>?
    @ObservationIgnored private var retryIDs: Set<String> = []
    // A regular change can arrive while a run is suspended inside the notification center.
    @ObservationIgnored private var generation = 0
    /// The last queued change; runs wait for it, so an older run never re-adds what a newer one removed.
    @ObservationIgnored private var queue: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "local.tagwerk", category: "notifications")

    init(center: any NotificationCenterClient, taskList: TaskListModel,
         deadlineEvents: @escaping (DateInterval, Set<String>) -> [CalendarEvent]?,
         markedDeadlines: MarkedDeadlineSource = .none,
         settings: AppSettings, now: @escaping () -> Date = Date.init, calendar: Calendar = .tagwerk,
         locale: @escaping () -> Locale = { .current }, reminderOverrides: ReminderOverrideStore? = nil,
         eventsWithReminders: @escaping (DateInterval) -> [CalendarEvent]? = { _ in [] },
         waitForRetry: @escaping @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(5)) },
         decisionReviewDays: @escaping @MainActor () throws -> [PlanDay] = { [] },
         followUps: @escaping @MainActor () -> [FollowUpReminder] = { [] }) {
        self.waitForRetry = waitForRetry
        self.followUps = followUps
        self.decisionReviewDays = decisionReviewDays
        self.reminderOverrides = reminderOverrides
        self.eventsWithReminders = eventsWithReminders
        self.center = center
        self.taskList = taskList
        self.deadlineEvents = deadlineEvents
        self.markedDeadlines = markedDeadlines
        self.settings = settings
        self.now = now
        self.calendar = calendar
        self.locale = locale
    }

    /// Reads the permission again, e.g. after returning from the iOS settings.
    func refreshAuthorization() async {
        authorization = await center.authorization()
    }

    /// Asks iOS for permission (only shown while undetermined) and schedules at once when granted.
    @discardableResult
    func requestAuthorization() async -> Bool {
        let granted = (try? await center.requestAuthorization()) ?? false
        await refreshAuthorization()
        if granted { await reschedule() }
        return granted
    }

    /// Reschedules after a short pause, so a burst of changes leads to one run.
    func scheduleSoon() {
        invalidateRetry()
        pendingRun?.cancel()
        pendingRun = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.pendingRun = nil
            await self?.reschedule()
        }
    }

    /// Brings the pending requests in line with the current tasks and deadline events.
    func reschedule() async {
        pendingRun?.cancel()
        pendingRun = nil
        invalidateRetry()
        let currentGeneration = generation
        await enqueue { await $0.performReschedule(generation: currentGeneration) }
    }

    private func invalidateRetry() {
        generation += 1
        pendingRetry?.cancel()
        pendingRetry = nil
        retryIDs.removeAll()
    }

    /// Keep only identifiers. Rebuild the plan after the delay, including permission and the minimum lead time.
    private func scheduleRetry(for ids: Set<String>, generation: Int) {
        retryIDs = ids
        pendingRetry = Task { [weak self, waitForRetry] in
            await waitForRetry()
            guard !Task.isCancelled else { return }
            await self?.enqueue { scheduler in
                guard scheduler.generation == generation else { return }
                let ids = scheduler.retryIDs
                scheduler.retryIDs.removeAll()
                scheduler.pendingRetry = nil
                guard !ids.isEmpty else { return }
                await scheduler.performReschedule(generation: generation, retrying: ids)
            }
        }
    }

    /// Runs `work` after every earlier queued run has finished.
    private func enqueue(_ work: @escaping @MainActor (NotificationScheduler) async -> Void) async {
        let previous = queue
        let next = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            await work(self)
        }
        queue = next
        await next.value
    }

    private func performReschedule(generation: Int, retrying: Set<String>? = nil) async {
        await refreshAuthorization()
        guard authorization == .authorized else {
            // Do not retain obsolete review requests while delivery is disabled.
            nextRefill = nil
            let ids = await center.pendingRequests().map(\.id).filter { $0.hasPrefix(PlannedNotification.decisionReviewIdentifierPrefix) }
            if !ids.isEmpty { await center.removePending(ids) }
            return
        }
        // Routine reminders and other features have their own schedulers and places in the budget.
        let ours = await center.pendingRequests().filter { PlannedNotification.isBudgeted($0.id) }

        guard generation == self.generation else { return }
        let current = now()

        // A temporary source failure leaves the existing requests in place. Sign-out makes them replaceable.
        let knownSources = Set(TaskSource.allCases.filter { source in
            switch taskList.sourceStates[source] {
            case .loaded, .offline, .signedOut: return true
            default: return false
            }
        })
        // The per-source switches apply to due-date requests. Follow-ups have their own switch.
        let enabled = settings.notifiedTaskSources
        let replaceable = knownSources.union(Set(TaskSource.allCases).subtracting(enabled))
        let storedLists = reminderOverrides?.overrides() ?? [:]
        let events = currentDeadlineEvents(now: current)
        let listedEvents = currentEventsWithLists(lists: storedLists, now: current)
        // The switch "Wiedervorlagen" is independent of the source switches (plan A4): switched off, every follow-up request goes,
        // even one of a source that is not loaded right now.
        let followUpsOn = settings.waitingFollowUpNotifications
        // A temporary store failure preserves existing reminders and their budget slots. Opting out clears them.
        let reviewsOn = settings.decisionsModuleEnabled && settings.decisionReviewNotifications
        let reviewDays: [PlanDay]? = reviewsOn ? (try? decisionReviewDays()) : []
        let kept = ours.filter { request in
            guard let fireDate = request.fireDate, fireDate > current else { return false }
            if request.id.hasPrefix(PlannedNotification.decisionReviewIdentifierPrefix) { return reviewDays == nil }
            if PlannedNotification.isFollowUp(request.id) {
                return followUpsOn && !knownSources.contains { request.id.hasPrefix(PlannedNotification.identifierPrefix(for: $0)) }
            }
            // Without calendar access the events are unknown: pending event notifications stay as they are.
            if request.id.hasPrefix(PlannedNotification.eventIdentifierPrefix) { return events == nil || listedEvents == nil }
            return !replaceable.contains { request.id.hasPrefix(PlannedNotification.identifierPrefix(for: $0)) }
        }

        // Quiet hours and the Focus filter (plan quiet-hours). A Focus start that iOS never ended is dropped here.
        let quietHours = settings.quietHours
        let (focus, catchUp) = FocusQuiet.scheduling(settings.focusQuietState, now: current)
        if focus != settings.focusQuietState { settings.focusQuietState = focus }
        let focusHold = FocusQuiet.hold(since: focus.since, now: current, quietHours: quietHours, calendar: calendar)

        // Planned without the margin: a request that fires within the next minute stays when it is still wanted
        // unchanged, but nothing new is added that close (it could be in the past once iOS receives it).
        // Occurrences of a recurring event share the overrides of their series.
        var seriesKey: [String: String] = [:]
        for event in (events ?? []) + (listedEvents ?? []) { seriesKey[event.id] = seriesIdentifier(of: event.id) }
        let rules = NotificationRules(leadTimeMinutes: settings.leadTimeMinutes,
                                      includesDeadlineCalendars: settings.deadlineCalendarNotifications,
                                      taskSources: enabled,
                                      limit: max(0, Self.limit - kept.count), minimumDelay: 0,
                                      quietHours: quietHours, focusHold: focusHold, focusCatchUp: catchUp,
                                      defaults: settings.reminderDefaults, overrides: storedLists,
                                      seriesKey: seriesKey)
        let tasks = taskList.items.filter { replaceable.contains($0.id.source) }
        let locale = locale()
        // Only the marks of sources that are replaceable now: the others keep their pending requests until they load again (A6).
        let dueFollowUps = followUpsOn ? followUps().filter { knownSources.contains($0.taskID.source) } : []
        let result = notificationPlanResult(tasks: tasks, deadlineEvents: events ?? [], eventReminders: listedEvents ?? [],
                                            followUps: dueFollowUps, decisionReviewDays: reviewDays ?? [],
                                            rules: rules, now: current, calendar: calendar, locale: locale)
        let wanted = result.notifications
        // More wanted than the budget holds: the later ones follow when earlier ones have fired (rolling plan).
        if result.omittedCount > 0, let lastFire = wanted.last?.fireDate ?? kept.compactMap(\.fireDate).max() {
            nextRefill = max(lastFire.addingTimeInterval(-Self.refillLead), current.addingTimeInterval(Self.minimumRefillDelay))
        } else {
            nextRefill = nil
        }
        let earliestNew = current.addingTimeInterval(NotificationRules.defaultMinimumDelay)
        let pendingDates = Dictionary(ours.map { ($0.id, $0.fireDate) }, uniquingKeysWith: { first, _ in first })
        var plan: [PlannedNotification] = []
        var keep = Set(kept.map(\.id))
        for notification in wanted {
            if notification.fireDate >= earliestNew {
                plan.append(notification)
                keep.insert(notification.id)
            } else if let pending = pendingDates[notification.id] ?? nil,
                      abs(pending.timeIntervalSince(notification.fireDate)) < 1 {
                keep.insert(notification.id)
            }
        }

        // A retry only owns failed requests, even if a different task now occupies a budget slot.
        let stale = ours.map(\.id).filter { !keep.contains($0) && (retrying?.contains($0) ?? true) }
        if !stale.isEmpty { await center.removePending(stale) }
        var failed = Set<String>()
        for notification in plan {
            guard generation == self.generation else { return }
            if let retrying, !retrying.contains(notification.id) { continue }
            do {
                try await center.add(notification)
            } catch {
                failed.insert(notification.id)
                // A failed replacement can leave the old trigger active at the wrong time.
                if let previous = pendingDates[notification.id] ?? nil,
                   abs(previous.timeIntervalSince(notification.fireDate)) >= 1 {
                    await center.removePending([notification.id])
                }
                log.error("Adding a notification failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        if retrying == nil, !failed.isEmpty, generation == self.generation {
            scheduleRetry(for: failed, generation: generation)
        }
    }

    /// Removes the notifications of a source after a voluntary sign-out (its state is gone, not `.signedOut`).
    func removeNotifications(of source: TaskSource) async {
        await enqueue { await $0.performRemoval(of: source) }
    }

    private func performRemoval(of source: TaskSource) async {
        let prefix = PlannedNotification.identifierPrefix(for: source)
        retryIDs = retryIDs.filter { !$0.hasPrefix(prefix) }
        if retryIDs.isEmpty {
            pendingRetry?.cancel()
            pendingRetry = nil
        }
        let ids = await center.pendingRequests().map(\.id).filter { $0.hasPrefix(prefix) }
        if !ids.isEmpty { await center.removePending(ids) }
    }

    /// Events of the next days that remind through Tagwerk notifications (plan KE4b): those with a list of their own, and the events
    /// Tagwerk cannot change (read-only calendars, invitations) while the default list for calendar events is not empty. `[]` while
    /// neither exists (the calendars are not read then), `nil` without calendar access.
    private func currentEventsWithLists(lists: [String: [ReminderOverride]], now: Date) -> [CalendarEvent]? {
        let prefix = ReminderOverride.key(eventSeries: "")
        let hasLists = lists.keys.contains { $0.hasPrefix(prefix) }
        let defaults = settings.reminderDefaults
        let hasDefault = !defaults.offsets(for: .event, isAllDay: false).isEmpty || !defaults.offsets(for: .event, isAllDay: true).isEmpty
        guard hasLists || hasDefault else { return [] }
        let end = calendar.date(byAdding: .day, value: Self.eventHorizonDays, to: now) ?? now
        guard let events = eventsWithReminders(DateInterval(start: now, end: end)) else { return nil }
        return events.filter {
            lists[ReminderOverride.key(eventSeries: seriesIdentifier(of: $0.id))] != nil
                || (hasDefault && EventReminderPolicy.usesTagwerkNotifications($0))
        }
    }

    /// Deadline events of the next days (deadline calendars and marked events, one switch for both); `[]` when
    /// switched off or there are none, `nil` without calendar access.
    private func currentDeadlineEvents(now: Date) -> [CalendarEvent]? {
        guard settings.deadlineCalendarNotifications else { return [] }
        let deadlineCalendars = Set(settings.deadlineCalendarIDs ?? [])
        let ids = deadlineCalendars.union(markedDeadlines.calendarIDs())
        guard !ids.isEmpty else { return [] }
        let end = calendar.date(byAdding: .day, value: Self.eventHorizonDays, to: now) ?? now
        guard let events = deadlineEvents(DateInterval(start: now, end: end), ids) else { return nil }
        let marked = markedDeadlines.markedIDs(events)
        return events.filter { deadlineCalendars.contains($0.calendarID) || marked.contains($0.id) }
    }
}
