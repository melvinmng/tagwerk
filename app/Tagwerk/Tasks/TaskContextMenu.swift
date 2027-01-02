import SwiftUI
import TagwerkCore
import UIKit

/// A cached issue link needs neither a live account nor permission to edit the task.
struct TaskIssueLink {
    let url: URL
    let openTitle: String

    init?(_ item: TaskItem) {
        guard let url = item.url, url.baseURL == nil,
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host(percentEncoded: false), !host.isEmpty, !host.contains(where: \.isWhitespace),
              url.user == nil, url.password == nil else { return nil }
        if let port = url.port, !(1...65535).contains(port) { return nil }

        // Check the source's issue path, but keep the original URL including query and fragment.
        let path = url.path(percentEncoded: true).split(separator: "/")
        switch item.id.source {
        case .github:
            guard host.lowercased() == "github.com", path.count == 4, path[2] == "issues",
                  let number = Int(path[3]), number > 0 else { return nil }
            openTitle = String(localized: "Auf GitHub öffnen")
        case .jira:
            guard path.count == 2, path[0] == "browse", JiraRecord.validKey(String(path[1])) else { return nil }
            openTitle = String(localized: "In Jira öffnen")
        case .local, .reminders:
            return nil
        }
        self.url = url
    }

    @MainActor func copy(to pasteboard: UIPasteboard) {
        pasteboard.url = url
    }
}

/// Shared by the context menu and the task row's named VoiceOver actions.
struct TaskIssueLinkButtons: View {
    let link: TaskIssueLink
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button(link.openTitle, systemImage: "arrow.up.right.square") { openURL(link.url) }
        Button("Link kopieren", systemImage: "link") { link.copy(to: .general) }
    }
}

/// Actions of the long-press menu (mockup d-A); the AI entries come from the environment (plan 2b-2, Task 8c).
struct TaskMenuActions {
    var plan: (RescheduleOption) -> Void
    var planOnDate: () -> Void
    var moveDue: (RescheduleOption) -> Void
    var moveDueOnDate: () -> Void
    var complete: () -> Void
    var delete: () -> Void
    var editEffort: (() -> Void)?
    var isWritable: Bool
    var editGitHub: ((InboxEdit) -> Void)?
    /// Day view only: create a time block / remove the planned day (replace the former swipe actions).
    var createBlock: (() -> Void)? = nil
    /// "Arbeitstag: Mi. 18. Nov." or "noch nicht eingeplant".
    var plannedText = String(localized: "noch nicht eingeplant")
    var unassign: (() -> Void)? = nil
    /// Sets the status in one sub-container (GitHub Project ID, option); `nil` where status is not offered.
    var setStatus: ((String, String) -> Void)? = nil
    /// Day view only: the shown day, which "Mit KI planen" plans when it is today or later.
    var shownDay: PlanDay? = nil
    /// Day view of today only: marks the task as today's focus or removes the mark (phase 7).
    var toggleFocus: (() -> Void)? = nil
    var isFocus = false
    /// The task list asks "Wie geht es weiter?" on its own row after "Antwort erhalten"; `nil` leaves it to the root view.
    var waitingAnswer: (() -> Void)? = nil
}

