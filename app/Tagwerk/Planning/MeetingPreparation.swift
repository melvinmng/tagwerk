import Foundation
import GitHubKit
import RemindersKit
import TagwerkCore

/// Uses only the current on-device selection and already loaded task data. Never requests a provider refresh.
@MainActor
struct MeetingPreparation {
    struct Briefing {
        let linked: TaskItem?
        let waiting: [WaitingRow]
        let contacts: [ContactRow]
        let previous: NoteRecord?
    }

    struct WaitingRow: Identifiable {
        let id: TaskID
        let title: String
        let note: String
    }

    struct ContactRow: Identifiable {
        let id: UUID
        let name: String
        let note: String
    }

    let environment: AppEnvironment
    let model: PlanningModel
    var defaults: UserDefaults = .standard

    func canPrepare(_ event: CalendarEvent) -> Bool {
        !event.isCancelled && !event.id.isEmpty && !event.calendarID.isEmpty
            && model.calendarStore.calendarAccessState == .fullAccess
            && model.readableCalendarIDs()?.contains(event.calendarID) != false
            && event.url.flatMap(TaskLinkURL.parse) == nil && !MovementRule.isMovementURL(event.url)
    }

    private func current(_ event: CalendarEvent) -> CalendarEvent? {
        guard canPrepare(event), let live = model.resolveEvent(matching: event, requireSameOccurrence: true),
              live.externalID == event.externalID, canPrepare(live) else { return nil }
        return live
    }

    private func notes(for event: CalendarEvent) -> MeetingNotes {
        MeetingNotes(event: event, store: environment.notes, lock: environment.noteLock, defaults: defaults)
    }

    func openNote(for event: CalendarEvent) -> MeetingNotes.Editor? {
        guard environment.modules.isEnabled(.notes), let live = current(event) else { return nil }
        return notes(for: live).open()
    }

    func briefing(for event: CalendarEvent) -> Briefing? {
        guard let live = current(event) else { return nil }
        let people = participants(in: live)
        let ids = Set(people.map(\.id))
        let list = model.taskList
        let manual = model.blocks.links.manualLinks()
        let explicit = Set([manual[live.id], manual[event.id]].compactMap { $0 })
        let linkedID = explicit.count > 1 ? nil : MeetingMatcher.linkedTask(title: live.title, tasks: list.items, manual: explicit.first)
        let marks = environment.waitingStore.marks().filter { !$0.isDetached }
        let waitingIDs = Set(marks.compactMap(\.taskID))
        let selection = environment.settings.selectedProjectIDs.map(Set.init)
            ?? (list.provider(for: .github) as? GitHubTaskProvider)?.defaultSelectedProjectIDs
        var items: [TaskID: TaskItem] = [:]
        for task in list.items where task.id == linkedID || waitingIDs.contains(task.id) {
            items[task.id] = scoped(task, selection: selection)
        }
        let linked = linkedID.flatMap { items[$0] }
        let today = model.today
        let waiting = WaitingRule.followUpOrder(marks, followUp: { $0.followUp }).compactMap { mark -> WaitingRow? in
            guard let id = mark.taskID, let task = items[id],
                  MeetingMatcher.includes(task, followUp: mark.followUp, friendID: mark.friendID, today: today,
                                          participants: ids, linked: linked, selectedProjects: selection) else { return nil }
            return WaitingRow(id: id, title: task.title, note: mark.note)
        }
        let previous = environment.modules.isEnabled(.notes) ? notes(for: live).previous(before: model.now()) : nil
        return Briefing(linked: linked, waiting: waiting, contacts: people.compactMap { latestNote(for: $0) }, previous: previous)
    }

    private func scoped(_ task: TaskItem, selection: Set<String>?) -> TaskItem? {
        guard !task.isCompleted else { return nil }
        let source = task.id.source
        if source == .local { return task }
        switch model.taskList.sourceStates[source] {
        case .loaded, .offline: break
        default: return nil
        }
        let settings = environment.settings
        if source == .reminders {
            guard environment.reminderStore.accessState == .fullAccess, settings.shoppingListID != task.container.id,
                  settings.selectedReminderListIDs?.contains(task.container.id) != false else { return nil }
            return task
        }
        guard environment.modules.isEnabled(.remote) else { return nil }
        if source == .jira { return environment.activeJiraInboxSource?.isListed(task) == true ? task : nil }
        guard let provider = model.taskList.provider(for: source), provider.isListed(task) else { return nil }
        var scoped = task
        scoped.statuses = task.statuses.filter {
            selection?.contains($0.subContainerID) != false && !GitHubMapping.isDone($0.current)
        }
        return !task.statuses.isEmpty && scoped.statuses.isEmpty ? nil : scoped
    }

    private func participants(in event: CalendarEvent) -> [FriendRecord] {
        guard environment.modules.isEnabled(.friends), environment.settings.friendCalendarSuggestionsEnabled,
              !event.attendeeNames.isEmpty else { return [] }
        let friends = environment.friendsStore.friends()
        let matched = MeetingMatcher.participants(attendees: event.attendeeNames, friends: friends.map {
            FriendName(id: $0.id, givenName: $0.givenName, familyName: $0.familyName)
        })
        return friends.filter { matched.contains($0.id) && !$0.isPaused }.sorted { $0.sortName < $1.sortName }
    }

    private func latestNote(for person: FriendRecord) -> ContactRow? {
        let today = model.today
        let contact = environment.friendsStore.contacts(of: person.id).first {
            guard let day = NoteDayKey.day($0.dayKey), day <= today else { return false }
            return !$0.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let text = contact?.note ?? person.note
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return ContactRow(id: person.id, name: person.displayName, note: text)
    }
}
