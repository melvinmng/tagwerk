import Foundation
import Observation
import SwiftData
import TagwerkCore

/// The waiting marks on this device. The only place that writes `WaitingMark`; views and models read through it. A mark never
/// reaches a task source: nothing in here calls a provider.
@MainActor
@Observable
final class WaitingStore {
    @ObservationIgnored let context: ModelContext
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored let calendar: Calendar
    /// Bumped by every write (and by `noteExternalChange()`); views and the task list read it to follow changes.
    private(set) var revision = 0
    /// Called after every change, so the task list can rebuild what it derives from the marks.
    @ObservationIgnored var onChange: (() -> Void)?

    /// Marks removed together with a completed task, oldest first. Kept in memory only, for "Rückgängig" of the completion
    /// (same procedure and limits as `PlanningModel.droppedAssignments`).
    @ObservationIgnored private var droppedMarks: [(value: WaitingMarkValue, at: Date)] = []
    private static let droppedMarkLimit = 50
    private static let droppedMarkLifetime: TimeInterval = 3600

    init(context: ModelContext, now: @escaping () -> Date = Date.init, calendar: Calendar = .tagwerk) {
        self.context = context
        self.now = now
        self.calendar = calendar
    }

    /// The calendar day of the store's clock.
    var today: PlanDay { PlanDay(date: now(), calendar: calendar) }

    // MARK: Reading

    /// Every mark, oldest first.
    func marks() -> [WaitingMarkValue] {
        _ = revision
        return records().sorted { ($0.createdAt, $0.taskKey) < ($1.createdAt, $1.taskKey) }.map(value(of:))
    }

    func mark(for id: TaskID) -> WaitingMarkValue? {
        _ = revision
        return record(for: id.key).map(value(of:))
    }

    /// Names used before, newest first, without duplicates (case-insensitive); marks without a person are skipped.
    func recentPersonNames(limit: Int) -> [String] {
        _ = revision
        var seen = Set<String>()
        var names: [String] = []
        for mark in records().sorted(by: { ($0.updatedAt, $0.taskKey) > ($1.updatedAt, $1.taskKey) }) {
            // Automatic Jira marks contain issue keys, never people.
            if mark.isGitHubFollowUp && TaskID(key: mark.taskKey)?.source == .jira { continue }
            let name = mark.personName
            guard !name.isEmpty, seen.insert(name.lowercased()).inserted else { continue }
            names.append(name)
            if names.count >= limit { break }
        }
        return names
    }

    // MARK: Writing

    /// Creates the mark of `task` or changes the existing one (at most one mark per task). Refreshes the snapshot of the task.
    @discardableResult
    func set(_ draft: WaitingDraft, for task: TaskItem, isGitHubFollowUp: Bool = false) -> WaitingMarkValue {
        let key = task.id.key
        let mark: WaitingMark
        if let existing = record(for: key) {
            mark = existing
        } else {
            mark = WaitingMark(taskKey: key, createdAt: now())
            context.insert(mark)
        }
        mark.isGitHubFollowUp = isGitHubFollowUp
        mark.personName = task.id.source == .jira && isGitHubFollowUp
            ? (task.openBlockerReferences ?? []).joined(separator: ", ")
            : draft.personName.trimmingCharacters(in: .whitespacesAndNewlines)
        mark.friendID = draft.friendID
        mark.note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        mark.leadDays = draft.leadDays ?? (isGitHubFollowUp ? 0 : nil)
        mark.followUp = draft.followUp
        mark.updatedAt = now()
        takeSnapshot(of: task, into: mark)
        clearDetached(mark)
        save()
        return value(of: mark)
    }

    /// Moves the follow-up day ("Nachfassen verschieben"); `nil` removes the date.
    @discardableResult
    func setFollowUp(_ day: PlanDay?, for id: TaskID, leadDays: Int? = nil) -> WaitingMarkValue? {
        guard let mark = record(for: id.key) else { return nil }
        mark.leadDays = leadDays ?? (mark.isGitHubFollowUp ? 0 : nil)
        mark.followUp = day
        mark.updatedAt = now()
        save()
        return value(of: mark)
    }

    /// Removes the mark and returns its value for "Rückgängig".
    @discardableResult
    func remove(_ id: TaskID) -> WaitingMarkValue? {
        guard let mark = record(for: id.key) else { return nil }
        let removed = value(of: mark)
        context.delete(mark)
        save()
        return removed
    }

