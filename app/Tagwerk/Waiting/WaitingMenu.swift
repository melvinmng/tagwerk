import SwiftUI
import TagwerkCore

/// Which actions on waiting marks a menu offers. A pure function of the mark, so every menu says the same (and tests need no view).
enum WaitingMenu {
    enum Entry: Hashable {
        case waitFor, answered, moveFollowUp, backToFlow, edit
    }

    /// Without a mark: "Warte auf …". With a mark: the four actions. Repeating or completed tasks: nothing (WA11a). The entries do
    /// not depend on the source: a mark is Tagwerk's own, so it also works while GitHub is offline.
    static func entries(state: WaitingState, isRecurring: Bool, isCompleted: Bool) -> [Entry] {
        guard WaitingRule.canWait(isCompleted: isCompleted, isRecurring: isRecurring) else { return [] }
        return state == .none ? [.waitFor] : [.answered, .moveFollowUp, .backToFlow, .edit]
    }
}

/// The named accessibility actions of a task row (VoiceOver rotor, Voice Control): the same entries as the menu.
struct WaitingRowActions {
    let entries: [WaitingMenu.Entry]
    let run: (WaitingMenu.Entry) -> Void
}

extension WaitingMenu.Entry {
    /// The spoken name of the action.
    var actionName: LocalizedStringKey {
        switch self {
        case .waitFor: "Warte auf"
        case .answered: "Antwort erhalten"
        case .moveFollowUp: "Nachfassen verschieben"
        case .backToFlow: "Zurück in den Ablauf"
        case .edit: "Vermerk bearbeiten"
        }
    }
}

private struct WaitingRowActionsModifier: ViewModifier {
    let actions: WaitingRowActions?

    func body(content: Content) -> some View {
        content.accessibilityActions {
            if let actions {
                ForEach(actions.entries, id: \.self) { entry in
                    Button(entry.actionName) { actions.run(entry) }
                }
            }
        }
    }
}

extension View {
    /// Adds the named actions of "Warte auf" to a row's accessibility element; nothing without actions.
    func waitingRowActions(_ actions: WaitingRowActions?) -> some View {
        modifier(WaitingRowActionsModifier(actions: actions))
    }
}

/// The section "Warte auf · nur in Tagwerk" of the long-press menu. It reads the environment itself, so every menu of the app (list,
/// day page, week, search) has it without new parameters.
struct WaitingMenuSection: View {
    let item: TaskItem
    /// The task list shows the question after "Antwort erhalten" on its row; every other place leaves it to the root view.
    var onAnswer: (() -> Void)?
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let waiting = environment.waiting
        let taskList = environment.taskList
        let state = taskList.waitingState(of: item)
        let entries = WaitingMenu.entries(state: state, isRecurring: waiting.isRecurring(item), isCompleted: item.isCompleted)
        if !entries.isEmpty {
            Section("Warte auf · nur in Tagwerk") {
                if let info = taskList.waitingMarks[item.id.key] {
                    Text(summary(of: info, today: taskList.waitingToday))
                    if !info.note.isEmpty { Text(info.note) }
                }
                ForEach(entries, id: \.self) { entry in
                    switch entry {
                    case .waitFor:
                        Button("Warte auf …", systemImage: "hourglass") { waiting.requestSheet(for: item) }
                    case .answered:
                        Button("Antwort erhalten", systemImage: "checkmark.bubble") {
                            if let onAnswer { onAnswer() } else { waiting.askAnswer(item, surface: .other) }
                        }
                    case .moveFollowUp:
                        Menu {
                            WaitingMoveButtons(item: item)
                        } label: {
                            Label("Nachfassen verschieben", systemImage: "calendar.badge.clock")
                        }
                    case .backToFlow:
                        Button("Zurück in den Ablauf", systemImage: "arrow.uturn.backward") { Task { await waiting.backToFlow(item) } }
                    case .edit:
                        Button("Vermerk bearbeiten …", systemImage: "pencil") { waiting.requestSheet(for: item) }
                    }
                }
            }
        }
    }

    /// "Anna Weber · seit 5 Tagen".
    private func summary(of info: WaitingInfo, today: PlanDay) -> String {
        let person = info.personName.isEmpty ? String(localized: "ohne Person") : info.personName
        let since = WaitingText.since(days: WaitingRule.waitedDays(since: info.since, today: today, calendar: environment.taskList.calendar))
        return "\(person) · \(since)"
    }
}

/// The buttons of the question "Wie geht es weiter?" after "Antwort erhalten". Every answer ends the mark; "Erledigt" is the one that
/// writes to the source, through the normal completion.
struct WaitingAnswerButtons: View {
    let task: TaskItem
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let waiting = environment.waiting
        Button("Heute einplanen") { Task { await waiting.answered(task, next: .planToday) } }
        Button("Morgen einplanen") { Task { await waiting.answered(task, next: .planTomorrow) } }
        if waiting.canComplete(task) {
            Button("Erledigt") { Task { await waiting.answered(task, next: .complete) } }
        }
        Button("Ohne Einplanung") { Task { await waiting.answered(task, next: .unplanned) } }
        Button("Abbrechen", role: .cancel) { waiting.answerPrompt = nil }
    }
}

extension WaitingModel {
    /// "Antwort zu „Angebot“ erhalten. Wie geht es weiter?"
    static func answerQuestion(for task: TaskItem) -> String {
        String(localized: "Antwort zu „\(task.title)“ erhalten. Wie geht es weiter?")
    }
}

/// Shared by the task row's swipe dialog and the waiting context menu.
struct WaitingMoveButtons: View {
    let item: TaskItem
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let waiting = environment.waiting
        if item.due != nil {
            ForEach(WaitingRule.quickFollowUpDays, id: \.self) { days in
                Button(WaitingDefaultFollowUp.title(days: days)) {
                    Task { await waiting.moveFollowUp(item, beforeDue: days) }
                }
            }
        }
        Button("Morgen") { Task { await waiting.moveFollowUp(item, inDays: 1) } }
        Button("In 3 Tagen") { Task { await waiting.moveFollowUp(item, inDays: 3) } }
        Button("In 1 Woche") { Task { await waiting.moveFollowUp(item, inDays: 7) } }
        Button("Datum wählen …") { waiting.askMoveDate(item) }
    }
}