struct TaskContextMenu: View {
    let item: TaskItem
    let actions: TaskMenuActions
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppEnvironment.self) private var environment

    /// The AI entries appear only with a ChatGPT sign-in (mockup d: order dates, AI, done, destructive).
    static func showsAIEntries(isSignedIn: Bool) -> Bool { isSignedIn }

    /// "Fokus starten" is offered for every open task, from every list that shows this menu.
    nonisolated static func showsFocusStart(for item: TaskItem) -> Bool { !item.isCompleted }

    /// The day "Mit KI planen" plans: the day the Planen day view shows, if it is today or later, else today
    /// (plan-tomorrow, F8). Menus outside the day view pass no day.
    static func aiPlanAnchor(shownDay: PlanDay?, today: PlanDay) -> PlanDay {
        guard let shownDay, shownDay >= today else { return today }
        return shownDay
    }

    var body: some View {
        // FO3b: "Fokus starten" is the first section.
        if Self.showsFocusStart(for: item) {
            Section { FocusStartButton(task: item) }
        }
        Section {
            Button("Titel kopieren", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = item.title
            }
        }
        // Bring the waiting actions into the first screen of the long menu at accessibility sizes.
        if typeSize.isAccessibilitySize {
            WaitingMenuSection(item: item, onAnswer: actions.waitingAnswer)
        }
        if item.id.source == .github, let edit = actions.editGitHub {
            Section("GitHub") {
                GitHubInboxMenu(issue: item, readOnly: !actions.isWritable || environment.taskList.loadingSources.contains(.github),
                                edit: edit, viewer: (environment.taskList.provider(for: .github) as? any InboxDirectory)?.login)
            }
        } else if let link = TaskIssueLink(item) {
            Section { TaskIssueLinkButtons(link: link) }
        }
        // Mockup F1: the planned day lives in Tagwerk only; the due date changes the source.
        // A resting task is planned only after "Zurück in den Ablauf", so the section is missing while it rests.
        if environment.taskList.waitingState(of: item) != .dormant {
            Section("Einplanen · nur in Tagwerk") {
                if typeSize >= .accessibility1 {
                    planButton(.today); planButton(.tomorrow); planButton(.weekend); planButton(.nextMonday)
                } else {
                    // iOS hides the section title when control groups come first; this row keeps it and shows the current day.
                    Text(actions.plannedText)
                    ControlGroup { planButton(.today); planButton(.tomorrow) }
                    ControlGroup { planButton(.weekend); planButton(.nextMonday) }
                }
                Button("Anderer Tag …", systemImage: "calendar") { actions.planOnDate() }
            }
        }
        if actions.isWritable, !item.id.source.isRemote || item.editableFields.contains(.due) {
            Section("Fälligkeit · ändert \(sourceName)") {
                Menu {
                    Button("Heute") { actions.moveDue(.today) }
                    Button("Morgen") { actions.moveDue(.tomorrow) }
                    Button("Wochenende (Sa)") { actions.moveDue(.weekend) }
                    Button("Nächste Woche (Mo)") { actions.moveDue(.nextMonday) }
                    Button("Datum wählen …") { actions.moveDueOnDate() }
                } label: {
                    Label("Fälligkeit verschieben", systemImage: "calendar.badge.clock")
                    Text(dueText)
                }
            }
        }
        // "Warte auf": Tagwerk's own mark, so it does not depend on the source being writable (also while GitHub is offline).
        if !typeSize.isAccessibilitySize {
            WaitingMenuSection(item: item, onAnswer: actions.waitingAnswer)
        }
        if item.id.source != .github, actions.isWritable, let setStatus = actions.setStatus, !Self.statusRows(of: item).isEmpty {
            Section("Status · ändert \(sourceName)") {
                statusMenu(setStatus)
            }
        }
        if let toggleFocus = actions.toggleFocus {
            Section {
                Button(actions.isFocus ? "Fokus entfernen" : "Als Fokus markieren", systemImage: actions.isFocus ? "star.slash" : "star") {
                    toggleFocus()
                }
            }
        }
        // The rating stays on this device, so it is offered for every task, also where the source is read-only.
        Section { loadMenu }
        if actions.createBlock != nil || actions.unassign != nil || actions.editEffort != nil {
            Section {
                if let createBlock = actions.createBlock {
                    Button("Zeitblock …", systemImage: "calendar.day.timeline.left") { createBlock() }
                }
                if let unassign = actions.unassign {
                    Button("Ausplanen", systemImage: "calendar.badge.minus") { unassign() }
                }
                if let editEffort = actions.editEffort {
                    Button("Aufwand ändern …", systemImage: "arrow.trianglehead.2.clockwise") { editEffort() }
                }
            }
        }
        if Self.showsAIEntries(isSignedIn: environment.ai.isSignedIn) {
            Section {
                Button("Mit KI planen", systemImage: "sparkles") {
                    let planning = environment.planning
                    let day = Self.aiPlanAnchor(shownDay: actions.shownDay, today: planning.today)
                    environment.requestedTab = 0
                    planning.scope = .day
                    planning.jump(to: day)
                    environment.planner.start(scope: .day, anchor: day, taskID: item.id)
                }
                Button("Über diese Aufgabe sprechen", systemImage: "bubble.left.and.text.bubble.right") {
                    environment.assistant.open(task: item)
                }
            }
        }
        if actions.isWritable, item.id.source != .github {
            Section {
                if item.canToggleCompletion { Button("Erledigt", systemImage: "checkmark.circle") { actions.complete() } }
                if item.id.source != .jira {
                    Button(TaskListView.deleteTitle(for: item), systemImage: "trash", role: .destructive) { actions.delete() }
                }
            }
        }
    }

    /// "Anspruch": the cognitive load of the task, kept on this device (day planner design §12). A choice is written at once.
    private var loadMenu: some View {
        let rated = environment.settings.dayPlannerSettings.rating(inContainer: item.container.id,
                                                                    stored: environment.taskLoads.stored(for: item.id))
        return Menu {
            ForEach(TaskLoadText.choices, id: \.self) { choice in
                Button {
                    environment.taskLoads.setManual(choice, for: item.id)
                    AccessibilityNotification.Announcement(TaskLoadText.announcement(for: choice)).post()
                } label: {
                    if rated?.level == choice {
                        Label(TaskLoadText.choiceName(choice), systemImage: "checkmark")
                    } else {
                        Text(TaskLoadText.choiceName(choice))
                    }
                }
            }
        } label: {
            Label("Anspruch", systemImage: "gauge.with.dots.needle.50percent")
            Text(TaskLoadText.menuValue(for: rated))
        }
        .accessibilityIdentifier(AccessibilityID.TaskLoad.contextMenu)
    }

    /// Status rows the user may change: writable projects that have a Status field.
    static func statusRows(of item: TaskItem) -> [SubContainerStatus] {
        guard item.id.source.isRemote, item.editableFields.contains(.status) else { return [] }
        return item.statuses.filter { $0.isWritable && !$0.options.isEmpty }
    }

    /// One project: the stages with a checkmark at the current one. Several projects: one submenu each.
    @ViewBuilder private func statusMenu(_ setStatus: @escaping (String, String) -> Void) -> some View {
        let rows = Self.statusRows(of: item)
        if rows.count == 1, let row = rows.first {
            Menu {
                statusOptions(of: row, setStatus)
            } label: {
                Label("Status ändern", systemImage: "circle.dashed")
                Text(row.current ?? String(localized: "kein Status"))
            }
        } else {
            Menu {
                ForEach(rows, id: \.subContainerID) { row in
                    Menu(row.subContainerName) { statusOptions(of: row, setStatus) }
                }
            } label: {
                Label("Status ändern", systemImage: "circle.dashed")
            }
        }
    }

    private func statusOptions(of row: SubContainerStatus, _ setStatus: @escaping (String, String) -> Void) -> some View {
        ForEach(row.options, id: \.self) { option in
            Button {
                setStatus(row.subContainerID, option)
            } label: {
                if option == row.current { Label(option, systemImage: "checkmark") } else { Text(option) }
            }
        }
    }

    private func planButton(_ option: RescheduleOption) -> some View {
        TaskPlanButton(option: option) { actions.plan(option) }
    }

    private var sourceName: String {
        switch item.id.source {
        case .jira: "Jira"
        case .github: "GitHub"
        case .reminders: String(localized: "Erinnerung")
        case .local: "Tagwerk"
        }
    }

    private var dueText: String {
        guard let due = item.due else { return String(localized: "keine Fälligkeit") }
        return String(localized: "jetzt \(DueText.text(due, now: .now, calendar: .tagwerk))")
    }
}

/// One of the planning buttons ("Heute", "Morgen", "Wochenende", "Nächste Woche") shared by the task menu and the search.
struct TaskPlanButton: View {
    let option: RescheduleOption
    let action: () -> Void

    var body: some View {
        switch option {
        case .today: Button("Heute", systemImage: "sun.max", action: action)
        case .tomorrow: Button("Morgen", systemImage: "sunrise", action: action)
        case .weekend: Button("Wochenende", systemImage: "sofa", action: action)
        default: Button("Nächste Woche", systemImage: "arrow.forward.to.line", action: action)
        }
    }
}