    /// Brings a removed or changed mark back with every field, `createdAt` included.
    func restore(_ value: WaitingMarkValue) {
        let mark: WaitingMark
        if let existing = record(for: value.taskKey) {
            mark = existing
        } else {
            mark = WaitingMark(taskKey: value.taskKey, createdAt: value.createdAt)
            context.insert(mark)
        }
        mark.isGitHubFollowUp = value.isGitHubFollowUp
        mark.personName = value.personName
        mark.friendID = value.friendID
        mark.note = value.note
        mark.leadDays = value.leadDays
        mark.followUp = value.followUp
        mark.createdAt = value.createdAt
        mark.updatedAt = value.updatedAt
        mark.title = value.title
        mark.containerName = value.containerName
        mark.urlString = value.urlString
        mark.detachedSince = value.detachedSince
        mark.detachedReasonRaw = value.detachedReason?.rawValue
        mark.detachedDetail = value.detachedDetail
        save()
    }

    func deleteAll() {
        for mark in records() { context.delete(mark) }
        droppedMarks.removeAll()
        save()
    }

    /// The records were replaced behind the store (a restore): everything that follows `revision` reads them again.
    func noteExternalChange() {
        revision += 1
        onChange?()
    }

    // MARK: Life cycle

    /// The task was completed in Tagwerk: the mark goes with it and is kept in memory for the reopening.
    func taskCompleted(_ id: TaskID) {
        guard var removed = remove(id) else { return }
        // A load between the write and this call may have detached the mark; a task that comes back is listed again.
        removed.detachedSince = nil
        removed.detachedReason = nil
        removed.detachedDetail = ""
        droppedMarks.append((removed, now()))
        if droppedMarks.count > Self.droppedMarkLimit { droppedMarks.removeFirst(droppedMarks.count - Self.droppedMarkLimit) }
    }

    /// The completion was undone: the mark comes back, unless it is too old or a newer mark exists. Returns whether it came back.
    @discardableResult
    func taskReopened(_ id: TaskID) -> Bool {
        guard let index = droppedMarks.lastIndex(where: { $0.value.taskKey == id.key }) else { return false }
        let dropped = droppedMarks.remove(at: index)
        guard now().timeIntervalSince(dropped.at) <= Self.droppedMarkLifetime, record(for: id.key) == nil else { return false }
        restore(dropped.value)
        return true
    }

    /// The task was deleted in Tagwerk: the mark goes without a way back (deleting has no "Rückgängig").
    func taskDeleted(_ id: TaskID) {
        remove(id)
        droppedMarks.removeAll { $0.value.taskKey == id.key }
    }

    /// The task left the user's lists through a write in Tagwerk (handed over, in no project, done in the selection).
    func taskUnlisted(_ item: TaskItem, reason: UnlistedReason) {
        guard let mark = record(for: item.id.key) else { return }
        takeSnapshot(of: item, into: mark)
        mark.detachedSince = mark.detachedSince ?? now()
        switch reason {
        case .handedOver:
            mark.detachedReasonRaw = WaitingDetachedReason.handedOver.rawValue
            mark.detachedDetail = item.id.source == .jira ? "" : Self.logins(item.assignees ?? [])
        case .noProject(let others):
            mark.detachedReasonRaw = WaitingDetachedReason.noProject.rawValue
            mark.detachedDetail = Self.logins(others)
        case .doneInSelection:
            mark.detachedReasonRaw = WaitingDetachedReason.doneInSelection.rawValue
            mark.detachedDetail = ""
        }
        save()
    }

    /// Called after `source` was loaded completely and live (never for a cache, an error or a missing access): marks of tasks that
    /// are listed get a fresh snapshot and lose a detached state; marks of missing tasks are detached once. Other sources are untouched.
    func reconcile(source: TaskSource, liveItems: [TaskItem]) {
        let live = Dictionary(liveItems.map { ($0.id.key, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        for mark in records() where TaskID(key: mark.taskKey)?.source == source {
            if let item = live[mark.taskKey] {
                let since = PlanDay(date: mark.createdAt, calendar: calendar)
                // Before lead times were stored, only untouched automatic marks had equal timestamps.
                if mark.isGitHubFollowUp, mark.leadDays == nil, mark.createdAt == mark.updatedAt,
                   let date = mark.followUp, date > since {
                    mark.leadDays = since.days(to: date, calendar: calendar)
                    changed = true
                }
                if let lead = mark.leadDays, lead > 0 {
                    let date = WaitingDefaultFollowUp.date(days: lead, due: item.due, since: since, calendar: calendar)
                    if mark.followUp != date {
                        mark.followUp = date
                        changed = true
                    }
                }
                changed = takeSnapshot(of: item, into: mark) || changed
                if mark.detachedSince != nil || mark.detachedReasonRaw != nil || !mark.detachedDetail.isEmpty {
                    clearDetached(mark)
                    changed = true
                }
            } else if mark.detachedSince == nil {
                mark.detachedSince = now()
                changed = true
            }
        }
        if changed { save() }
    }

    /// Seed once per open dependency. A refresh never advances a date or overwrites a manual mark.
    func syncRemoteFollowUps(_ items: [TaskItem], defaultDays: Int, people: (TaskItem) -> String) {
        let stored = Dictionary(records().map { ($0.taskKey, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        for item in items where item.id.source.isRemote {
            let previous = stored[item.id.key]
            guard previous?.isGitHubFollowUp != false else { continue }
            guard !item.isCompleted, item.recurrence == nil, item.blockerLogins != nil else {
                if let previous {
                    if previous.note.isEmpty { context.delete(previous) }
                    else {
                        if item.id.source == .jira { previous.personName = "" }
                        previous.isGitHubFollowUp = false
                    }
                    changed = true
                }
                continue
            }
            let name = item.id.source == .jira ? (item.openBlockerReferences ?? []).joined(separator: ", ") : people(item)
            if let previous {
                if previous.personName != name {
                    previous.personName = name
                    changed = true
                }
            } else if !name.isEmpty {
                let mark = WaitingMark(taskKey: item.id.key, createdAt: now())
                mark.isGitHubFollowUp = true
                mark.personName = name
                mark.leadDays = defaultDays > 0 ? defaultDays : nil
                mark.followUp = WaitingDefaultFollowUp.date(days: defaultDays, due: item.due, since: today, calendar: calendar)
                takeSnapshot(of: item, into: mark)
                context.insert(mark)
                changed = true
            }
        }
        if changed { save() }
    }

    // MARK: Private

    private func records() -> [WaitingMark] {
        (try? context.fetch(FetchDescriptor<WaitingMark>())) ?? []
    }

    private func record(for key: String) -> WaitingMark? {
        try? context.fetch(FetchDescriptor<WaitingMark>(predicate: #Predicate { $0.taskKey == key })).first
    }

    private func value(of mark: WaitingMark) -> WaitingMarkValue {
        WaitingMarkValue(
            taskKey: mark.taskKey, personName: mark.personName, friendID: mark.friendID, note: mark.note, followUp: mark.followUp,
            createdAt: mark.createdAt, updatedAt: mark.updatedAt, title: mark.title, containerName: mark.containerName,
            urlString: mark.urlString, detachedSince: mark.detachedSince,
            detachedReason: mark.detachedReasonRaw.flatMap(WaitingDetachedReason.init(rawValue:)),
            detachedDetail: mark.detachedDetail, since: PlanDay(date: mark.createdAt, calendar: calendar),
            isGitHubFollowUp: mark.isGitHubFollowUp, leadDays: mark.leadDays
        )
    }

    /// Copies title, list and URL of the task into the mark; returns whether anything changed.
    @discardableResult
    private func takeSnapshot(of task: TaskItem, into mark: WaitingMark) -> Bool {
        let url = task.url?.absoluteString
        guard mark.title != task.title || mark.containerName != task.container.name || mark.urlString != url else { return false }
        mark.title = task.title
        mark.containerName = task.container.name
        mark.urlString = url
        return true
    }

    private func clearDetached(_ mark: WaitingMark) {
        mark.detachedSince = nil
        mark.detachedReasonRaw = nil
        mark.detachedDetail = ""
    }

    private static func logins(_ logins: [String]) -> String {
        logins.map { "@\($0)" }.joined(separator: ", ")
    }

    private func save() {
        try? context.save()
        revision += 1
        onChange?()
    }
}
